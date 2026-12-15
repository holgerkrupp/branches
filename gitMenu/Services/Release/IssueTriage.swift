import Foundation

// MARK: - Closing and reopening

/// Why an issue is closed. GitHub is the only supported server that records one;
/// the values are the ones its REST API accepts for `state_reason`.
nonisolated public enum IssueCloseReason: String, CaseIterable, Identifiable, Sendable {
    case completed
    case notPlanned = "not_planned"
    case duplicate

    public var id: String { rawValue }
    public var title: String {
        switch self { case .completed: "Completed"; case .notPlanned: "Not planned"; case .duplicate: "Duplicate" }
    }
    public var symbol: String {
        switch self { case .completed: "checkmark.circle"; case .notPlanned: "minus.circle"; case .duplicate: "doc.on.doc" }
    }

    /// The reasons a kind of server can record; empty when it closes without one.
    public static func supported(by kind: GitProviderKind) -> [IssueCloseReason] {
        kind == .github ? allCases : []
    }
}

/// A change of an issue's state and nothing else.
nonisolated public enum IssueStateChange: Equatable, Sendable {
    /// `nil` keeps the server's default reason.
    case close(IssueCloseReason?)
    case reopen

    public var isReopen: Bool { self == .reopen }

    /// The request body for a kind of server. Only the state (and, on GitHub, why) is sent.
    public func fields(for kind: GitProviderKind) -> [String: String] {
        switch (kind, self) {
        case (.gitlab, .close): return ["state_event": "close"]
        case (.gitlab, .reopen): return ["state_event": "reopen"]
        case (.github, .close(let reason)):
            return reason.map { ["state": "closed", "state_reason": $0.rawValue] } ?? ["state": "closed"]
        case (.github, .reopen): return ["state": "open", "state_reason": "reopened"]
        case (_, .close): return ["state": "closed"]
        case (_, .reopen): return ["state": "open"]
        }
    }

    /// Whether the change would alter this issue; others are left out of a bulk change.
    public func isEligible(_ issue: RemoteIssue) -> Bool { isReopen ? !issue.isOpen : issue.isOpen }
}

// MARK: - Filter and sort

nonisolated public enum IssueStateFilter: String, CaseIterable, Identifiable, Sendable {
    case open, closed, all
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
    public func includes(_ issue: RemoteIssue) -> Bool {
        switch self { case .open: issue.isOpen; case .closed: !issue.isOpen; case .all: true }
    }
}

