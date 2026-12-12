import Foundation

nonisolated public struct PlanTask: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var isDone: Bool

    public init(id: UUID = UUID(), title: String, isDone: Bool = false) {
        self.id = id
        self.title = title
        self.isDone = isDone
    }
}

/// What the user intends to do with a repository or app.
nonisolated public struct Plan: Codable, Equatable, Sendable {
    public var notes: String
    public var tasks: [PlanTask]

    public init(notes: String = "", tasks: [PlanTask] = []) {
        self.notes = notes
        self.tasks = tasks
    }

    public var isEmpty: Bool { notes.isEmpty && tasks.isEmpty }
    public var openCount: Int { tasks.filter { !$0.isDone }.count }
}
