#if os(macOS)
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

nonisolated public struct ArchitectureResult: Sendable {
    public let diagram: ArchitectureDiagram
    public let identity: RepositoryIdentity
    public let isFromCache: Bool
    /// Why requested refinement was not applied.
    public let refinementNote: String?
}

/// Cache lookup, then scan → analyze → map → refine → lay out, off the main actor.
nonisolated public struct ArchitecturePipeline: Sendable {
    private let cache: ArchitectureCache
    private let refinement: (any ArchitectureRefinementProvider)?

    /// - Parameter refinement: `nil` produces the purely rule-based result.
    public init(cache: ArchitectureCache = .shared, refinement: (any ArchitectureRefinementProvider)? = nil) {
        self.cache = cache
        self.refinement = refinement
    }

    @concurrent
    public func diagram(
        at url: URL,
        revision: String? = nil,
        ignoringCache: Bool = false,
        progress: @escaping @Sendable (ArchitectureStage) async -> Void = { _ in }
    ) async throws -> ArchitectureResult {
        let snapshots = RepositorySnapshotService()
        let identity = try await snapshots.identity(at: url, revision: revision)
        let note = refinement?.unavailabilityReason
        let refiner = note == nil ? refinement : nil

        func key(_ identity: RepositoryIdentity, _ variant: String) -> ArchitectureCacheKey {
            ArchitectureCacheKey(repositoryID: identity.repositoryID, fingerprint: identity.fingerprint, variant: variant)
        }

        if !ignoringCache, let cached = await cache.diagram(for: key(identity, refiner == nil ? "rules" : "refined")) {
            return ArchitectureResult(diagram: cached, identity: identity, isFromCache: true, refinementNote: note)
        }

        await progress(.scanning)
        let snapshot = try await snapshots.snapshot(at: url, revision: revision)
        // The working copy may have moved since the lookup; key by what was actually read.
        let scanned = RepositoryIdentity(repositoryID: snapshot.repositoryID, revision: snapshot.revision, fingerprint: snapshot.fingerprint)
        await progress(.analyzing)
        let analysis = try await SwiftRepositoryAnalyzer().analyze(snapshot)
        await progress(.building)
        let deterministic = try await DeterministicRepositoryArchitectureService().build(from: snapshot, analysis: analysis)
        try Task.checkCancellation()

        let base = ArchitectureDiagram(architecture: deterministic, layout: ArchitectureDiagram.layout(for: deterministic))
        try? await cache.insert(base, for: key(scanned, "rules"))
        guard let refiner else {
            return ArchitectureResult(diagram: base, identity: scanned, isFromCache: false, refinementNote: note)
        }

        await progress(.refining)
        do {
            let refined = try await refiner.refinement(for: deterministic).applied(to: deterministic)
            try Task.checkCancellation()
            // Refinement changes wording only, so the layout is still valid.
            let diagram = ArchitectureDiagram(architecture: refined, layout: base.layout)
            try? await cache.insert(diagram, for: key(scanned, "refined"))
            return ArchitectureResult(diagram: diagram, identity: scanned, isFromCache: false, refinementNote: nil)
        } catch {
            try Task.checkCancellation()
            return ArchitectureResult(
                diagram: base,
                identity: scanned,
                isFromCache: false,
                refinementNote: "Apple Intelligence could not refine this diagram."
            )
        }
    }
}
#endif
