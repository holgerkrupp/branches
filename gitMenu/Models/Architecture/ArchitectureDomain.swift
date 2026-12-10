import Foundation

nonisolated public enum ArchitectureComponentKind: String, Codable, Hashable, Sendable {
    case app, ui, state, service, domain, infrastructure, module, file, group, test, unknown
}

nonisolated public enum ArchitectureRelationshipKind: String, Codable, Hashable, Sendable {
    case imports, contains, conformsTo, dependsOn, references, inheritsFrom, unknown
}

/// A logical part of a repository. Carries no visual information.
nonisolated public struct ArchitectureComponent: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public var name: String
    public let kind: ArchitectureComponentKind
    public var summary: String
    public let sourcePaths: [String]
    public let parentID: String?
    public let layer: String

    public init(
        id: String,
        name: String,
        kind: ArchitectureComponentKind,
        summary: String = "",
        sourcePaths: [String] = [],
        parentID: String? = nil,
        layer: String = "unknown"
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.summary = summary
        self.sourcePaths = sourcePaths
        self.parentID = parentID
        self.layer = layer
    }
}

nonisolated public struct ArchitectureRelationship: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let sourceID: String
    public let targetID: String
    public let kind: ArchitectureRelationshipKind
    public var explanation: String?
    public let evidencePaths: [String]

    public init(
        id: String,
        sourceID: String,
        targetID: String,
        kind: ArchitectureRelationshipKind,
        explanation: String? = nil,
        evidencePaths: [String] = []
    ) {
        self.id = id
        self.sourceID = sourceID
        self.targetID = targetID
        self.kind = kind
        self.explanation = explanation
        self.evidencePaths = evidencePaths
    }
}

nonisolated public struct RepositoryArchitecture: Codable, Hashable, Sendable {
    /// Bump when the stored shape changes; older cache entries are discarded.
    public static let schemaVersion = 2

    public let schema: Int
    public let repositoryID: String
    public var revision: String
    public var summary: String
    public var components: [ArchitectureComponent]
    public var relationships: [ArchitectureRelationship]

    public init(
        repositoryID: String,
        revision: String,
        summary: String = "",
        components: [ArchitectureComponent] = [],
        relationships: [ArchitectureRelationship] = [],
        schema: Int = RepositoryArchitecture.schemaVersion
    ) {
        self.schema = schema
        self.repositoryID = repositoryID
        self.revision = revision
        self.summary = summary
        self.components = components
        self.relationships = relationships
    }

    /// Human-readable descriptions of every broken graph invariant. Empty for a sound graph.
    public func integrityIssues() -> [String] {
        var issues: [String] = []
        var parents: [String: String] = [:]
        var ids = Set<String>()

        for component in components {
            if !ids.insert(component.id).inserted { issues.append("Duplicate component \(component.id)") }
            if let parent = component.parentID { parents[component.id] = parent }
        }

        for (child, parent) in parents.sorted(by: { $0.key < $1.key }) {
            if !ids.contains(parent) { issues.append("\(child) has unknown parent \(parent)") }
            var visited: Set<String> = [child]
            var next: String? = parent
            while let current = next {
                if !visited.insert(current).inserted {
                    issues.append("\(child) is part of a parent cycle")
                    break
                }
                next = parents[current]
            }
        }

        var relationshipIDs = Set<String>()
        for relationship in relationships {
            if !relationshipIDs.insert(relationship.id).inserted {
                issues.append("Duplicate relationship \(relationship.id)")
            }
            if !ids.contains(relationship.sourceID) || !ids.contains(relationship.targetID) {
                issues.append("Dangling relationship \(relationship.id)")
            }
        }
        return issues
    }
}
