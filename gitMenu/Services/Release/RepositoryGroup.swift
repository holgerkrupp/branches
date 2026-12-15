import Foundation

/// A user-defined folder in the sidebar.
nonisolated public struct RepositoryGroup: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    /// Stable keys of the repositories in this group.
    public var members: Set<String>
    public var isCollapsed: Bool

    public init(id: UUID = UUID(), name: String, members: Set<String> = [], isCollapsed: Bool = false) {
        self.id = id
        self.name = name
        self.members = members
        self.isCollapsed = isCollapsed
    }
}

nonisolated extension [RepositoryGroup] {
    public func group(of key: String) -> RepositoryGroup? {
        first { $0.members.contains(key) }
    }

    /// A repository is in at most one group; `nil` takes it out of all of them.
    public mutating func move(_ key: String, to groupID: RepositoryGroup.ID?) {
        // A target that no longer exists leaves the repository where it is.
        guard groupID == nil || contains(where: { $0.id == groupID }) else { return }
        for index in indices {
            if self[index].id == groupID {
                self[index].members.insert(key)
            } else {
                self[index].members.remove(key)
            }
        }
    }

    public mutating func shift(_ groupID: RepositoryGroup.ID, by offset: Int) {
        guard let index = firstIndex(where: { $0.id == groupID }), indices.contains(index + offset) else { return }
        swapAt(index, index + offset)
    }
}
