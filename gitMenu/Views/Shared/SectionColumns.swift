import SwiftUI

/// Sections of an overview. The Mac spreads them over as many columns as its window
/// has room for, instead of the narrow one of a grouped form; elsewhere this is a form.
/// A header spans the whole width above them.
struct SectionColumns<Header: View, Content: View>: View {
    private let header: Header
    private let content: Content

    init(@ViewBuilder content: () -> Content) where Header == EmptyView {
        header = EmptyView()
        self.content = content()
    }

    init(@ViewBuilder header: () -> Header, @ViewBuilder content: () -> Content) {
        self.header = header()
        self.content = content()
    }

    var body: some View {
        #if os(macOS)
        ScrollView {
            VStack(spacing: 20) {
                header
                ColumnsLayout(minimumWidth: 420, spacing: 20) {
                    Group(sections: content) { sections in
                        ForEach(sections) { section in
                            card(section)
                                .layoutValue(key: SpansColumns.self, value: section.containerValues.spansColumns)
                        }
                    }
                }
            }
            .padding(20)
        }
        .labeledContentStyle(SpreadLabeledContentStyle())
        #else
        Form {
            if Header.self != EmptyView.self {
                Section {
                    header
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            content
        }
        .formStyle(.grouped)
        #endif
    }

    #if os(macOS)
    private func card(_ section: SectionConfiguration) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !section.header.isEmpty {
                section.header
                    .font(.headline)
                    .padding(.horizontal, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            if !section.content.isEmpty {
                GroupBox {
                    VStack(alignment: .leading, spacing: 0) {
                        Group(subviews: section.content) { rows in
                            ForEach(rows) { row in
                                if row.id != rows.first?.id { Divider() }
                                row
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 7)
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }
            section.footer
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
    }
    #endif
}

extension ContainerValues {
    /// A section that takes the whole width instead of one column.
    @Entry var spansColumns = false
}

#if os(macOS)
private nonisolated struct SpansColumns: LayoutValueKey {
    static let defaultValue = false
}

/// Label at the leading edge, value at the trailing one, as in a form.
private struct SpreadLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline) {
            configuration.label
            Spacer(minLength: 12)
            configuration.content
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// Equal columns filling the width; each view goes below the shortest one so far.
private struct ColumnsLayout: Layout {
    let minimumWidth: CGFloat
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // A scroll view also asks with no or an unlimited width.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? minimumWidth
        return CGSize(width: width, height: arrange(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(width: bounds.width, subviews: subviews)
        for (subview, frame) in zip(subviews, arrangement.frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let count = max(1, Int((width + spacing) / (minimumWidth + spacing)))
        let column = (width - spacing * CGFloat(count - 1)) / CGFloat(count)
        var heights = [CGFloat](repeating: 0, count: count)
        let frames = subviews.map { subview in
            if subview[SpansColumns.self] {
                // Starts below everything so far, and everything after it starts below it.
                let top = heights.max() ?? 0
                let height = subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
                heights = heights.map { _ in top + height + spacing }
                return CGRect(x: 0, y: top, width: width, height: height)
            }
            let height = subview.sizeThatFits(ProposedViewSize(width: column, height: nil)).height
            let index = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            let frame = CGRect(x: CGFloat(index) * (column + spacing), y: heights[index], width: column, height: height)
            heights[index] += height + spacing
            return frame
        }
        return (frames, max(0, (heights.max() ?? 0) - spacing))
    }
}
#endif
