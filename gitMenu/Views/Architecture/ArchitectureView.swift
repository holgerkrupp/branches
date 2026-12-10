import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ArchitectureWindowView: View {
    let store: GitMenuStore

    var body: some View {
        Group {
            if let repository = store.selectedRepository {
                ArchitectureView(repository: repository)
                    .id(repository.id)
            } else {
                ContentUnavailableView(
                    "No Repository Selected",
                    systemImage: "square.3.layers.3d.down.right",
                    description: Text("Choose a repository from the gitMenu menu, then open Architecture again.")
                )
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct ArchitectureView: View {
    let repository: Repository

    @State private var model = ArchitectureModel()
    @State private var zoomController = ZoomController()
    @State private var showsInspector = true
    @State private var exportErrorMessage: String?
    @FocusState private var isDiagramFocused: Bool
    @AppStorage(ArchitectureModel.refinementDefaultsKey) private var usesRefinement = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            banner
            HStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsInspector, let diagram = model.diagram {
                    Divider()
                    ArchitectureInspectorView(
                        architecture: diagram.architecture,
                        selectedID: $model.selectedID,
                        source: sourceLocation(for: diagram)
                    )
                    .frame(width: 270)
                }
            }
        }
        .task(id: repository.id) {
            model.load(repository.url)
            if !repository.source.isRemote { model.startMonitoring(repository.url) }
        }
        // Fetches and in-app Git actions change the history even without file events.
        .onChange(of: repository.commits.first?.id) { model.checkStaleness() }
        .onChange(of: usesRefinement) { model.load(repository.url) }
        .onDisappear { model.stop() }
        .alert(
            "Export Failed",
            isPresented: Binding(get: { exportErrorMessage != nil }, set: { if !$0 { exportErrorMessage = nil } })
        ) {
            Button("OK") { exportErrorMessage = nil }
        } message: {
            Text(exportErrorMessage ?? "The architecture could not be exported.")
        }
    }

    private func sourceLocation(for diagram: ArchitectureDiagram) -> ArchitectureSourceLocation {
        ArchitectureSourceLocation(
            workingDirectory: repository.source.isRemote ? nil : repository.url,
            webURL: repository.originWebURL,
            revision: diagram.architecture.revision
        )
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(repository.name).font(.headline).lineLimit(1)
                Text(model.diagram.map { "Revision \($0.architecture.revision.prefix(7))" } ?? "Architecture")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 12)

            if let stage = model.stage {
                ProgressView().controlSize(.small)
                Text(stage.rawValue).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Button("Cancel") { model.cancel() }
            } else {
                Button {
                    model.load(repository.url, ignoringCache: true)
                } label: {
                    Label(model.diagram == nil ? "Generate" : "Regenerate", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")
            }

            Menu {
                Button("PDF", systemImage: "doc.richtext") { exportPDF() }
                Divider()
                ForEach(ArchitectureExportFormat.allCases) { format in
                    Button(format.title) { export(format) }
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .fixedSize()
            .disabled(model.diagram == nil)

            Menu {
                let reason = AppleIntelligenceRefinementProvider.currentUnavailabilityReason
                Toggle("Refine with Apple Intelligence", isOn: $usesRefinement)
                    .disabled(reason != nil)
                if let reason { Text(reason) }
            } label: {
                Label("Options", systemImage: "sparkles")
            }
            .labelStyle(.iconOnly)
            .fixedSize()
            .help("Apple Intelligence options")

            ControlGroup {
                Button("Zoom Out", systemImage: "minus.magnifyingglass") { zoomController.zoom(by: 0.8) }
                    .keyboardShortcut("-")
                Button("\(Int((zoomController.magnification * 100).rounded()))%") { zoomController.setMagnification(1) }
                    .keyboardShortcut("0")
                    .help("Actual Size")
                Button("Zoom In", systemImage: "plus.magnifyingglass") { zoomController.zoom(by: 1.25) }
                    .keyboardShortcut("+")
                Button("Fit to View", systemImage: "arrow.up.left.and.arrow.down.right") { zoomController.fit() }
                    .keyboardShortcut("9")
            }
            .fixedSize()
            .disabled(model.diagram == nil)

            Button("Inspector", systemImage: "sidebar.trailing") { showsInspector.toggle() }
                .labelStyle(.iconOnly)
                .help(showsInspector ? "Hide Inspector" : "Show Inspector")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var banner: some View {
        if model.isStale, !model.isLoading {
            HStack {
                Label("The repository has changed since this diagram was generated.", systemImage: "clock.arrow.circlepath")
                Spacer()
                Button("Regenerate") { model.load(repository.url) }
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.12))
            Divider()
        } else if let note = model.note {
            Label("\(note) Showing the rule-based result.", systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 6)
            Divider()
        }
    }

    @ViewBuilder
    private var content: some View {
        if let errorMessage = model.errorMessage {
            ContentUnavailableView {
                Label("Analysis Failed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(errorMessage)
            } actions: {
                Button("Try Again") { model.load(repository.url) }
            }
        } else if let diagram = model.diagram {
            diagramView(diagram)
        } else if let stage = model.stage {
            ProgressView(stage.rawValue)
        } else {
            ContentUnavailableView {
                Label("No Architecture Yet", systemImage: "square.3.layers.3d.down.right")
            } description: {
                Text("Generate an offline architecture diagram for this repository.")
            } actions: {
                Button("Generate") { model.load(repository.url) }
            }
        }
    }

    private func diagramView(_ diagram: ArchitectureDiagram) -> some View {
        let size = CGSize(width: max(1, diagram.layout.bounds.maxX), height: max(1, diagram.layout.bounds.maxY))
        let components = model.components
        let selection = $model.selectedID

        return ZoomableScrollView(controller: zoomController, contentSize: size) {
            ArchitectureCanvas(
                diagram: diagram,
                components: components,
                selectedID: selection,
                onPan: { zoomController.pan(dx: $0.width, dy: $0.height) }
            )
        }
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.35))
        .focusable()
        .focusEffectDisabled()
        .focused($isDiagramFocused)
        .onKeyPress(.leftArrow) { move(-1, 0) }
        .onKeyPress(.rightArrow) { move(1, 0) }
        .onKeyPress(.upArrow) { move(0, -1) }
        .onKeyPress(.downArrow) { move(0, 1) }
        .onKeyPress(.escape) {
            model.selectedID = nil
            return .handled
        }
        .onChange(of: model.selectedID) { isDiagramFocused = true }
    }

    private func move(_ dx: CGFloat, _ dy: CGFloat) -> KeyPress.Result {
        model.moveSelection(dx: dx, dy: dy)
        if let node = model.diagram?.layout.nodes.first(where: { $0.id == model.selectedID }) {
            zoomController.reveal(node.frame)
        }
        return .handled
    }

    private func export(_ format: ArchitectureExportFormat) {
        guard let diagram = model.diagram,
              let url = chooseExportURL(extension: format.fileExtension, type: format == .json ? .json : .plainText) else { return }
        do {
            try ArchitectureExporter.data(for: diagram.architecture, format: format).write(to: url, options: .atomic)
        } catch {
            exportErrorMessage = error.localizedDescription
        }
    }

    private func exportPDF() {
        guard let diagram = model.diagram, let url = chooseExportURL(extension: "pdf", type: .pdf) else { return }
        do {
            try ArchitecturePDFView(diagram: diagram).pdfData().write(to: url, options: .atomic)
        } catch {
            exportErrorMessage = error.localizedDescription
        }
    }

    private func chooseExportURL(extension fileExtension: String, type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(repository.name)-architecture.\(fileExtension)"
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }
}
