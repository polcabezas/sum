import SwiftUI
#if os(macOS)
import AppKit
#endif

// Screens only tick, pulse or recompute while someone can see them: sum. should cost nothing in the background.

/// A page's room above its first row: on iPhone and iPad the status bar or title bar already gives some.
enum PageTop {
    static func padding(_ mac: CGFloat) -> CGFloat {
        #if os(iOS)
        8
        #else
        mac
        #endif
    }
}

extension EnvironmentValues {
    /// Whether this part of the window can be seen. An object that never changes, observed by the few views
    /// that read it: flipping a plain value here re-checked every view of a page on each tab switch.
    @Entry var onScreen: OnScreenState = .always
    /// The page this view belongs to, on a page kept alive behind others (Mac). Never changes for a view.
    @Entry var page: SumSection? = nil
    /// Whether resting the pointer on something here shows a tip. Off on Analytics' main page, whose details are a
    /// click away. Touch still picks a bar. Never changes for a view.
    @Entry var showsHoverTips = true
}

/// False while the window is hidden, minimised or fully covered (or the iOS app is in the background), and on
/// a page kept behind the one shown.
/// Changed only on the main actor, by `trackingOnScreen`.
@Observable
final class OnScreenState: @unchecked Sendable {
    static let always = OnScreenState()
    fileprivate(set) var isVisible = true
}

extension View {
    /// Keeps `isOnScreen` up to date with whether this view's window can be seen, and passes it to every descendant.
    func trackingOnScreen(_ isOnScreen: Binding<Bool>) -> some View {
        modifier(OnScreenModifier(isOnScreen: isOnScreen))
    }

    /// Passes whether this view's window (and page) can be seen to every descendant, without redrawing this view.
    func trackingOnScreen() -> some View {
        modifier(OnScreenModifier(isOnScreen: .constant(true)))
    }

    /// Runs `work` while the page can be seen, again whenever `id` changes or the store records a change, and
    /// cancels it when the page is hidden. Only a small child watches the store and the page's visibility, so
    /// neither a new session nor leaving the page redraws the page. Apply it inside `trackingOnScreen()`.
    func refreshWhileOnScreen<ID: Equatable>(id: ID, _ work: @escaping @MainActor @Sendable () async -> Void) -> some View {
        background { StoreRefresher(id: id, work: work) }
    }
}

private struct StoreRefresher<ID: Equatable>: View {
    let id: ID
    let work: @MainActor @Sendable () async -> Void
    @Environment(\.onScreen) private var onScreen
    @State private var wasVisible: Bool?

    private struct Key: Equatable {
        let id: ID
        let changedAt: Date?
    }

    var body: some View {
        let visible = onScreen.isVisible
        Color.clear.task(id: Key(id: id, changedAt: visible ? SumStore.shared.lastMutationAt : nil)) {
            let becameVisible = wasVisible == false && visible
            wasVisible = visible
            guard visible else { return }
            if becameVisible {
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
            }
            await work()
        }
    }
}

/// Lets SwiftUI draw the optimistic state first, then runs the slow main-actor work.
@MainActor
func afterFrame(_ work: @escaping @MainActor () -> Void) {
    Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(40))
        work()
    }
}

private struct OnScreenModifier: ViewModifier {
    @Binding var isOnScreen: Bool
    @Environment(\.page) private var page
    @State private var windowVisible = true
    @State private var screen = OnScreenState()

    private var isPageShown: Bool {
        page.map { DashboardState.shared.selectedSection == $0 } ?? true
    }
    #if os(iOS)
    @Environment(\.scenePhase) private var scenePhase
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .background(OcclusionReader { visible in
                windowVisible = visible
                update()
            })
            .onChange(of: isPageShown, initial: true) { update() }
            .environment(\.onScreen, screen)
        #else
        content
            .onChange(of: scenePhase, initial: true) { _, phase in
                windowVisible = phase != .background
                update()
            }
            .onChange(of: isPageShown, initial: true) { update() }
            .environment(\.onScreen, screen)
        #endif
    }

    private func update() {
        let visible = windowVisible && isPageShown
        if isOnScreen != visible { isOnScreen = visible }
        if screen.isVisible != visible { screen.isVisible = visible }
    }
}

#if os(macOS)
/// Reports the hosting window's occlusion state: no polling, one notification when it changes.
private struct OcclusionReader: NSViewRepresentable {
    let onChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> ReaderView { ReaderView() }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onChange = onChange
    }

    final class ReaderView: NSView {
        var onChange: (@MainActor (Bool) -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }
            report()
        }

        private func report() {
            let visible = window?.occlusionState.contains(.visible) ?? false
            // Never change SwiftUI state in the middle of a view update.
            Task { @MainActor [weak self] in self?.onChange?(visible) }
        }
    }
}
#endif

/// The kept pages, one over another, each given the whole space. Unlike a ZStack it never asks its pages how big
/// they'd like to be: the window asks for its minimum size on every layout pass, and a ZStack passed that on to
/// every kept page, whose scroll views then measured (and built) all their content, hidden pages included.
/// Hidden pages keep their last laid-out size so live resizes (like toggling the sidebar) only reflow the visible page.
struct PageStack: Layout {
    var activeIndex: Int

    struct Cache {
        var lastSizes: [Int: CGSize] = [:]
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {}

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 480, height: 360))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for (index, page) in subviews.enumerated() {
            if index == activeIndex {
                cache.lastSizes[index] = bounds.size
                page.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
            } else {
                let frozen = cache.lastSizes[index] ?? bounds.size
                cache.lastSizes[index] = frozen
                page.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(frozen))
            }
        }
    }
}
