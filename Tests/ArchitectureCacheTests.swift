import Foundation
import XCTest
@testable import ArchitectureServices
@testable import GitMenuArchitecture

private struct StubProvider: ArchitectureRefinementProvider {
    var unavailabilityReason: String?
    var fails = false
    var result = ArchitectureRefinement()

    func refinement(for architecture: RepositoryArchitecture) async throws -> ArchitectureRefinement {
        if fails { throw CocoaError(.featureUnsupported) }
        return result
    }
}

final class ArchitectureCacheTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func diagram(_ revision: String) -> ArchitectureDiagram {
        let architecture = RepositoryArchitecture(repositoryID: "r", revision: revision, components: [
            ArchitectureComponent(id: "component:a", name: "A", kind: .service, sourcePaths: ["A.swift"])
        ])
        return ArchitectureDiagram(architecture: architecture, layout: ArchitectureDiagram.layout(for: architecture))
    }

    func testCacheHitsPerKeyAndEvictsLeastRecentlyUsed() async throws {
        let cache = ArchitectureCache(directory: directory, limits: .init(maxEntries: 2))
        let one = ArchitectureCacheKey(repositoryID: "r", fingerprint: "1")
        let two = ArchitectureCacheKey(repositoryID: "r", fingerprint: "2")
        let three = ArchitectureCacheKey(repositoryID: "r", fingerprint: "3")

        try await cache.insert(diagram("1"), for: one)
        try await cache.insert(diagram("2"), for: two)
        try await Task.sleep(for: .milliseconds(20))
        let hit = await cache.diagram(for: one)
        XCTAssertEqual(hit, diagram("1"))
        try await cache.insert(diagram("3"), for: three)

        let evicted = await cache.diagram(for: two)
        XCTAssertNil(evicted)
        let count = await cache.count()
        XCTAssertEqual(count, 2)
        let otherRepository = await cache.diagram(for: .init(repositoryID: "other", fingerprint: "1"))
        XCTAssertNil(otherRepository)
        let newSchema = await cache.diagram(for: .init(repositoryID: "r", fingerprint: "1", schema: 99))
        XCTAssertNil(newSchema)
    }

    func testPipelineReusesUnchangedRevisionsAndMissesAfterChanges() async throws {
        let repository = try await TemporaryRepository(files: ["Sources/App/Store.swift": "final class Store {}"])
        defer { repository.remove() }
        let pipeline = ArchitecturePipeline(cache: ArchitectureCache(directory: directory))
        let first = try await repository.git(["rev-parse", "HEAD"])

        let initial = try await pipeline.diagram(at: repository.url)
        let again = try await pipeline.diagram(at: repository.url)
        XCTAssertFalse(initial.isFromCache)
        XCTAssertTrue(again.isFromCache)
        XCTAssertEqual(again.diagram, initial.diagram)

        try repository.write(["Sources/App/Store.swift": "final class Store { var value = 1 }"])
        let edited = try await pipeline.diagram(at: repository.url)
        XCTAssertFalse(edited.isFromCache)
        XCTAssertNotEqual(edited.identity.fingerprint, initial.identity.fingerprint)

        try await repository.commit("Change")
        let historical = try await pipeline.diagram(at: repository.url, revision: first)
        let historicalAgain = try await pipeline.diagram(at: repository.url, revision: first)
        XCTAssertTrue(historicalAgain.isFromCache)
        XCTAssertEqual(historical.identity.fingerprint, first)
    }

    func testUnavailableOrFailingRefinementFallsBackToDeterministicResult() async throws {
        let repository = try await TemporaryRepository(files: ["Sources/App/Store.swift": "final class Store {}"])
        defer { repository.remove() }
        let cache = ArchitectureCache(directory: directory)
        let baseline = try await ArchitecturePipeline(cache: cache).diagram(at: repository.url)

        let unavailable = try await ArchitecturePipeline(cache: cache, refinement: StubProvider(unavailabilityReason: "Off."))
            .diagram(at: repository.url)
        XCTAssertEqual(unavailable.diagram, baseline.diagram)
        XCTAssertEqual(unavailable.refinementNote, "Off.")

        let failing = try await ArchitecturePipeline(cache: cache, refinement: StubProvider(fails: true))
            .diagram(at: repository.url, ignoringCache: true)
        XCTAssertEqual(failing.diagram, baseline.diagram)
        XCTAssertNotNil(failing.refinementNote)
    }

    func testRefinementCannotInventComponentsOrPaths() {
        let architecture = RepositoryArchitecture(repositoryID: "r", revision: "1", summary: "Facts", components: [
            ArchitectureComponent(id: "module:Core", name: "Core", kind: .module),
            ArchitectureComponent(id: "component:Core/A", name: "A", kind: .service, sourcePaths: ["A.swift"])
        ])
        let refined = ArchitectureRefinement(summary: "Nice  app.\n", components: [
            "component:Core/A": .init(name: "Account Service", summary: "Handles accounts."),
            "module:Core": .init(name: "Renamed", summary: "see https://example.com"),
            "component:invented": .init(name: "Ghost")
        ]).applied(to: architecture)

        XCTAssertEqual(refined.components.map(\.id), architecture.components.map(\.id))
        XCTAssertEqual(refined.components.map(\.sourcePaths), architecture.components.map(\.sourcePaths))
        XCTAssertEqual(refined.components.map(\.name), ["Core", "Account Service"])
        XCTAssertEqual(refined.components[0].summary, "")
        XCTAssertEqual(refined.summary, "Nice app.\n\nFacts")
    }
}
