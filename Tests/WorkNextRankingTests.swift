import XCTest
@testable import LibraryServices

final class WorkNextRankingTests: XCTestCase {
    private func entry(_ id: String, scope: String = "a", _ triage: WorkTriage, state: WorkItemState = .actionable, order: Int = 0, title: String? = nil) -> WorkNextEntry {
        WorkNextEntry(id: id, scope: scope, title: title ?? id, triage: triage, state: state, order: order)
    }
    private let must = WorkTriage(priority: .must)
    private let quick = WorkTriage(priority: .should, impact: .high, effort: .small)

    func testMustDoComesBeforeQuickWin() {
        let ranked = WorkNextRanking.rank([entry("quick", quick), entry("big", must, order: 9)])
        XCTAssertEqual(ranked.map(\.id), ["big", "quick"])
    }

    func testExcludesBlockedDeferredNotNowAndUntriaged() {
        let ranked = WorkNextRanking.rank([
            entry("blocked", must, state: .blocked),
            entry("deferred", must, state: .deferred),
            entry("closed", must, state: .closed),
            entry("notnow", WorkTriage(priority: .notNow, impact: .high, effort: .small)),
            entry("untriaged", WorkTriage()),
            entry("lowvalue", WorkTriage(priority: .should, impact: .low, effort: .small)),
            entry("ok", must)
        ])
        XCTAssertEqual(ranked.map(\.id), ["ok"])
    }

    func testScopeNeverLeaksOtherApps() {
        let all = [entry("a1", scope: "a", must), entry("b1", scope: "b", must)]
        XCTAssertEqual(WorkNextRanking.rank(all, scope: "a").map(\.id), ["a1"])
        XCTAssertEqual(WorkNextRanking.rank(all, scope: "none"), [])
    }

    func testOrderIsDeterministicAndIgnoresInputOrder() {
        let items = [entry("c", must, order: 1, title: "Beta"), entry("a", must, order: 1, title: "Alpha"), entry("b", must, order: 0, title: "Zed")]
        XCTAssertEqual(WorkNextRanking.rank(items).map(\.id), ["b", "a", "c"])
        XCTAssertEqual(WorkNextRanking.rank(items.reversed()).map(\.id), ["b", "a", "c"])
    }

    func testDuplicatesCollapseAndLimitApplies() {
        let items = [entry("x", must), entry("x", must), entry("y", must, order: 1), entry("z", must, order: 2)]
        XCTAssertEqual(WorkNextRanking.rank(items, limit: 2).map(\.id), ["x", "y"])
    }

    func testReasonLabels() {
        XCTAssertEqual(entry("1", must).reason, "Must do")
        XCTAssertEqual(entry("2", quick).reason, "High impact · small effort")
        XCTAssertEqual(entry("3", WorkTriage(priority: .must, impact: .high, effort: .small)).reason, "Must do · quick win")
    }

    func testLensesAreOverlappingViewsNotCategories() {
        let both = WorkNextEntry(id: "1", scope: "a", title: "x", triage: WorkTriage(priority: .should, impact: .high, effort: .small), focus: .focusNow)
        let nice = WorkNextEntry(id: "2", scope: "a", title: "y", triage: WorkTriage(priority: .nice), focus: .paused)
        let deferred = WorkNextEntry(id: "3", scope: "a", title: "z", triage: WorkTriage(priority: .notNow), focus: .focusNow)
        let raw = WorkNextEntry(id: "4", scope: "a", title: "w", triage: WorkTriage())
        let all = [both, nice, deferred, raw]
        XCTAssertEqual(WorkNextRanking.items(in: .quickWins, from: all).map(\.id), ["1"])
        XCTAssertEqual(WorkNextRanking.items(in: .focus, from: all).map(\.id), ["1"])
        XCTAssertEqual(WorkNextRanking.items(in: .niceToHave, from: all).map(\.id), ["2"])
        XCTAssertEqual(WorkNextRanking.items(in: .deferred, from: all).map(\.id), ["3"])
        XCTAssertEqual(WorkNextRanking.items(in: .untriaged, from: all).map(\.id), ["4"])
        XCTAssertEqual(WorkNextRanking.items(in: .workNext, from: all).map(\.id), ["1"])
    }

    func testBlockedWorkIsInNoLens() {
        let blocked = WorkNextEntry(id: "b", scope: "a", title: "b", triage: WorkTriage(priority: .must), state: .blocked, focus: .focusNow)
        for lens in WorkLens.allCases { XCTAssertTrue(WorkNextRanking.items(in: lens, from: [blocked]).isEmpty) }
    }
}
