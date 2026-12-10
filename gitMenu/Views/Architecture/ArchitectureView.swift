import SwiftUI
import AppKit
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
    private let minimumZoom: CGFloat = 0.3
    private let maximumZoom: CGFloat = 1.5

    let repository: Repository

    @State private var diagram: ArchitectureDiagram?
    @State private var selectedID: String?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var exportErrorMessage: String?
    @State private var zoom: CGFloat = 1
    @State private var viewportSize: CGSize = .zero

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
        }
        .task(id: repository.id) {
            await generate()
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Architecture")
                    .font(.headline)

                Text(repository.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 16)

            if isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            Button {
                Task { await generate() }
            } label: {
                Label("Regenerate", systemImage: "arrow.clockwise")
            }
            .disabled(isLoading)

            Menu {
                Button {
                    exportPDF()
                } label: {
                    Label("PDF", systemImage: "doc.richtext")
                }

                Divider()

                ForEach(ArchitectureExportFormat.allCases) { format in
                    Button {
                        export(format)
                    } label: {
                        Text(format.title)
                    }
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .disabled(diagram == nil || isLoading)

            HStack(spacing: 4) {
                Button {
                    adjustZoom(by: -0.1)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .disabled(zoom <= minimumZoom)

                Text("\(Int((zoom * 100).rounded()))%")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 42)

                Button {
                    adjustZoom(by: 0.1)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .disabled(zoom >= maximumZoom)
            }
            .buttonStyle(.borderless)

            Button {
                fitDiagram()
            } label: {
                Label("Fit", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .disabled(diagram == nil)
        }
        .controlSize(.regular)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .alert(
            "Export Failed",
            isPresented: Binding(
                get: { exportErrorMessage != nil },
                set: { if !$0 { exportErrorMessage = nil } }
            )
        ) {
            Button("OK") { exportErrorMessage = nil }
        } message: {
            Text(exportErrorMessage ?? "The architecture could not be exported.")
        }
    }

    @ViewBuilder
    private var content: some View {
        if let errorMessage {
            ContentUnavailableView(
                "Analysis Failed",
                systemImage: "exclamationmark.triangle",
                description: Text(errorMessage)
            )
        } else if isLoading, diagram == nil {
            ProgressView("Analyzing repository…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let diagram {
            GeometryReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    scaledCanvas(for: diagram)
                        .padding(24)
                }
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.35))
                .onAppear {
                    viewportSize = proxy.size
                    fitDiagram(in: proxy.size)
                }
                .onChange(of: proxy.size) { _, newSize in
                    viewportSize = newSize
                }
            }
        } else {
            ContentUnavailableView(
                "No Architecture Yet",
                systemImage: "square.3.layers.3d.down.right",
                description: Text("Generate an offline architecture diagram for this repository.")
            )
        }
    }

    private func scaledCanvas(for diagram: ArchitectureDiagram) -> some View {
        let size = canvasSize(for: diagram.layout)
        return ArchitectureCanvas(
            diagram: diagram,
            selectedID: $selectedID
        )
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .scaleEffect(zoom, anchor: .topLeading)
        .frame(width: size.width * zoom, height: size.height * zoom, alignment: .topLeading)
    }

    private func canvasSize(for layout: ArchitectureLayout) -> CGSize {
        CGSize(
            width: max(1, layout.bounds.maxX),
            height: max(1, layout.bounds.maxY)
        )
    }

    private func fitDiagram(in viewport: CGSize? = nil) {
        let viewport = viewport ?? viewportSize
        guard let diagram, viewport.width > 0, viewport.height > 0 else {
            return
        }

        let size = canvasSize(for: diagram.layout)
        let availableWidth = max(1, viewport.width - 48)
        let availableHeight = max(1, viewport.height - 48)
        let fittedZoom = min(1, min(availableWidth / size.width, availableHeight / size.height))

        withAnimation(.easeInOut(duration: 0.2)) {
            zoom = min(max(fittedZoom, minimumZoom), maximumZoom)
        }
    }

    private func adjustZoom(by increment: CGFloat) {
        withAnimation(.easeInOut(duration: 0.15)) {
            zoom = min(max(zoom + increment, minimumZoom), maximumZoom)
        }
    }

    private func generate() async {
        isLoading = true
        errorMessage = nil
        selectedID = nil
        let url = repository.url

        do {
            let result = try await Task.detached(priority: .userInitiated) {
                let snapshot = try await RepositorySnapshotService().snapshot(at: url)
                let analysis = try await SwiftRepositoryAnalyzer().analyze(snapshot)
                let graph = try await DeterministicRepositoryArchitectureService().build(from: snapshot, analysis: analysis)
                let containers = Set(graph.components.compactMap(\.parentID))
                let nodes = graph.components.filter { !containers.contains($0.id) }.map {
                    ArchitectureNode(id: $0.id, size: CGSize(width: 220, height: 84))
                }
                let edges = graph.relationships.map {
                    ArchitectureEdge(id: $0.id, source: $0.sourceID, destination: $0.targetID)
                }
                let layout = ArchitectureLayoutEngine(
                    horizontalSpacing: 72,
                    verticalSpacing: 88,
                    canvasPadding: 40,
                    maximumNodesPerRow: 4
                ).layout(ArchitectureGraph(nodes: nodes, edges: edges))
                return ArchitectureDiagram(
                    layout: layout,
                    architecture: graph,
                    componentsByID: Dictionary(
                        graph.components.map { ($0.id, $0) },
                        uniquingKeysWith: { first, _ in first }
                    )
                )
            }.value

            try Task.checkCancellation()
            diagram = result
            isLoading = false
            await Task.yield()
            fitDiagram()
        } catch is CancellationError {
            isLoading = false
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    private func export(_ format: ArchitectureExportFormat) {
        guard let diagram else { return }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(repository.name)-architecture.\(format.fileExtension)"
        panel.allowedContentTypes = [format == .json ? .json : .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try ArchitectureExporter.data(for: diagram.architecture, format: format).write(to: url, options: .atomic)
        } catch {
            exportErrorMessage = error.localizedDescription
        }
    }

    private func exportPDF() {
        guard let diagram else { return }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(repository.name)-architecture.pdf"
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let size = canvasSize(for: diagram.layout)
            let pdfView = ArchitecturePDFView(
                frame: CGRect(origin: .zero, size: size),
                layout: diagram.layout,
                componentsByID: diagram.componentsByID
            )
            let data = pdfView.dataWithPDF(inside: pdfView.bounds)
            guard !data.isEmpty else {
                throw ArchitectureExportError.pdfRenderingFailed
            }
            try data.write(to: url, options: .atomic)
        } catch {
            exportErrorMessage = error.localizedDescription
        }
    }
}

private struct ArchitectureDiagram {
    let layout: ArchitectureLayout
    let architecture: RepositoryArchitecture
    let componentsByID: [String: ArchitectureComponent]
}

private enum ArchitectureExportError: LocalizedError {
    case pdfRenderingFailed

    var errorDescription: String? {
        "The PDF renderer did not return any data."
    }
}

private struct ArchitectureCanvas: View {
    let diagram: ArchitectureDiagram
    @Binding var selectedID: String?

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(diagram.layout.groups) { group in
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.secondary.opacity(0.04))
                    .stroke(Color.secondary.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                    .frame(width: group.frame.width, height: group.frame.height)
                    .position(x: group.frame.midX, y: group.frame.midY)
            }

            Canvas { context, _ in
                for edge in diagram.layout.edges {
                    var path = Path()
                    if let first = edge.points.first {
                        path.move(to: first)
                        for point in edge.points.dropFirst() {
                            path.addLine(to: point)
                        }
                    }
                    context.stroke(
                        path,
                        with: .color(.secondary.opacity(0.5)),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )
                }
            }

            ForEach(diagram.layout.nodes) { node in
                ArchitectureNodeCard(
                    component: diagram.componentsByID[node.id],
                    fallbackID: node.id,
                    isSelected: node.id == selectedID
                )
                .frame(width: node.frame.width, height: node.frame.height)
                .position(x: node.frame.midX, y: node.frame.midY)
                .onTapGesture {
                    selectedID = node.id
                }
            }
        }
    }
}

