#if os(macOS)
import AppKit
import SwiftUI

/// Where a diagram's source paths can be opened.
struct ArchitectureSourceLocation {
    /// Checkout on disk; `nil` for remote caches and historical revisions.
    var workingDirectory: URL?
    var webURL: URL?
    var revision: String
}

struct ArchitectureInspectorView: View {
    let architecture: RepositoryArchitecture
    @Binding var selectedID: String?
    let source: ArchitectureSourceLocation

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let component = architecture.components.first(where: { $0.id == selectedID }) {
                    details(component)
                } else {
                    Text("Overview").font(.headline)
                    Text(architecture.summary).font(.callout).textSelection(.enabled)
                    Text("Select a component to see its sources and dependencies.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func details(_ component: ArchitectureComponent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(component.name, systemImage: component.kind.symbolName)
                .font(.headline)
            Text("\(component.kind.title) · \(component.layer.capitalized)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if !component.summary.isEmpty {
            Text(component.summary).font(.callout).textSelection(.enabled)
        }

        connections("Depends On", architecture.relationships.filter { $0.sourceID == component.id }, other: \.targetID)
        connections("Used By", architecture.relationships.filter { $0.targetID == component.id }, other: \.sourceID)

        section("Sources (\(component.sourcePaths.count))") {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(component.sourcePaths, id: \.self) { path in
                    sourceRow(path)
                }
            }
        }
    }

    @ViewBuilder
    private func connections(
        _ title: String,
        _ relationships: [ArchitectureRelationship],
        other: KeyPath<ArchitectureRelationship, String>
    ) -> some View {
        if !relationships.isEmpty {
            section(title) {
                ForEach(relationships) { relationship in
                    let id = relationship[keyPath: other]
                    Button {
                        selectedID = id
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(architecture.components.first { $0.id == id }?.name ?? id)
                                .font(.callout.weight(.medium))
                            if let explanation = relationship.explanation {
                                Text(explanation).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func sourceRow(_ path: String) -> some View {
        let file = source.workingDirectory?.appendingPathComponent(path)
        let web = source.webURL.map { RepositoryWebLinks.file(path, revision: source.revision, base: $0) }

        return HStack(spacing: 6) {
            Text(path)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.head)
                .help(path)
            Spacer(minLength: 4)
            Menu {
                if let file {
                    Button("Reveal in Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    }
                    if let xcode = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") {
                        Button("Open in Xcode", systemImage: "hammer") {
                            NSWorkspace.shared.open([file], withApplicationAt: xcode, configuration: .init())
                        }
                    }
                }
                if let web {
                    Button("Open on Web", systemImage: "safari") { NSWorkspace.shared.open(web) }
                }
                Button("Copy Path", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path, forType: .string)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Actions for \(path)")
        }
    }
}
#endif
