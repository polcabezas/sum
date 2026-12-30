#if os(macOS)
import AppKit
import SwiftUI

// The entry bar's suggestions and tooltips float in a borderless panel over the window, free to reach past its
// edges and above what the window draws: a child of the window, so it moves with it, and never key, so the
// field under it keeps typing focus. Made on first use, ordered out when hidden: nothing runs while it is away.

extension View {
    /// Floats `content` in a panel over the window while it isn't nil. `place` gets this view's frame on screen
    /// (or a zero-size rect at `point`, given in this view's coordinates), the content's size and the screen's
    /// visible frame, and returns the content's bottom-left corner on screen. `margin` is room for its shadow.
    func overlayPanel(
        _ content: AnyView?,
        interactive: Bool = true,
        point: CGPoint? = nil,
        margin: CGFloat = 24,
        place: @escaping @MainActor (_ anchor: CGRect, _ size: CGSize, _ screen: CGRect) -> CGPoint
    ) -> some View {
        background(OverlayPanelAnchor(content: content, interactive: interactive, point: point, margin: margin, place: place))
    }
}

/// A borderless panel that never takes key or main status. Clicks on its clear margin fall through.
final class OverlayPanel: NSPanel {
    init(interactive: Bool) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = true
        animationBehavior = .none
        ignoresMouseEvents = !interactive
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private struct OverlayPanelAnchor: NSViewRepresentable {
    let content: AnyView?
    let interactive: Bool
    let point: CGPoint?
    let margin: CGFloat
    let place: @MainActor (CGRect, CGSize, CGRect) -> CGPoint

    func makeNSView(context: Context) -> AnchorView {
        AnchorView(interactive: interactive)
    }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.point = point
        view.margin = margin
        view.place = place
        view.content = content.map { AnyView($0.environment(\.colorScheme, context.environment.colorScheme)) }
        view.refresh()
        // This runs before SwiftUI lays the change out: place it again once the view has moved.
        if view.content != nil { view.refreshAfterLayout() }
    }

    static func dismantleNSView(_ view: AnchorView, coordinator: ()) {
        view.content = nil
        view.refresh()
    }

    /// Takes no clicks: it only knows where the view is.
    final class AnchorView: NSView {
        var content: AnyView?
        var point: CGPoint?
        var margin: CGFloat = 24
        var place: (@MainActor (CGRect, CGSize, CGRect) -> CGPoint)?
        private let interactive: Bool
        private var panel: OverlayPanel?
        private var hosting: NSHostingView<AnyView>?
        private var refreshPending = false
        /// The window resizing while the panel is up: the toolbar may move the view without SwiftUI updating it.
        private var resizeObserver: NSObjectProtocol?

        init(interactive: Bool) {
            self.interactive = interactive
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            refresh()
        }

        /// Once more a moment later, by when the layout pass has run: coalesced, never repeating on its own.
        func refreshAfterLayout() {
            guard !refreshPending else { return }
            refreshPending = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(50))
                guard let self else { return }
                refreshPending = false
                refresh()
            }
        }

        func refresh() {
            guard let content, let place, let window, window.isVisible else {
                hide()
                return
            }
            let local = point.map { NSRect(origin: $0, size: .zero) } ?? bounds
            let anchor = window.convertToScreen(convert(local, to: nil))
            let screen = window.screen?.visibleFrame ?? .infinite
            show(content, over: window) { place(anchor, $0, screen) }
        }

        private func show(_ content: AnyView, over parent: NSWindow, place: (CGSize) -> CGPoint) {
            let root = AnyView(content.padding(margin))
            let panel = self.panel ?? OverlayPanel(interactive: interactive)
            let hosting: NSHostingView<AnyView>
            if let existing = self.hosting {
                hosting = existing
                hosting.rootView = root
            } else {
                // In a plain container, so its size never drives the panel's: the panel is sized here.
                hosting = NSHostingView(rootView: root)
                let container = NSView()
                hosting.autoresizingMask = [.width, .height]
                container.addSubview(hosting)
                panel.contentView = container
                self.panel = panel
                self.hosting = hosting
            }
            panel.appearance = parent.effectiveAppearance
            let size = hosting.fittingSize
            let inner = CGSize(width: max(0, size.width - margin * 2), height: max(0, size.height - margin * 2))
            let origin = place(inner)
            let frame = NSRect(x: origin.x - margin, y: origin.y - margin, width: size.width, height: size.height)
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            hosting.frame = NSRect(origin: .zero, size: frame.size)
            guard panel.parent !== parent else { return }
            panel.parent?.removeChildWindow(panel)
            panel.alphaValue = 0
            parent.addChildWindow(panel, ordered: .above)
            if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification,
                object: parent,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refresh()
                    self?.refreshAfterLayout()
                }
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }

        private func hide() {
            if let resizeObserver {
                NotificationCenter.default.removeObserver(resizeObserver)
                self.resizeObserver = nil
            }
            guard let panel, panel.parent != nil || panel.isVisible else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            // Lets go of the content and its state until it shows again.
            hosting?.rootView = AnyView(EmptyView())
        }
    }
}
#endif