private struct ArchitectureNodeCard: View {
    let component: ArchitectureComponent?
    let fallbackID: String
    let isSelected: Bool

    private var title: String {
        component?.name ?? fallbackID.replacingOccurrences(of: "component:", with: "")
    }

    private var detail: String {
        if let sourcePath = component?.sourcePaths.first, !sourcePath.isEmpty {
            return sourcePath
        }
        return component?.kind.rawValue.capitalized ?? "Component"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isSelected ? Color.accentColor.opacity(0.13) : Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.22), lineWidth: isSelected ? 2 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .help("\(title)\n\(detail)")
    }

    private var symbolName: String {
        switch component?.kind {
        case .app:
            return "app"
        case .ui:
            return "rectangle.on.rectangle"
        case .state:
            return "slider.horizontal.3"
        case .service:
            return "gearshape.2"
        case .domain:
            return "square.stack.3d.up"
        case .infrastructure:
            return "externaldrive"
        case .module:
            return "shippingbox"
        case .file:
            return "doc"
        case .group:
            return "folder"
        case .test:
            return "checkmark.seal"
        case .unknown, nil:
            return "square.dashed"
        }
    }
}

private final class ArchitecturePDFView: NSView {
    private let layout: ArchitectureLayout
    private let componentsByID: [String: ArchitectureComponent]

