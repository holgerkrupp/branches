import Foundation
import XCTest
@testable import GitMenuArchitecture
@testable import ArchitectureServices

final class ArchitectureFoundationTests: XCTestCase {
    func testComparisonIsSortedAndSeparatesChanges() async throws {
        let a = ArchitectureComponent(id: "a", name: "A", kind: .module)
        let b = ArchitectureComponent(id: "b", name: "B", kind: .module)
        let changed = ArchitectureComponent(id: "a", name: "A2", kind: .service)
        let old = RepositoryArchitecture(repositoryID: "r", revision: "one", components: [b, a])
        let new = RepositoryArchitecture(repositoryID: "r", revision: "two", components: [changed, ArchitectureComponent(id: "c", name: "C", kind: .file)])
        let result = try await ArchitectureComparisonService().compare(from: old, to: new)
        XCTAssertEqual(result.addedComponents.map(\.id), ["c"])
        XCTAssertEqual(result.removedComponents.map(\.id), ["b"])
        XCTAssertEqual(result.changedComponents.map(\.id), ["a"])
    }

    func testCacheEvictsLeastRecentlyUsedAndRejectsStaleRevision() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = ArchitectureCache(directory: directory, limits: .init(maxEntries: 1, maxBytes: 10_000))
        let first = RepositoryArchitecture(repositoryID: "r", revision: "one")
        let second = RepositoryArchitecture(repositoryID: "r", revision: "two")
        try await cache.insert(first, key: .init(revision: "one", analyzerKey: "test"))
        try await cache.insert(second, key: .init(revision: "two", analyzerKey: "test"))
        let evicted = try await cache.architecture(for: .init(revision: "one", analyzerKey: "test"))
        let stale = try await cache.architecture(for: .init(revision: "two", analyzerKey: "test"), currentRevision: "three")
        let current = try await cache.architecture(for: .init(revision: "two", analyzerKey: "test"))
        XCTAssertNil(evicted)
        XCTAssertNil(stale)
        XCTAssertEqual(current?.revision, "two")
    }

    func testArchitectureExportersPreserveNodesAndRelationships() throws {
        let source = ArchitectureComponent(id: "source", name: "Source \"App\"", kind: .app)
        let target = ArchitectureComponent(id: "target", name: "Target", kind: .service)
        let architecture = RepositoryArchitecture(
            repositoryID: "/tmp/repository",
            revision: "head",
            components: [target, source],
            relationships: [
                ArchitectureRelationship(id: "source-target", sourceID: "source", targetID: "target", kind: .dependsOn)
            ]
        )

        let json = try ArchitectureExporter.data(for: architecture, format: .json)
        let decoded = try JSONDecoder().decode(RepositoryArchitecture.self, from: json)
        XCTAssertEqual(decoded, architecture)

        let plantUML = ArchitectureExporter.plantUML(for: architecture)
        XCTAssertTrue(plantUML.contains("@startuml"))
        XCTAssertTrue(plantUML.contains("Source \\\"App\\\""))
        XCTAssertTrue(plantUML.contains("-->"))

        let mermaid = ArchitectureExporter.mermaid(for: architecture)
        XCTAssertTrue(mermaid.contains("flowchart TD"))
        XCTAssertTrue(mermaid.contains("<br/>"))

        let graphviz = ArchitectureExporter.graphviz(for: architecture)
        XCTAssertTrue(graphviz.contains("digraph Architecture"))
        XCTAssertTrue(graphviz.contains("[label="))
    }
}
