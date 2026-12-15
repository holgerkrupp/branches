#if os(macOS)
import CoreGraphics
import Foundation
import Observation

/// View state of one repository's architecture diagram.
@MainActor
@Observable
final class ArchitectureModel {
    static let refinementDefaultsKey = "useAppleIntelligenceRefinement"

    private(set) var diagram: ArchitectureDiagram?
    private(set) var stage: ArchitectureStage?
    private(set) var errorMessage: String?
    private(set) var note: String?
    /// The repository changed after this diagram was generated.
    private(set) var isStale = false
    var selectedID: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var staleTask: Task<Void, Never>?
    @ObservationIgnored private var identity: RepositoryIdentity?
    @ObservationIgnored private var revision: String?
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var monitor: RepositoryChangeMonitor?

    var isLoading: Bool { stage != nil }

    var components: [String: ArchitectureComponent] {
        Dictionary((diagram?.architecture.components ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Shows the cached diagram or generates one, replacing any work still running.
    func load(_ url: URL, revision: String? = nil, ignoringCache: Bool = false) {
        task?.cancel()
        if url != self.url || revision != self.revision { diagram = nil }
        self.url = url
        self.revision = revision
        errorMessage = nil
        note = nil
        stage = .scanning

        let refinement: (any ArchitectureRefinementProvider)? =
            UserDefaults.standard.bool(forKey: Self.refinementDefaultsKey) ? AppleIntelligenceRefinementProvider() : nil

        task = Task { [weak self] in
            do {
                let result = try await ArchitecturePipeline(refinement: refinement)
                    .diagram(at: url, revision: revision, ignoringCache: ignoringCache) { [weak self] stage in
                        await self?.report(stage)
                    }
                try Task.checkCancellation()
                self?.finish(result)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self?.errorMessage = error.localizedDescription
                self?.stage = nil
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        stage = nil
    }

    private func report(_ stage: ArchitectureStage) {
        guard !Task.isCancelled else { return }
        self.stage = stage
    }

    private func finish(_ result: ArchitectureResult) {
        diagram = result.diagram
        identity = result.identity
        note = result.refinementNote
        isStale = false
        stage = nil
        if let selectedID, !result.diagram.architecture.components.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
    }

    // MARK: - Staleness

    /// Watches a checkout. Changes only mark the diagram stale; nothing is regenerated.
    func startMonitoring(_ url: URL) {
        let monitor = RepositoryChangeMonitor(debounce: .seconds(2)) { [weak self] in
            self?.checkStaleness()
        }
        monitor.startMonitoring(url)
        self.monitor = monitor
    }

    func stop() {
        monitor?.stopMonitoring()
        monitor = nil
        staleTask?.cancel()
        staleTask = nil
        cancel()
    }

    /// Compares commit and tracked file state with the diagram's. One check at a time.
    func checkStaleness() {
        guard staleTask == nil, revision == nil, !isLoading, let url, let identity else { return }
        staleTask = Task { [weak self] in
            let current = try? await RepositorySnapshotService().identity(at: url)
            guard !Task.isCancelled, let self else { return }
            if let current, self.identity == identity {
                self.isStale = current.fingerprint != identity.fingerprint
            }
            self.staleTask = nil
        }
    }

    // MARK: - Selection

    /// Nearest node from the selection in the given direction, for keyboard navigation.
    func moveSelection(dx: CGFloat, dy: CGFloat) {
        guard let nodes = diagram?.layout.nodes, !nodes.isEmpty else { return }
        guard let current = nodes.first(where: { $0.id == selectedID }) else {
            selectedID = nodes.min { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }?.id
            return
        }
        let candidates = nodes.compactMap { node -> (String, CGFloat)? in
            let offset = CGPoint(x: node.center.x - current.center.x, y: node.center.y - current.center.y)
            let forward = offset.x * dx + offset.y * dy
            guard node.id != current.id, forward > 1 else { return nil }
            let sideways = abs(offset.x * dy) + abs(offset.y * dx)
            return (node.id, forward + sideways * 2)
        }
        if let next = candidates.min(by: { $0.1 < $1.1 }) { selectedID = next.0 }
    }
}
#endif
