#if os(macOS)
import AppKit
import SwiftUI

/// Imperative zoom and pan commands for `ZoomableScrollView`.
@MainActor
@Observable
final class ZoomController {
    static let range: ClosedRange<CGFloat> = 0.15...2.5

    private(set) var magnification: CGFloat = 1
    @ObservationIgnored fileprivate weak var scrollView: NSScrollView?

    fileprivate func magnificationChanged() {
        guard let value = scrollView?.magnification, abs(value - magnification) > 0.001 else { return }
        magnification = value
    }

    func zoom(by factor: CGFloat) {
        setMagnification((scrollView?.magnification ?? 1) * factor)
    }

    func setMagnification(_ value: CGFloat) {
        guard let scrollView else { return }
        let visible = scrollView.documentVisibleRect
        scrollView.setMagnification(
            min(max(value, Self.range.lowerBound), Self.range.upperBound),
            centeredAt: CGPoint(x: visible.midX, y: visible.midY)
        )
        magnificationChanged()
    }

    /// Shows the whole diagram, never enlarging beyond 100 %.
    func fit() {
        guard let scrollView, let size = scrollView.documentView?.frame.size,
              size.width > 0, size.height > 0, scrollView.contentSize.width > 0 else { return }
        let value = min(1, scrollView.contentSize.width / size.width, scrollView.contentSize.height / size.height)
        scrollView.magnification = max(value, Self.range.lowerBound)
        let clip = scrollView.contentView
        clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: .zero, size: clip.bounds.size)).origin)
        scrollView.reflectScrolledClipView(clip)
        magnificationChanged()
    }

    func pan(dx: CGFloat, dy: CGFloat) {
        guard let scrollView else { return }
        let clip = scrollView.contentView
        var bounds = clip.bounds
        bounds.origin.x -= dx / scrollView.magnification
        bounds.origin.y -= dy / scrollView.magnification
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    func reveal(_ rect: CGRect) {
        scrollView?.documentView?.scrollToVisible(rect.insetBy(dx: -40, dy: -40))
    }
}

/// Native scrolling, momentum and pinch-to-zoom around SwiftUI content.
struct ZoomableScrollView<Content: View>: NSViewRepresentable {
    let controller: ZoomController
    let contentSize: CGSize
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = CommandZoomScrollView()
        scrollView.contentView = CenteringClipView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = ZoomController.range.lowerBound
        scrollView.maxMagnification = ZoomController.range.upperBound
        scrollView.drawsBackground = false

        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []
        hosting.frame = CGRect(origin: .zero, size: contentSize)
        scrollView.documentView = hosting

        controller.scrollView = scrollView
        scrollView.onMagnificationChange = { [weak controller] in controller?.magnificationChanged() }
        scrollView.onFirstLayout = { [weak controller] in controller?.fit() }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let hosting = scrollView.documentView as? NSHostingView<Content> else { return }
        hosting.rootView = content
        controller.scrollView = scrollView
        if hosting.frame.size != contentSize {
            hosting.frame = CGRect(origin: .zero, size: contentSize)
            Task { controller.fit() }
        }
    }
}

private final class CommandZoomScrollView: NSScrollView {
    var onMagnificationChange: (() -> Void)?
    var onFirstLayout: (() -> Void)?
    private var didLayOut = false

    override func layout() {
        super.layout()
        guard !didLayOut, contentSize.width > 0, window != nil else { return }
        didLayOut = true
        Task { [weak self] in self?.onFirstLayout?() }
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.command), let documentView else {
            super.scrollWheel(with: event)
            return
        }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 200 : event.scrollingDeltaY / 20
        setMagnification(magnification * (1 + delta), centeredAt: documentView.convert(event.locationInWindow, from: nil))
        onMagnificationChange?()
    }

    override func magnify(with event: NSEvent) {
        super.magnify(with: event)
        onMagnificationChange?()
    }
}

/// Keeps a diagram that is smaller than the viewport centred.
private final class CenteringClipView: NSClipView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposedBounds)
        guard let size = documentView?.frame.size else { return bounds }
        if size.width < bounds.width { bounds.origin.x = (size.width - bounds.width) / 2 }
        if size.height < bounds.height { bounds.origin.y = (size.height - bounds.height) / 2 }
        return bounds
    }
}
#endif
