import Foundation

nonisolated public struct PlanTask: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var isDone: Bool
    public var triage: WorkTriage

    public init(id: UUID = UUID(), title: String, isDone: Bool = false, triage: WorkTriage = WorkTriage()) {
        self.id = id
        self.title = title
        self.isDone = isDone
        self.triage = triage
    }

    private enum CodingKeys: String, CodingKey { case id, title, isDone, triage }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        isDone = try container.decode(Bool.self, forKey: .isDone)
        triage = try container.decodeIfPresent(WorkTriage.self, forKey: .triage) ?? WorkTriage()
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
