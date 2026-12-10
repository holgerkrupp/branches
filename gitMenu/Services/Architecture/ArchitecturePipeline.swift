import CoreGraphics
import Foundation
#if SWIFT_PACKAGE
import GitMenuArchitecture
#endif

/// A semantic architecture together with its separately computed layout.
nonisolated public struct ArchitectureDiagram: Codable, Equatable, Sendable {
    public let architecture: RepositoryArchitecture
    public let layout: ArchitectureLayout

    public init(architecture: RepositoryArchitecture, layout: ArchitectureLayout) {
        self.architecture = architecture
        self.layout = layout
    }

    public static let nodeSize = CGSize(width: 216, height: 74)

    /// Containers become layout groups, everything else becomes a node.
    public static func layout(
        for architecture: RepositoryArchitecture,
        using algorithm: any ArchitectureLayoutAlgorithm = ArchitectureLayoutEngine(
            horizontalSpacing: 36,
            verticalSpacing: 64,
            canvasPadding: 32,
            maximumNodesPerRow: 4,
            maximumRowWidth: 1_400,
            groupHeaderHeight: 22
        )
    ) -> ArchitectureLayout {
        let members = Dictionary(grouping: architecture.components.filter { $0.parentID != nil }, by: { $0.parentID! })
        let nodes = architecture.components
            .filter { members[$0.id] == nil }
            .map { ArchitectureNode(id: $0.id, size: nodeSize) }
        let groups = members.keys.sorted().map { id in
            ArchitectureGroup(
                id: id,
                groupIDs: members[id]!.map(\.id).filter { members[$0] != nil },
                nodeIDs: members[id]!.map(\.id).filter { members[$0] == nil },
                padding: 18
            )
        }
        let edges = architecture.relationships.map {
            ArchitectureEdge(id: $0.id, source: $0.sourceID, destination: $0.targetID)
        }
        return algorithm.layout(ArchitectureGraph(nodes: nodes, edges: edges, groups: groups))
    }
}

nonisolated public enum ArchitectureStage: String, Sendable {
    case scanning = "Scanning files…"
    case analyzing = "Analyzing sources…"
    case building = "Building graph…"
    case refining = "Refining with Apple Intelligence…"
    case layingOut = "Laying out diagram…"
}

/// Scan → analyze → map → lay out, entirely off the main actor.
nonisolated public struct ArchitecturePipeline: Sendable {
    public init() {}

    @concurrent
    public func diagram(
        at url: URL,
        revision: String? = nil,
        progress: @escaping @Sendable (ArchitectureStage) async -> Void = { _ in }
    ) async throws -> ArchitectureDiagram {
        await progress(.scanning)
        let snapshot = try await RepositorySnapshotService().snapshot(at: url, revision: revision)
        await progress(.analyzing)
        let analysis = try await SwiftRepositoryAnalyzer().analyze(snapshot)
        await progress(.building)
        let architecture = try await DeterministicRepositoryArchitectureService().build(from: snapshot, analysis: analysis)
        try Task.checkCancellation()
        await progress(.layingOut)
        return ArchitectureDiagram(architecture: architecture, layout: ArchitectureDiagram.layout(for: architecture))
    }
}
