import Foundation

nonisolated public enum WorkPriority: String, Codable, CaseIterable, Sendable { case untriaged, must, should, nice, notNow }
nonisolated public enum WorkImpact: String, Codable, CaseIterable, Sendable { case unknown, low, medium, high }
nonisolated public enum WorkEffort: String, Codable, CaseIterable, Sendable { case unknown, small, medium, large }
nonisolated public enum WorkItemState: String, Codable, Sendable { case actionable, blocked, deferred, closed }

nonisolated public struct WorkTriage: Codable, Equatable, Hashable, Sendable {
    public var priority: WorkPriority
    public var impact: WorkImpact
    public var effort: WorkEffort
    public init(priority: WorkPriority = .untriaged, impact: WorkImpact = .unknown, effort: WorkEffort = .unknown) {
        self.priority = priority; self.impact = impact; self.effort = effort
    }
    public func isQuickWin(state: WorkItemState) -> Bool { state == .actionable && impact == .high && effort == .small }
}

nonisolated public struct RemoteIssueTriageKey: Codable, Hashable, Sendable {
    public let repository: String; public let number: Int; public let isPullRequest: Bool
    public init(repository: String, number: Int, isPullRequest: Bool = false) { self.repository = repository.lowercased(); self.number = number; self.isPullRequest = isPullRequest }
    public var storageKey: String { "issue:\(repository):\(isPullRequest ? "pr" : "issue"):\(number)" }
}

extension WorkPriority { public var title: String { switch self { case .untriaged: "Untriaged"; case .must: "Must do"; case .should: "Should do"; case .nice: "Nice to have"; case .notNow: "Not now" } } }
extension WorkImpact { public var title: String { rawValue.capitalized } }
extension WorkEffort { public var title: String { rawValue.capitalized } }
