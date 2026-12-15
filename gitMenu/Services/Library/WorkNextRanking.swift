import Foundation

/// One open piece of work that may belong on the Work Next shortlist.
nonisolated public struct WorkNextEntry: Identifiable, Equatable, Sendable {
    public let id: String
    /// The app or repository the work belongs to; scopes the list.
    public let scope: String
    public let title: String
    public let triage: WorkTriage
    public let state: WorkItemState
    /// The owner's own order within its source (plan position, issue order).
    public let order: Int
    /// The focus of the project it belongs to.
    public let focus: PortfolioFocusCategory

    public init(id: String, scope: String, title: String, triage: WorkTriage, state: WorkItemState = .actionable, order: Int = 0, focus: PortfolioFocusCategory = .unclassified) {
        self.id = id; self.scope = scope; self.title = title; self.triage = triage; self.state = state; self.order = order; self.focus = focus
    }

    public var isMust: Bool { triage.priority == .must }
    public var isQuickWin: Bool { triage.priority != .notNow && triage.isQuickWin(state: state) }

    /// Why it is listed, in the owner's terms. `nil` when it does not qualify.
    public var reason: String? {
        guard state == .actionable, triage.priority != .notNow else { return nil }
        switch (isMust, isQuickWin) {
        case (true, true): return "Must do · quick win"
        case (true, false): return "Must do"
        case (false, true): return "High impact · small effort"
        case (false, false): return nil
        }
    }
}

/// Deterministic Work Next ordering shared by the portfolio and per-app overviews.
///
/// Blocked, deferred, closed, Not now and untriaged work never qualifies. Must-do work
/// comes before quick wins, so a small task does not displace major strategic work;
/// ties follow the owner's order, then title and id, so the result never depends on
/// input order.
nonisolated public enum WorkNextRanking {
    public static func rank(_ entries: [WorkNextEntry], scope: String? = nil, limit: Int? = nil) -> [WorkNextEntry] {
        var seen: Set<String> = []
        let ordered = entries
            .filter { scope == nil || $0.scope == scope }
            .filter { $0.reason != nil && seen.insert($0.id).inserted }
            .sorted { lhs, rhs in
                if lhs.isMust != rhs.isMust { return lhs.isMust }
                if lhs.order != rhs.order { return lhs.order < rhs.order }
                let byTitle = lhs.title.localizedStandardCompare(rhs.title)
                if byTitle != .orderedSame { return byTitle == .orderedAscending }
                return lhs.id < rhs.id
            }
        return limit.map { Array(ordered.prefix($0)) } ?? ordered
    }
}

/// A way of looking at the same work; an item can appear in several lenses.
/// There is no urgency lens: nothing stored says what is urgent, and it is not guessed.
nonisolated public enum WorkLens: String, CaseIterable, Identifiable, Sendable {
    case workNext, focus, quickWins, niceToHave, deferred, untriaged
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .workNext: "Work Next"; case .focus: "Focus now / next"; case .quickWins: "Quick wins"
        case .niceToHave: "Nice to have"; case .deferred: "Deferred"; case .untriaged: "Untriaged"
        }
    }

    public func contains(_ entry: WorkNextEntry) -> Bool {
        guard entry.state == .actionable else { return false }
        let priority = entry.triage.priority
        switch self {
        case .workNext: return entry.reason != nil
        case .focus: return priority != .notNow && (entry.focus == .focusNow || entry.focus == .next)
        case .quickWins: return entry.isQuickWin
        case .niceToHave: return priority == .nice
        case .deferred: return priority == .notNow
        case .untriaged: return priority == .untriaged
        }
    }
}

extension WorkNextRanking {
    /// Everything in a lens, in Work Next order, without duplicates.
    public static func items(in lens: WorkLens, from entries: [WorkNextEntry], scope: String? = nil) -> [WorkNextEntry] {
        var seen: Set<String> = []
        return entries
            .filter { (scope == nil || $0.scope == scope) && lens.contains($0) && seen.insert($0.id).inserted }
            .sorted { lhs, rhs in
                if lhs.isMust != rhs.isMust { return lhs.isMust }
                if lhs.order != rhs.order { return lhs.order < rhs.order }
                let byTitle = lhs.title.localizedStandardCompare(rhs.title)
                if byTitle != .orderedSame { return byTitle == .orderedAscending }
                return lhs.id < rhs.id
            }
    }
}