nonisolated public enum IssueSortKey: String, CaseIterable, Identifiable, Sendable {
    case updated, title, label, number
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

/// What the list shows: state, labels that all must be present, a title phrase, and the order.
nonisolated public struct IssueQuery: Equatable, Sendable {
    public var state = IssueStateFilter.open
    public var labels: Set<String> = []
    public var text = ""
    public var sort = IssueSortKey.updated
    public var ascending = false

    public init() {}

    public var isFiltering: Bool { !labels.isEmpty || !text.trimmingCharacters(in: .whitespaces).isEmpty }

    public mutating func clearFilters() { labels = []; text = "" }

    public func matches(_ issue: RemoteIssue) -> Bool {
        guard state.includes(issue) else { return false }
        if !labels.isEmpty {
            let names = Set(issue.labels.map { $0.name.lowercased() })
            guard labels.allSatisfy({ names.contains($0.lowercased()) }) else { return false }
        }
        let phrase = text.trimmingCharacters(in: .whitespaces)
        if phrase.isEmpty { return true }
        return issue.title.localizedCaseInsensitiveContains(phrase) || "#\(issue.number)" == phrase || String(issue.number) == phrase
    }

    /// Filtered and ordered; equal keys fall back to the number, so the order never flickers.
    public func apply(to issues: [RemoteIssue]) -> [RemoteIssue] {
        var seen: Set<Int> = []
        return issues.filter { matches($0) && seen.insert($0.number).inserted }.sorted { lhs, rhs in
            let order = compare(lhs, rhs)
            if order == .orderedSame { return lhs.number < rhs.number }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    private func compare(_ lhs: RemoteIssue, _ rhs: RemoteIssue) -> ComparisonResult {
        switch sort {
        case .updated:
            let (a, b) = (lhs.updated ?? .distantPast, rhs.updated ?? .distantPast)
            return a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
        case .title:
            return lhs.title.localizedStandardCompare(rhs.title)
        case .label:
            // Issues without labels sort after those with, in either direction of the names.
            let (a, b) = (Self.labelKey(lhs), Self.labelKey(rhs))
            if a.isEmpty != b.isEmpty { return a.isEmpty ? (ascending ? .orderedDescending : .orderedAscending) : (ascending ? .orderedAscending : .orderedDescending) }
            return a.localizedStandardCompare(b)
        case .number:
            return lhs.number == rhs.number ? .orderedSame : (lhs.number < rhs.number ? .orderedAscending : .orderedDescending)
        }
    }

    /// All label names, lower-cased and sorted, so multiple labels order the same way every time.
    static func labelKey(_ issue: RemoteIssue) -> String {
        issue.labels.map { $0.name.lowercased() }.sorted().joined(separator: "\u{1F}")
    }

    /// The label names in a list, for the filter menu.
    public static func labelNames(in issues: [RemoteIssue]) -> [String] {
        var byLowercase: [String: String] = [:]
        for label in issues.flatMap(\.labels) where byLowercase[label.name.lowercased()] == nil { byLowercase[label.name.lowercased()] = label.name }
        return byLowercase.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

// MARK: - Selection

/// Which issues are checked. A bulk change only ever reaches issues that are both checked
/// and still shown by the current filter, so nothing hidden is changed.
nonisolated public struct IssueSelection: Equatable, Sendable {
    public private(set) var numbers: Set<Int> = []
    public init() {}

    public mutating func toggle(_ number: Int) {
        if !numbers.insert(number).inserted { numbers.remove(number) }
    }
    public mutating func selectAll(_ shown: [RemoteIssue]) { numbers.formUnion(shown.map(\.number)) }
    public mutating func deselectAll() { numbers = [] }
    /// Drops what a changed filter hides, so the visible count is the real count.
    public mutating func prune(toShown shown: [RemoteIssue]) { numbers.formIntersection(shown.map(\.number)) }

    public func contains(_ number: Int) -> Bool { numbers.contains(number) }
    public func chosen(from shown: [RemoteIssue]) -> [RemoteIssue] { shown.filter { numbers.contains($0.number) } }

    /// The issues a change would alter, and how many selected ones it leaves alone.
    public func plan(_ change: IssueStateChange, among shown: [RemoteIssue]) -> (eligible: [RemoteIssue], skipped: Int) {
        let chosen = chosen(from: shown)
        let eligible = chosen.filter(change.isEligible)
        return (eligible, chosen.count - eligible.count)
    }
}

// MARK: - Running a bulk change

nonisolated public struct BulkIssueResult: Equatable, Sendable {
    public var succeeded: [Int] = []
    /// Numbers with the server's explanation; these can be retried alone.
    public var failed: [(number: Int, message: String)] = []
    /// Never attempted, because the run was cancelled or the server limited requests.
    public var notAttempted: [Int] = []
    public var stoppedBecause: String?

    public init() {}
    public var retryable: [Int] { failed.map(\.number) + notAttempted }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.succeeded == rhs.succeeded && lhs.notAttempted == rhs.notAttempted && lhs.stoppedBecause == rhs.stoppedBecause
            && lhs.failed.map(\.number) == rhs.failed.map(\.number) && lhs.failed.map(\.message) == rhs.failed.map(\.message)
    }
}

nonisolated public enum BulkIssueRunner {
    /// Applies `change` to each number with at most `concurrency` requests at once. A rate
    /// limit or cancellation stops new requests; finished ones are kept. Failures of single
    /// issues (permissions, refusals) do not stop the others.
    public static func run(
        _ numbers: [Int],
        concurrency: Int = 4,
        progress: (@Sendable (Int) -> Void)? = nil,
        perform: @escaping @Sendable (Int) async throws -> Void
    ) async -> BulkIssueResult {
        var result = BulkIssueResult()
        var outcomes: [Int: Result<Void, Error>] = [:]
        var next = 0
        var halted = false
        await withTaskGroup(of: (Int, Result<Void, Error>).self) { group in
            func launch() {
                guard next < numbers.count, !halted, !Task.isCancelled else { return }
                let number = numbers[next]; next += 1
                group.addTask {
                    do { try await perform(number); return (number, .success(())) } catch { return (number, .failure(error)) }
                }
            }
            for _ in 0..<max(1, concurrency) { launch() }
            while let (number, outcome) = await group.next() {
                outcomes[number] = outcome
                if case .failure(let error) = outcome {
                    if error is CancellationError { halted = true }
                    if case GitProviderError.rateLimited = error { halted = true }
                }
                progress?(outcomes.count)
                launch()
            }
        }
        for number in numbers {
            switch outcomes[number] {
            case .success?: result.succeeded.append(number)
            case .failure(let error)?:
                if error is CancellationError { result.notAttempted.append(number) }
                else if case GitProviderError.rateLimited = error {
                    result.stoppedBecause = error.localizedDescription
                    result.notAttempted.append(number)
                } else { result.failed.append((number, error.localizedDescription)) }
            case nil: result.notAttempted.append(number)
            }
        }
        if result.stoppedBecause == nil, !result.notAttempted.isEmpty { result.stoppedBecause = "Stopped before every issue was changed." }
        return result
    }
}
