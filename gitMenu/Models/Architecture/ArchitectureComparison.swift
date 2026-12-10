import Foundation

nonisolated public struct ArchitectureComponentChange: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let before: ArchitectureComponent
    public let after: ArchitectureComponent

    public var addedPaths: [String] { Set(after.sourcePaths).subtracting(before.sourcePaths).sorted() }
    public var removedPaths: [String] { Set(before.sourcePaths).subtracting(after.sourcePaths).sorted() }
}

/// Factual structural difference between two architecture graphs. Components and
/// relationships are matched by their stable IDs; wording changes are ignored.
nonisolated public struct ArchitectureComparison: Codable, Hashable, Sendable {
    public let fromRevision: String
    public let toRevision: String
    public let addedComponents: [ArchitectureComponent]
    public let removedComponents: [ArchitectureComponent]
    public let changedComponents: [ArchitectureComponentChange]
    public let addedRelationships: [ArchitectureRelationship]
    public let removedRelationships: [ArchitectureRelationship]

    public var isEmpty: Bool {
        addedComponents.isEmpty && removedComponents.isEmpty && changedComponents.isEmpty
            && addedRelationships.isEmpty && removedRelationships.isEmpty
    }

    public init(from: RepositoryArchitecture, to: RepositoryArchitecture) {
        fromRevision = from.revision
        toRevision = to.revision

        let oldComponents = Dictionary(from.components.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let newComponents = Dictionary(to.components.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        addedComponents = newComponents.keys.filter { oldComponents[$0] == nil }.sorted().map { newComponents[$0]! }
        removedComponents = oldComponents.keys.filter { newComponents[$0] == nil }.sorted().map { oldComponents[$0]! }
        changedComponents = oldComponents.keys.sorted().compactMap { id in
            guard let before = oldComponents[id], let after = newComponents[id],
                  before.sourcePaths != after.sourcePaths || before.kind != after.kind || before.parentID != after.parentID else {
                return nil
            }
            return ArchitectureComponentChange(id: id, before: before, after: after)
        }

        let oldRelationships = Dictionary(from.relationships.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let newRelationships = Dictionary(to.relationships.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        addedRelationships = newRelationships.keys.filter { oldRelationships[$0] == nil }.sorted().map { newRelationships[$0]! }
        removedRelationships = oldRelationships.keys.filter { newRelationships[$0] == nil }.sorted().map { oldRelationships[$0]! }
    }
}
