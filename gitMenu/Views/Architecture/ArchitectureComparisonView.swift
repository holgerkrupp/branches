#if os(macOS)
import Observation
import SwiftUI

@MainActor
@Observable
final class ArchitectureComparisonModel {
    private(set) var comparison: ArchitectureComparison?
    private(set) var from: ArchitectureDiagram?
    private(set) var to: ArchitectureDiagram?
    private(set) var progress: String?
    private(set) var errorMessage: String?

    @ObservationIgnored private var task: Task<Void, Never>?

    /// Analyzes both revisions (reusing the cache) and diffs the two graphs. Wording
    /// refinement is deliberately left out: the comparison is purely structural.
    func load(_ url: URL, from: ArchitectureRevision, to: ArchitectureRevision) {
        task?.cancel()
        comparison = nil
        errorMessage = nil
        progress = "Analyzing \(from.title)…"

        task = Task { [weak self] in
            do {
                let pipeline = ArchitecturePipeline()
                let old = try await pipeline.diagram(at: url, revision: from.reference).diagram
                try Task.checkCancellation()
                self?.progress = "Analyzing \(to.title)…"
                let new = try await pipeline.diagram(at: url, revision: to.reference).diagram
                try Task.checkCancellation()
                self?.from = old
                self?.to = new
                self?.comparison = ArchitectureComparison(from: old.architecture, to: new.architecture)
                self?.progress = nil
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self?.errorMessage = error.localizedDescription
                self?.progress = nil
            }
        }
    }

    func cancel() {
        task?.cancel()
        progress = nil
    }
}

/// The newer diagram with additions and changes outlined, beside a list of all differences.
struct ArchitectureComparisonView: View {
    let repository: Repository
    let from: ArchitectureRevision
    let to: ArchitectureRevision

    @State private var model = ArchitectureComparisonModel()
    @State private var zoomController = ZoomController()
    @State private var selectedID: String?

    var body: some View {
        Group {
            if let errorMessage = model.errorMessage {
                ContentUnavailableView("Comparison Failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
            } else if let comparison = model.comparison, let old = model.from, let new = model.to {
                HStack(spacing: 0) {
                    diagram(new, comparison: comparison)
                    Divider()
                    changes(comparison, old: old.architecture, new: new.architecture)
                        .frame(width: 300)
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(model.progress ?? "Comparison cancelled").foregroundStyle(.secondary)
                    if model.progress != nil {
                        Button("Cancel") { model.cancel() }
                    } else {
                        Button("Compare Again") { model.load(repository.url, from: from, to: to) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: [from, to]) {
            selectedID = nil
            model.load(repository.url, from: from, to: to)
        }
        .onDisappear { model.cancel() }
    }

    private func diagram(_ diagram: ArchitectureDiagram, comparison: ArchitectureComparison) -> some View {
        var markers: [String: Color] = [:]
        for component in comparison.addedComponents { markers[component.id] = .green }
        for change in comparison.changedComponents { markers[change.id] = .orange }
        let components = Dictionary(diagram.architecture.components.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let size = CGSize(width: max(1, diagram.layout.bounds.maxX), height: max(1, diagram.layout.bounds.maxY))
        let selection = $selectedID
        let finalMarkers = markers

        return ZoomableScrollView(controller: zoomController, contentSize: size) {
            ArchitectureCanvas(
                diagram: diagram,
                components: components,
                selectedID: selection,
                markers: finalMarkers,
                onPan: { zoomController.pan(dx: $0.width, dy: $0.height) }
            )
        }
        .overlay(alignment: .bottomLeading) {
            HStack(spacing: 12) {
                Label("Added", systemImage: "square").foregroundStyle(.green)
                Label("Changed", systemImage: "square").foregroundStyle(.orange)
                Button("Fit") { zoomController.fit() }
            }
            .font(.caption)
            .padding(8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .padding(10)
        }
    }

    private func changes(
        _ comparison: ArchitectureComparison,
        old: RepositoryArchitecture,
        new: RepositoryArchitecture
    ) -> some View {
        // Folder names repeat across modules, so qualify each with its module.
        let all = Dictionary((old.components + new.components).map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        let names = all.mapValues { component in
            component.parentID.flatMap { all[$0] }.map { "\($0.name) / \(component.name)" } ?? component.name
        }
        let describe: (ArchitectureRelationship) -> String = {
            "\(names[$0.sourceID] ?? $0.sourceID) → \(names[$0.targetID] ?? $0.targetID)"
        }

        return List {
            Section {
                Text("\(from.title) → \(to.title)").font(.callout.weight(.medium))
                if comparison.isEmpty {
                    Text("No structural differences.").foregroundStyle(.secondary)
                }
            }
            section("Added Components", comparison.addedComponents, "plus.circle.fill", .green) { component in
                Button(names[component.id] ?? component.name) { selectedID = component.id }
                    .buttonStyle(.plain)
            }
            section("Removed Components", comparison.removedComponents, "minus.circle.fill", .red) { component in
                VStack(alignment: .leading) {
                    Text(names[component.id] ?? component.name)
                    Text("\(component.sourcePaths.count) files").font(.caption).foregroundStyle(.secondary)
                }
            }
            section("Changed Components", comparison.changedComponents, "pencil.circle.fill", .orange) { change in
                Button {
                    selectedID = change.id
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(names[change.id] ?? change.after.name)
                        if change.before.kind != change.after.kind {
                            Text("\(change.before.kind.title) → \(change.after.kind.title)").font(.caption)
                        }
                        ForEach(change.addedPaths, id: \.self) { path in
                            Text("+ \(path)").font(.caption).foregroundStyle(.green).lineLimit(1).truncationMode(.head)
                        }
                        ForEach(change.removedPaths, id: \.self) { path in
                            Text("− \(path)").font(.caption).foregroundStyle(.red).lineLimit(1).truncationMode(.head)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            section("Added Relationships", comparison.addedRelationships, "arrow.right.circle.fill", .green) {
                Text(describe($0))
            }
            section("Removed Relationships", comparison.removedRelationships, "arrow.right.circle", .red) {
                Text(describe($0))
            }
        }
    }

    @ViewBuilder
    private func section<Item: Identifiable>(
        _ title: String,
        _ items: [Item],
        _ symbol: String,
        _ color: Color,
        @ViewBuilder row: @escaping (Item) -> some View
    ) -> some View {
        if !items.isEmpty {
            Section("\(title) (\(items.count))") {
                ForEach(items) { item in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
                        row(item)
                    }
                }
            }
        }
    }
}
#endif
