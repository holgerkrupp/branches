import XCTest
@testable import LibraryServices

final class WorkTriageTests: XCTestCase {
    func testQuickWinRequiresActionableHighImpactAndSmallEffort() {
        let value = WorkTriage(priority: .must, impact: .high, effort: .small)
        XCTAssertTrue(value.isQuickWin(state: .actionable))
        XCTAssertFalse(value.isQuickWin(state: .blocked))
        XCTAssertFalse(value.isQuickWin(state: .deferred))
        XCTAssertFalse(value.isQuickWin(state: .closed))
        XCTAssertFalse(WorkTriage(impact: .low, effort: .small).isQuickWin(state: .actionable))
        XCTAssertFalse(WorkTriage(impact: .high, effort: .unknown).isQuickWin(state: .actionable))
    }

    func testLegacyPlanTaskDefaultsToUntriagedUnknown() throws {
        let data = Data(#"{"id":"00000000-0000-0000-0000-000000000001","title":"Old","isDone":false}"#.utf8)
        let task = try JSONDecoder().decode(PlanTask.self, from: data)
        XCTAssertEqual(task.triage, WorkTriage())
    }

    func testIssueIdentitySeparatesRepositoriesAndPullRequests() {
        XCTAssertNotEqual(RemoteIssueTriageKey(repository: "GitHub.com/Owner/App", number: 7).storageKey,
                          RemoteIssueTriageKey(repository: "github.com/owner/other", number: 7).storageKey)
        XCTAssertNotEqual(RemoteIssueTriageKey(repository: "github.com/owner/app", number: 7).storageKey,
                          RemoteIssueTriageKey(repository: "github.com/owner/app", number: 7, isPullRequest: true).storageKey)
    }
}
