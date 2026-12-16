import Foundation
import XCTest
@testable import LibraryServices
@testable import ReleaseServices

@MainActor
final class LibraryDatabaseTests: XCTestCase {
    func testStoresLinksGroupsAndRepositories() throws {
        let library = try LibraryDatabase.inMemory()
        XCTAssertTrue(library.snapshot().isEmpty)

        let mapping = AppStoreMapping(appID: "42", appName: "Demo")
        library.setEntry(LibraryEntry(key: "git:github.com/a/b", name: "b", address: "https://github.com/a/b", isRemote: false))
        library.setEntry(LibraryEntry(key: "git:github.com/a/b", name: "renamed", address: nil, isRemote: false))
        library.setMapping(mapping, for: "git:github.com/a/b")
        library.setHidden(true, for: "git:github.com/a/b")
        var group = RepositoryGroup(name: "Kids", members: ["git:github.com/a/b"])
        library.setGroups([group])
        library.setFilters(hidesForks: true, hidesArchived: false)

        var snapshot = library.snapshot()
        XCTAssertEqual(snapshot.entries.map(\.name), ["renamed"])
        XCTAssertEqual(snapshot.mappings["git:github.com/a/b"], mapping)
        XCTAssertEqual(snapshot.hidden, ["git:github.com/a/b"])
        XCTAssertEqual(snapshot.groups, [group])
        XCTAssertTrue(snapshot.hidesForks)

        // Removing a repository from the list keeps its link for later.
        library.removeEntry("git:github.com/a/b")
        group.name = "Games"
        library.setGroups([group])
        snapshot = library.snapshot()
        XCTAssertTrue(snapshot.entries.isEmpty)
        XCTAssertEqual(snapshot.mappings.count, 1)
        XCTAssertEqual(snapshot.groups.map(\.name), ["Games"])

        library.setGroups([], removed: [group.id])
        XCTAssertTrue(library.snapshot().groups.isEmpty)
    }

    func testMovesPathKeysToRemoteKeys() throws {
        let library = try LibraryDatabase.inMemory()
        library.setMapping(AppStoreMapping(appID: "1", appName: "A"), for: "local:/x")
        library.setGroups([RepositoryGroup(name: "G", members: ["local:/x"])])
        library.rekey("local:/x", to: "git:host/x")
        let snapshot = library.snapshot()
        XCTAssertEqual(Array(snapshot.mappings.keys), ["git:host/x"])
        XCTAssertEqual(snapshot.groups.first?.members, ["git:host/x"])
    }

    func testKeyIsTheSameOnEveryMac() {
        XCTAssertEqual(RepositoryKey.make(webURL: URL(string: "https://GitHub.com/Owner/Name.git")), "git:github.com/owner/name")
        XCTAssertNil(RepositoryKey.make(webURL: nil))
        XCTAssertNil(RepositoryKey.make(webURL: URL(fileURLWithPath: "/tmp/repo")))
    }

    func testPinnedKeysPersistInManualOrderAndCanBeCleared() throws {
        let library = try LibraryDatabase.inMemory()
        library.setPinnedKeys(["git:github.com/a/b", "app:42"])
        XCTAssertEqual(library.snapshot().pinnedKeys, ["git:github.com/a/b", "app:42"])

        library.setPinnedKeys([])
        XCTAssertEqual(library.snapshot().pinnedKeys, [])
    }

    func testPortfolioFocusPersistsAndRekeys() throws {
        let library = try LibraryDatabase.inMemory()
        let focus = PortfolioFocus(category: .focusNow, rank: 1, goal: "Ship", reviewDate: Date(timeIntervalSince1970: 42))
        library.setFocus(focus, for: "local:/a")
        XCTAssertEqual(library.snapshot().focuses["local:/a"], focus)
        library.rekey("local:/a", to: "git:github.com/a/b")
        XCTAssertEqual(library.snapshot().focuses["git:github.com/a/b"], focus)
    }

    func testLegacySnapshotHasUnclassifiedFocusOnlyWhenWritten() throws {
        let library = try LibraryDatabase.inMemory()
        XCTAssertTrue(library.snapshot().focuses.isEmpty)
        library.setFocus(PortfolioFocus(), for: "git:github.com/a/b")
        XCTAssertEqual(library.snapshot().focuses["git:github.com/a/b"]?.category, .unclassified)
    }
}

@MainActor
final class PlanStorageTests: XCTestCase {
    func testPlansAreKeptRenamedAndCleared() throws {
        let library = try LibraryDatabase.inMemory()
        let plan = Plan(notes: "Ship it", tasks: [PlanTask(title: "Test"), PlanTask(title: "Done", isDone: true)])
        library.setPlan(plan, for: "/folder")
        XCTAssertEqual(library.snapshot().plans["/folder"], plan)
        XCTAssertEqual(plan.openCount, 1)

        library.rekey("/folder", to: "git:github.com/a/b")
        XCTAssertEqual(library.snapshot().plans, ["git:github.com/a/b": plan])

        library.setPlan(Plan(), for: "git:github.com/a/b")
        XCTAssertTrue(library.snapshot().plans.isEmpty)
    }
}
