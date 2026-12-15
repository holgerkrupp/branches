#if os(macOS)
import SwiftUI

/// Draws a laid-out architecture: `Canvas` for relationships, views for components.
struct ArchitectureCanvas: View {
    let diagram: ArchitectureDiagram
    let components: [String: ArchitectureComponent]
    @Binding var selectedID: String?
    /// Components to outline, for example the differences of a comparison.
    var markers: [String: Color] = [:]
    var onPan: (CGSize) -> Void = { _ in }

    @State private var lastDrag: CGSize = .zero

    private var related: Set<String> {
        guard let selectedID else { return [] }
        return Set(diagram.architecture.relationships.flatMap { relationship in
            relationship.sourceID == selectedID ? [relationship.targetID]
                : relationship.targetID == selectedID ? [relationship.sourceID] : []
        })
    }

    var body: some View {
        let related = related
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { selectedID = nil }
                .gesture(
                    // Global coordinates stay put while the document scrolls underneath.
                    DragGesture(coordinateSpace: .global)
                        .onChanged { value in
                            onPan(CGSize(
                                width: value.translation.width - lastDrag.width,
                                height: value.translation.height - lastDrag.height
                            ))
                            lastDrag = value.translation
                        }
                        .onEnded { _ in lastDrag = .zero }
                )

            ForEach(diagram.layout.groups) { group in
                groupView(group)
            }

            Canvas { context, _ in
                // Highlighted relationships are drawn last so they stay on top.
                let edges = diagram.layout.edges.sorted { !isHighlighted($0) && isHighlighted($1) }
                for edge in edges {
                    let highlighted = isHighlighted(edge)
                    let color: Color = highlighted ? .accentColor : .secondary.opacity(selectedID == nil ? 0.45 : 0.15)
                    context.stroke(
                        roundedPath(edge.points),
                        with: .color(color),
                        style: StrokeStyle(lineWidth: highlighted ? 2.25 : 1.25, lineCap: .round, lineJoin: .round)
                    )
                    context.fill(arrowhead(edge.points), with: .color(color))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            ForEach(diagram.layout.nodes) { node in
                if let component = components[node.id] {
                    ArchitectureNodeView(
                        component: component,
                        emphasis: emphasis(node.id, related: related),
                        marker: markers[node.id]
                    )
                    .frame(width: node.frame.width, height: node.frame.height)
                    .onTapGesture { selectedID = node.id }
                    .accessibilityAction { selectedID = node.id }
                    .position(x: node.frame.midX, y: node.frame.midY)
                }
            }
        }
    }

    private func groupView(_ group: ArchitectureGroupLayout) -> some View {
        let component = components[group.id]
        let isSelected = selectedID == group.id
        return RoundedRectangle(cornerRadius: 14)
            .fill(Color.secondary.opacity(0.06))
            .strokeBorder(
                isSelected ? Color.accentColor : markers[group.id] ?? .secondary.opacity(0.25),
                style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: isSelected ? [] : [5, 4])
            )
            .overlay(alignment: .topLeading) {
                Label(component?.name ?? group.id, systemImage: component?.kind.symbolName ?? "folder")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
            }
            .frame(width: group.frame.width, height: group.frame.height)
            .onTapGesture { selectedID = group.id }
            .accessibilityLabel("Group \(component?.name ?? group.id)")
            .position(x: group.frame.midX, y: group.frame.midY)
    }

    private func isHighlighted(_ edge: ArchitectureEdgeLayout) -> Bool {
        edge.source == selectedID || edge.destination == selectedID
    }

    private func emphasis(_ id: String, related: Set<String>) -> ArchitectureNodeView.Emphasis {
        guard let selectedID else { return .normal }
        if id == selectedID { return .selected }
        if related.contains(id) { return .related }
        // Members of a selected group stay readable.
        return components[id]?.parentID == selectedID ? .normal : .dimmed
    }

    private func roundedPath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: first)
        for index in points.indices.dropFirst().dropLast() {
            path.addArc(tangent1End: points[index], tangent2End: points[index + 1], radius: 8)
        }
        path.addLine(to: last)
        return path
    }

    private func arrowhead(_ points: [CGPoint]) -> Path {
        guard points.count > 1, let tip = points.last,
              let previous = points.dropLast().last(where: { $0 != tip }) else { return Path() }
        let angle = atan2(tip.y - previous.y, tip.x - previous.x)
        var path = Path()
        path.move(to: tip)
        for side in [-0.45, 0.45] {
            path.addLine(to: CGPoint(x: tip.x - 9 * cos(angle + side), y: tip.y - 9 * sin(angle + side)))
        }
        path.closeSubpath()
        return path
    }
}
#endif
