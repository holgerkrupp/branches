#if os(macOS)
import Foundation
#if SWIFT_PACKAGE
import GitMenuArchitecture
#endif

/// Wording suggestions for an existing graph. By construction it cannot add or remove
/// components, relationships or source paths.
nonisolated public struct ArchitectureRefinement: Equatable, Sendable {
    public struct Component: Equatable, Sendable {
        public var name: String?
        public var summary: String?

        public init(name: String? = nil, summary: String? = nil) {
            self.name = name
            self.summary = summary
        }
    }

    public var summary: String?
    /// Keyed by component ID.
    public var components: [String: Component]

    public init(summary: String? = nil, components: [String: Component] = [:]) {
        self.summary = summary
        self.components = components
    }

    /// Treats the suggestions as untrusted: unknown IDs are ignored and text is bounded.
    public func applied(to architecture: RepositoryArchitecture) -> RepositoryArchitecture {
        var result = architecture
        result.components = architecture.components.map { component in
            guard let suggestion = components[component.id] else { return component }
            var updated = component
            // Target names are facts from the project files; keep them.
            if component.id.hasPrefix("component:"), let name = Self.clean(suggestion.name, limit: 40) {
                updated.name = name
            }
            if let summary = Self.clean(suggestion.summary, limit: 240) {
                updated.summary = component.summary.isEmpty ? summary : "\(summary)\n\(component.summary)"
            }
            return updated
        }
        if let summary = Self.clean(summary, limit: 600) {
            result.summary = "\(summary)\n\n\(architecture.summary)"
        }
        return result
    }

    private static func clean(_ text: String?, limit: Int) -> String? {
        guard let text else { return nil }
        let line = text.split(whereSeparator: { $0.isNewline || $0 == " " }).joined(separator: " ")
        guard !line.isEmpty, !line.contains("://") else { return nil }
        return String(line.prefix(limit))
    }
}

nonisolated public protocol ArchitectureRefinementProvider: Sendable {
    /// `nil` when usable, otherwise why it is not.
    var unavailabilityReason: String? { get }
    func refinement(for architecture: RepositoryArchitecture) async throws -> ArchitectureRefinement
}

/// Baseline for Macs without Apple Intelligence or with refinement turned off.
nonisolated public struct NoOpArchitectureRefinementProvider: ArchitectureRefinementProvider {
    public init() {}
    public var unavailabilityReason: String? { nil }
    public func refinement(for architecture: RepositoryArchitecture) async throws -> ArchitectureRefinement { .init() }
}
#endif
