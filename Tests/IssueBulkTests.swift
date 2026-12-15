import XCTest
@testable import ReleaseServices

private final class Server: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [URLRequest] = []
    let answer: (URLRequest) -> (String, Int)
    init(_ answer: @escaping (URLRequest) -> (String, Int)) { self.answer = answer }
    var requests: [URLRequest] { lock.withLock { log } }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        lock.withLock { log.append(request) }
        let (body, status) = answer(request)
        return (Data(body.utf8), status)
    }
}

private func issue(_ number: Int, _ title: String, open: Bool = true, labels: [String] = [], updated: TimeInterval = 0) -> RemoteIssue {
    RemoteIssue(number: number, title: title, isOpen: open, body: "", author: "a",
                labels: labels.map { .init(name: $0, color: "ffffff") }, commentCount: 0,
                created: nil, updated: Date(timeIntervalSince1970: updated), webURL: URL(string: "https://x/\(number)")!)
}

final class IssueBulkTests: XCTestCase {
    private let sample = [
        issue(1, "Crash on launch", labels: ["bug", "ios"], updated: 30),
        issue(2, "Add dark mode", labels: ["enhancement"], updated: 20),
        issue(3, "crash when offline", open: false, labels: ["bug"], updated: 10),
        issue(4, "Docs typo", updated: 40),
        issue(5, "Another bug", labels: ["Bug"], updated: 5)
    ]

    // MARK: Filter and sort

    func testStateTitleAndLabelFiltersCombine() {
        var query = IssueQuery(); query.state = .all
        XCTAssertEqual(query.apply(to: sample).count, 5)
        query.text = "CRASH"
        XCTAssertEqual(Set(query.apply(to: sample).map(\.number)), [1, 3])
        query.labels = ["bug"]
        XCTAssertEqual(Set(query.apply(to: sample).map(\.number)), [1, 3])
        query.labels = ["bug", "ios"]
        XCTAssertEqual(query.apply(to: sample).map(\.number), [1])
        query.state = .closed; query.labels = []
        XCTAssertEqual(query.apply(to: sample).map(\.number), [3])
        query.clearFilters()
        XCTAssertFalse(query.isFiltering)
    }

    func testLabelMatchingIgnoresCaseAndNumberSearchWorks() {
        var query = IssueQuery(); query.labels = ["BUG"]
        XCTAssertEqual(Set(query.apply(to: sample).map(\.number)), [1, 5])
        query.labels = []; query.text = "#4"
        XCTAssertEqual(query.apply(to: sample).map(\.number), [4])
    }

    func testSortByTitleInBothDirections() {
        var query = IssueQuery(); query.state = .all; query.sort = .title; query.ascending = true
        XCTAssertEqual(query.apply(to: sample).map(\.number), [2, 5, 1, 3, 4])
        query.ascending = false
        XCTAssertEqual(query.apply(to: sample).map(\.number), [4, 3, 1, 5, 2])
    }

    func testSortByLabelIsDeterministicAndUnlabeledComesLast() {
        var query = IssueQuery(); query.state = .all; query.sort = .label; query.ascending = true
        // "bug" before "bug+ios" before "enhancement"; equal keys fall back to the number.
        XCTAssertEqual(query.apply(to: sample).map(\.number), [3, 5, 1, 2, 4])
        XCTAssertEqual(query.apply(to: sample.reversed()).map(\.number), [3, 5, 1, 2, 4])
        query.ascending = false
        XCTAssertEqual(query.apply(to: sample).map(\.number), [2, 1, 3, 5, 4])
    }

    func testDefaultOrderIsMostRecentlyUpdated() {
        var query = IssueQuery(); query.state = .all
        XCTAssertEqual(query.apply(to: sample).map(\.number), [4, 1, 2, 3, 5])
    }

    func testLabelNamesAreUniqueIgnoringCase() {
        XCTAssertEqual(IssueQuery.labelNames(in: sample), ["bug", "enhancement", "ios"])
    }

    // MARK: Selection

    func testSelectAllMatchingThenExcludeAndCount() {
        var query = IssueQuery(); query.labels = ["bug"]
        let shown = query.apply(to: sample)
        var selection = IssueSelection()
        selection.selectAll(shown)
        selection.toggle(5)
        XCTAssertEqual(selection.chosen(from: shown).map(\.number), [1])
        selection.deselectAll()
        XCTAssertTrue(selection.chosen(from: shown).isEmpty)
    }

    func testChangingTheFilterNeverLeavesHiddenIssuesSelected() {
        var selection = IssueSelection()
        selection.selectAll(sample)
        var query = IssueQuery(); query.text = "dark"
        let shown = query.apply(to: sample)
        selection.prune(toShown: shown)
        XCTAssertEqual(selection.numbers, [2])
        // Even without pruning, a plan only reaches what is shown.
        var stale = IssueSelection(); stale.selectAll(sample)
        XCTAssertEqual(stale.plan(.close(nil), among: shown).eligible.map(\.number), [2])
    }

    func testMixedSelectionOnlyMutatesEligibleIssues() {
        var selection = IssueSelection(); selection.selectAll(sample)
        let close = selection.plan(.close(.completed), among: sample)
        XCTAssertEqual(close.eligible.map(\.number), [1, 2, 4, 5])
        XCTAssertEqual(close.skipped, 1)
        let reopen = selection.plan(.reopen, among: sample)
        XCTAssertEqual(reopen.eligible.map(\.number), [3])
        XCTAssertEqual(reopen.skipped, 4)
    }