    init(frame: NSRect, layout: ArchitectureLayout, componentsByID: [String: ArchitectureComponent]) {
        self.layout = layout
        self.componentsByID = componentsByID
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        dirtyRect.fill()

        for group in layout.groups {
            let rect = flipped(group.frame)
            NSColor(calibratedWhite: 0.96, alpha: 1).setFill()
            NSColor(calibratedWhite: 0.72, alpha: 1).setStroke()
            let path = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
            path.lineWidth = 1
            path.fill()
            path.stroke()
        }

        NSColor(calibratedWhite: 0.55, alpha: 1).setStroke()
        for edge in layout.edges {
            let path = NSBezierPath()
            for (index, point) in edge.points.enumerated() {
                let converted = CGPoint(x: point.x, y: bounds.height - point.y)
                if index == 0 { path.move(to: converted) } else { path.line(to: converted) }
            }
            path.lineWidth = 1.25
            path.stroke()
        }

        for node in layout.nodes {
            let rect = flipped(node.frame)
            NSColor(calibratedWhite: 0.985, alpha: 1).setFill()
            NSColor(calibratedWhite: 0.72, alpha: 1).setStroke()
            let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
            path.lineWidth = 1
            path.fill()
            path.stroke()

            let component = componentsByID[node.id]
            let title = component?.name ?? node.id.replacingOccurrences(of: "component:", with: "")
            let detail = component?.sourcePaths.first ?? component?.kind.rawValue.capitalized ?? "Component"
            drawText(title, in: CGRect(x: rect.minX + 12, y: rect.maxY - 30, width: rect.width - 24, height: 18), font: .systemFont(ofSize: 12, weight: .semibold), color: .labelColor)
            drawText(detail, in: CGRect(x: rect.minX + 12, y: rect.minY + 10, width: rect.width - 24, height: 16), font: .systemFont(ofSize: 9), color: .secondaryLabelColor)
        }
    }

    private func flipped(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    private func drawText(_ value: String, in rect: CGRect, font: NSFont, color: NSColor) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (value as NSString).draw(
            in: rect,
            withAttributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
    }
}
