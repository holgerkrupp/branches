#if os(macOS)
import AppKit

/// Vector PDF rendering, independent of the on-screen appearance.
final class ArchitecturePDFView: NSView {
    private let diagram: ArchitectureDiagram

    init(diagram: ArchitectureDiagram) {
        self.diagram = diagram
        super.init(frame: CGRect(
            x: 0, y: 0,
            width: max(1, diagram.layout.bounds.maxX),
            height: max(1, diagram.layout.bounds.maxY)
        ))
        appearance = NSAppearance(named: .aqua)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    func pdfData() -> Data {
        dataWithPDF(inside: bounds)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        dirtyRect.fill()
        let components = Dictionary(diagram.architecture.components.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        for group in diagram.layout.groups {
            box(group.frame, fill: NSColor(white: 0.96, alpha: 1), radius: 12)
            draw(components[group.id]?.name ?? group.id, in: CGRect(x: group.frame.minX + 14, y: group.frame.minY + 10, width: group.frame.width - 28, height: 16), size: 12, weight: .semibold)
        }

        NSColor(white: 0.55, alpha: 1).setStroke()
        for edge in diagram.layout.edges {
            let path = NSBezierPath()
            for (index, point) in edge.points.enumerated() {
                if index == 0 { path.move(to: point) } else { path.line(to: point) }
            }
            path.lineWidth = 1.25
            path.stroke()
        }

        for node in diagram.layout.nodes {
            box(node.frame, fill: .white, radius: 10)
            let component = components[node.id]
            let width = node.frame.width - 24
            draw(component?.name ?? node.id, in: CGRect(x: node.frame.minX + 12, y: node.frame.minY + 18, width: width, height: 18), size: 12, weight: .semibold)
            draw(component.map { "\($0.kind.title) · \($0.sourcePaths.count) files" } ?? "", in: CGRect(x: node.frame.minX + 12, y: node.frame.minY + 40, width: width, height: 16), size: 9, color: .darkGray)
        }
    }

    private func box(_ rect: CGRect, fill: NSColor, radius: CGFloat) {
        fill.setFill()
        NSColor(white: 0.72, alpha: 1).setStroke()
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        path.fill()
        path.stroke()
    }

    private func draw(_ text: String, in rect: CGRect, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .black) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: rect, withAttributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])
    }
}
#endif
