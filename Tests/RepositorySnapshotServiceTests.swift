import Foundation
import XCTest
@testable import ArchitectureServices
@testable import GitMenuArchitecture

/// A throwaway Git repository.
struct TemporaryRepository {
    let url: URL

    init(files: [String: String]) async throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("branches-tests-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try await git(["init", "-q", "-b", "main"])
        try write(files)
        try await commit("Initial")
    }

    func write(_ files: [String: String]) throws {
        for (path, text) in files {
            let file = url.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
    }

    func commit(_ message: String) async throws {
        try await git(["add", "-A"])
        try await git(["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false", "commit", "-q", "--allow-empty", "-m", message])
    }

    @discardableResult
    func git(_ arguments: [String]) async throws -> String {
        try await GitCommandRunner().string(arguments, in: url).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func remove() { try? FileManager.default.removeItem(at: url) }
}

final class RepositorySnapshotServiceTests: XCTestCase {
    private let service = RepositorySnapshotService()

    private let fixture = [
        "README.md": "# Fixture",
        "Package.swift": "// swift-tools-version: 6.0",
        "Sources/App/Main.swift": "struct Main {}",
        "Pods/Dependency/Vendor.swift": "struct Vendor {}",
        "build/output.swift": "struct Output {}",
        "Sources/App/Model.generated.swift": "struct Generated {}",
        "Assets/logo.png": "not really a png",
        "Sources/App/blob.custom": "a\u{0}b"
    ]

    func testSnapshotContainsRevisionTreeDocumentsAndExcludesNoise() async throws {
        let repository = try await TemporaryRepository(files: fixture)
        defer { repository.remove() }

        let snapshot = try await service.snapshot(at: repository.url)

        let head = try await repository.git(["rev-parse", "HEAD"])
        XCTAssertEqual(snapshot.revision, head)
        XCTAssertEqual(snapshot.files.map(\.path), ["Package.swift", "README.md", "Sources/App/Main.swift"])
        XCTAssertEqual(snapshot.documents.map(\.path), ["Package.swift", "README.md"])
        XCTAssertEqual(snapshot.tree.children.map(\.name), ["Package.swift", "README.md", "Sources"])
        XCTAssertTrue(snapshot.isWorkingTree)
    }

    func testCommitAndBareSnapshotsReadFromObjectsWithoutTouchingTheCheckout() async throws {
        let repository = try await TemporaryRepository(files: ["a.swift": "struct A {}"])
        defer { repository.remove() }
        let first = try await repository.git(["rev-parse", "HEAD"])
        try repository.write(["b.swift": "struct B {}", "a.swift": "struct A2 {}"])
        try await repository.commit("Second")
        try repository.write(["a.swift": "struct Uncommitted {}"])

        let old = try await service.snapshot(at: repository.url, revision: first)
        XCTAssertEqual(old.files.map(\.path), ["a.swift"])
        let oldContents = try await service.contents(of: old.files, in: old)
        XCTAssertEqual(oldContents["a.swift"], "struct A {}")
        let status = try await repository.git(["status", "--porcelain"])
        XCTAssertEqual(status, "M a.swift")

        let bare = repository.url.appendingPathExtension("git")
        defer { try? FileManager.default.removeItem(at: bare) }
        try await repository.git(["clone", "-q", "--bare", repository.url.path, bare.path])
        let remote = try await service.snapshot(at: bare)
        XCTAssertFalse(remote.isWorkingTree)
        XCTAssertEqual(remote.files.map(\.path), ["a.swift", "b.swift"])
        let remoteContents = try await service.contents(of: remote.files, in: remote)
        XCTAssertEqual(remoteContents["a.swift"], "struct A2 {}")
    }

    func testFingerprintFollowsWorkingTreeEdits() async throws {
        let repository = try await TemporaryRepository(files: ["a.swift": "struct A {}"])
        defer { repository.remove() }

        let before = try await service.identity(at: repository.url).fingerprint
        let unchanged = try await service.identity(at: repository.url).fingerprint
        try repository.write(["a.swift": "struct Longer {}"])
        let after = try await service.identity(at: repository.url).fingerprint

        XCTAssertEqual(before, unchanged)
        XCTAssertNotEqual(before, after)
        let snapshot = try await service.snapshot(at: repository.url)
        XCTAssertEqual(snapshot.fingerprint, after)
    }

    func testLimitsReportOmittedFiles() async throws {
        let repository = try await TemporaryRepository(files: ["a.swift": "1", "b.swift": "2", "c.swift": "3"])
        defer { repository.remove() }

        let snapshot = try await service.snapshot(at: repository.url, options: .init(maxFileCount: 2))

        XCTAssertEqual(snapshot.files.count, 2)
        XCTAssertEqual(snapshot.omittedFileCount, 1)
    }

    func testCancellationIsObserved() async throws {
        let repository = try await TemporaryRepository(files: ["a.swift": "1"])
        defer { repository.remove() }
        let service = service

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await service.snapshot(at: repository.url)
        }

        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
        }
    }

    func testSnapshotAndArchitectureCodableRoundTripAndIntegrity() throws {
        let snapshot = RepositorySnapshot(
            repositoryID: "id",
            rootURL: URL(fileURLWithPath: "/tmp/id"),
            revision: "abc",
            files: [RepositoryFile(path: "Sources/A.swift", size: 1)],
            documents: [RepositoryDocument(path: "README.md", text: "hi")]
        )
        XCTAssertEqual(try roundTrip(snapshot), snapshot)

        var architecture = RepositoryArchitecture(
            repositoryID: "id",
            revision: "abc",
            components: [
                ArchitectureComponent(id: "app", name: "App", kind: .group),
                ArchitectureComponent(id: "ui", name: "UI", kind: .ui, sourcePaths: ["a", "b"], parentID: "app")
            ],
            relationships: [ArchitectureRelationship(id: "r", sourceID: "ui", targetID: "app", kind: .dependsOn)]
        )
        XCTAssertEqual(try roundTrip(architecture), architecture)
        XCTAssertEqual(architecture.integrityIssues(), [])

        architecture.relationships.append(ArchitectureRelationship(id: "x", sourceID: "ui", targetID: "missing", kind: .references))
        XCTAssertEqual(architecture.integrityIssues(), ["Dangling relationship x"])
    }

    private func roundTrip<T: Codable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }
}
