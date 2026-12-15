#if os(macOS)
import SwiftUI

struct ArchitectureNodeView: View {
    enum Emphasis { case selected, related, normal, dimmed }

    let component: ArchitectureComponent
    let emphasis: Emphasis
    var marker: Color?

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: component.kind.symbolName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(component.kind.tint)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(component.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(2)
                Text("\(component.kind.title) · \(component.sourcePaths.count) file\(component.sourcePaths.count == 1 ? "" : "s")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(isHovered ? 0.2 : 0.08), radius: isHovered ? 6 : 3, y: 2)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(border, lineWidth: emphasis == .selected || marker != nil ? 2 : 1)
        }
        .opacity(emphasis == .dimmed ? 0.4 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onHover { isHovered = $0 }
        .help(component.summary.isEmpty ? component.name : "\(component.name)\n\(component.summary)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(component.name), \(component.kind.title), \(component.sourcePaths.count) files")
        .accessibilityAddTraits(emphasis == .selected ? [.isButton, .isSelected] : .isButton)
    }

    private var border: Color {
        if emphasis == .selected { return .accentColor }
        if let marker { return marker }
        if emphasis == .related { return .accentColor.opacity(0.6) }
        return .secondary.opacity(isHovered ? 0.55 : 0.22)
    }
}
#endif