    // MARK: API mapping

    func testStateAndReasonMapping() {
        XCTAssertEqual(IssueStateChange.close(nil).fields(for: .github), ["state": "closed"])
        XCTAssertEqual(IssueStateChange.close(.completed).fields(for: .github), ["state": "closed", "state_reason": "completed"])
        XCTAssertEqual(IssueStateChange.close(.notPlanned).fields(for: .github), ["state": "closed", "state_reason": "not_planned"])
        XCTAssertEqual(IssueStateChange.close(.duplicate).fields(for: .github), ["state": "closed", "state_reason": "duplicate"])
        XCTAssertEqual(IssueStateChange.reopen.fields(for: .github), ["state": "open", "state_reason": "reopened"])
        XCTAssertEqual(IssueStateChange.close(.notPlanned).fields(for: .gitlab), ["state_event": "close"])
        XCTAssertEqual(IssueStateChange.reopen.fields(for: .gitlab), ["state_event": "reopen"])
        XCTAssertEqual(IssueStateChange.close(.completed).fields(for: .gitea), ["state": "closed"])
        XCTAssertEqual(IssueStateChange.reopen.fields(for: .gitea), ["state": "open"])
        XCTAssertEqual(IssueCloseReason.supported(by: .github), IssueCloseReason.allCases)
        XCTAssertTrue(IssueCloseReason.supported(by: .gitlab).isEmpty)
    }

    func testClientSendsOnlyTheStateFields() async throws {
        let server = Server { _ in (#"{"number":7,"title":"t","state":"closed","html_url":"https://github.com/a/b/issues/7"}"#, 200) }
        let client = GitProviderClient(host: .github, token: "t", transport: server)
        let changed = try await client.setIssueState("a/b", number: 7, change: .close(.notPlanned))
        XCTAssertFalse(changed.isOpen)
        let request = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertTrue(request.url!.absoluteString.hasSuffix("/repos/a/b/issues/7"))
        let body = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String]
        XCTAssertEqual(body, ["state": "closed", "state_reason": "not_planned"])
    }

    // MARK: Pagination

    func testIssueListSaysWhenThePageLimitCutItOff() async throws {
        let page = "[" + (1...100).map { #"{"number":\#($0),"title":"t","state":"open","html_url":"https://github.com/a/b/issues/\#($0)"}"# }.joined(separator: ",") + "]"
        let server = Server { request in
            request.url!.absoluteString.contains("page=3") ? ("[]", 200) : (page, 200)
        }
        let client = GitProviderClient(host: .github, token: "t", transport: server)
        let limited = try await client.issueList("a/b", open: true, maximumPages: 2)
        XCTAssertFalse(limited.isComplete)
        let all = try await client.issueList("a/b", open: true, maximumPages: 5)
        XCTAssertTrue(all.isComplete)
        XCTAssertEqual(server.requests.count, 5)
    }

    func testPullRequestsAreNotListed() async throws {
        let body = #"[{"number":1,"title":"i","state":"open","html_url":"https://github.com/a/b/issues/1"},{"number":2,"title":"p","state":"open","html_url":"https://github.com/a/b/pull/2","pull_request":{}}]"#
        let client = GitProviderClient(host: .github, token: "t", transport: Server { _ in (body, 200) })
        let list = try await client.issueList("a/b", open: true, maximumPages: 1)
        XCTAssertEqual(list.issues.map(\.number), [1])
    }

    // MARK: Partial failures

    func testPartialFailuresAreReportedAndRetryableWithoutRepeatingSuccesses() async {
        let result = await BulkIssueRunner.run([1, 2, 3, 4], concurrency: 2) { number in
            if number == 2 { throw GitProviderError.forbidden("github.com") }
        }
        XCTAssertEqual(result.succeeded, [1, 3, 4])
        XCTAssertEqual(result.failed.map(\.number), [2])
        XCTAssertEqual(result.retryable, [2])
        XCTAssertNil(result.stoppedBecause)
        let retried = await BulkIssueRunner.run(result.retryable) { _ in }
        XCTAssertEqual(retried.succeeded, [2])
    }

    func testRateLimitStopsNewRequestsAndKeepsFinishedWork() async {
        let limit = GitProviderError.rateLimited(host: "github.com", until: Date(timeIntervalSince1970: 0))
        let result = await BulkIssueRunner.run([1, 2, 3, 4, 5], concurrency: 1) { number in
            if number == 3 { throw limit }
        }
        XCTAssertEqual(result.succeeded, [1, 2])
        XCTAssertEqual(result.notAttempted, [3, 4, 5])
        XCTAssertNotNil(result.stoppedBecause)
        XCTAssertTrue(result.failed.isEmpty)
    }

    func testConcurrencyIsBounded() async {
        let counter = Counter()
        _ = await BulkIssueRunner.run(Array(1...12), concurrency: 3) { _ in
            await counter.enter()
            try? await Task.sleep(for: .milliseconds(5))
            await counter.leave()
        }
        let peak = await counter.peak
        XCTAssertLessThanOrEqual(peak, 3)
    }
}

private actor Counter {
    private var running = 0
    private(set) var peak = 0
    func enter() { running += 1; peak = max(peak, running) }
    func leave() { running -= 1 }
}
