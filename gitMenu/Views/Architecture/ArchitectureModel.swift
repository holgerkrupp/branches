import CoreGraphics
import Foundation
import Observation

/// View state of one repository's architecture diagram.
@MainActor
@Observable
final class ArchitectureModel {
    private(set) var diagram: ArchitectureDiagram?
    private(set) var stage: ArchitectureStage?
    private(set) var errorMessage: String?
    var selectedID: String?

    @ObservationIgnored private var task: Task<Void, Never>?

    var isLoading: Bool { stage != nil }

    var components: [String: ArchitectureComponent] {
        Dictionary((diagram?.architecture.components ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Starts a generation, replacing any that is still running.
    func load(_ url: URL, revision: String? = nil) {
        task?.cancel()
        errorMessage = nil
        stage = .scanning

        task = Task { [weak self] in
            do {
                let result = try await ArchitecturePipeline().diagram(at: url, revision: revision) { stage in
                    await MainActor.run { [weak self] in
                        guard !Task.isCancelled else { return }
                        self?.stage = stage
                    }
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

    private func finish(_ result: ArchitectureDiagram) {
        diagram = result
        stage = nil
        if let selectedID, !result.architecture.components.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
    }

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
