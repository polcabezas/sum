import SwiftUI
import SumCore

// How the app moves from one place to another. One rule: nothing is replaced under the pointer without showing where
// the new thing came from and where the old one went (see docs/MOTION.md).
//
// - Opening something (a card's history) grows it out of what was clicked; going back shrinks it into the same place.
// - Another page slides in from the side of the sidebar (or tab bar) it is on.
// - Another day, week or window slides in from where it lies in time; a closer look zooms in, a wider one out.
// - A jump to a setting scrolls to it and lights it up, with a way back.
//
// Only offsets, scales, clips and opacity move, so nothing is laid out again on the way. With Reduce Motion all of
// them become short fades.

extension SumMotion {
    /// A card growing into its page, and back.
    static let zoom = Animation.spring(response: 0.42, dampingFraction: 0.9)
    /// One page giving way to another.
    static let page = Animation.smooth(duration: 0.3)
}

/// Moves and scales only the drawing: what's inside is laid out as if it stood still. A plain `scaleEffect` or `offset`
/// reaches the layout too, and a chart, which rounds to whole pixels, then never settles on a size at a scale like
/// 1.00003: laid out again without end, the app froze on the last frames of a zoom.
private struct DrawnMove: GeometryEffect {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var scale: CGFloat = 1
    var anchor: UnitPoint = .topLeading

    nonisolated var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(x, AnimatablePair(y, scale)) }
        set { (x, y, scale) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    nonisolated func effectValue(size: CGSize) -> ProjectionTransform {
        let dx = x + anchor.x * size.width * (1 - scale)
        let dy = y + anchor.y * size.height * (1 - scale)
        return ProjectionTransform(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: dx, ty: dy))
    }
}

private extension View {
    nonisolated func drawn(x: CGFloat = 0, y: CGFloat = 0, scale: CGFloat = 1, anchor: UnitPoint = .topLeading) -> some View {
        modifier(DrawnMove(x: x, y: y, scale: scale, anchor: anchor).ignoredByLayout())
    }
}

// MARK: - Zoom

#if os(macOS)
private typealias PlatformView = NSView
#else
private typealias PlatformView = UIView
#endif

/// Where something on screen is, asked only when needed: following it with a geometry reader would cost every scroll.
@MainActor
final class ScreenPlace {
    fileprivate weak var view: PlatformView?

    /// Its frame in `container`'s coordinates, from the top left; nil once it's gone from the window.
    func frame(in container: ScreenPlace) -> CGRect? {
        guard let view, let other = container.view, view.window != nil, view.window === other.window else { return nil }
        return view.convert(view.bounds, to: other)
    }
}

/// What a page grew out of: its place, its shape, and a copy of it to fade from.
@MainActor
final class ZoomOrigin {
    let place = ScreenPlace()
    var radius: CGFloat = SumTheme.cornerRadius
    var face: AnyView?
}

private struct PlaceReader {
    let place: ScreenPlace

    #if os(macOS)
    final class Reader: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    #else
    final class Reader: UIView {}
    #endif

    @MainActor
    private func make() -> Reader {
        let view = Reader()
        #if os(iOS)
        view.isUserInteractionEnabled = false
        #endif
        place.view = view
        return view
    }
}

#if os(macOS)
extension PlaceReader: NSViewRepresentable {
    func makeNSView(context: Context) -> Reader { make() }
    func updateNSView(_ view: Reader, context: Context) { place.view = view }
}
#else
extension PlaceReader: UIViewRepresentable {
    func makeUIView(context: Context) -> Reader { make() }
    func updateUIView(_ view: Reader, context: Context) { place.view = view }
}
#endif

extension EnvironmentValues {
    /// Drawn only as the face of a page growing out of a card: nothing on it should animate in again.
    @Entry var isZoomFace = false
}

/// A button whose page grows out of it (Mac and iPad; on iPhone the page is a sheet).
struct ZoomButton<Label: View>: View {
    var radius: CGFloat = SumTheme.cornerRadius
    let action: (ZoomOrigin) -> Void
    @ViewBuilder let label: () -> Label
    @State private var origin = ZoomOrigin()

    var body: some View {
        Button {
            origin.radius = radius
            origin.face = AnyView(label().environment(\.isZoomFace, true))
            action(origin)
        } label: {
            label()
                .background(PlaceReader(place: origin.place))
        }
        .buttonStyle(.sumPress)
    }
}

/// Shows `item`'s page over the screen it was opened from (Mac and iPad): the page grows out of the card until it
/// fills the screen, and on the way back shrinks into it, wherever it has got to since.
struct ZoomStage<Item: Equatable, Page: View>: View {
    let item: Item?
    let origin: ZoomOrigin?
    @ViewBuilder let page: (Item) -> Page

    /// Kept through the way back, when `item` is already nil.
    @State private var shown: Item?
    @State private var progress: Double = 0
    @State private var start: CGRect?
    @State private var face: AnyView?
    @State private var radius: CGFloat = SumTheme.cornerRadius
    @State private var place = ScreenPlace()
    @State private var trip = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            // What's underneath recedes.
            SumTheme.canvasBackground
                .opacity(shown == nil ? 0 : progress * 0.7)
                .allowsHitTesting(shown != nil)
            if let shown {
                #if os(iOS)
                // The page covers the whole screen, under the status bar and the timer too, and gets their room as fixed
                // margins: what was underneath showed beside the timer.
                GeometryReader { safe in
                    let insets = safe.safeAreaInsets
                    GeometryReader { geo in
                        stage(shown, size: geo.size, insets: insets)
                    }
                    .ignoresSafeArea()
                }
                #else
                GeometryReader { geo in
                    stage(shown, size: geo.size, insets: EdgeInsets())
                }
                #endif
            }
        }
        .background(PlaceReader(place: place))
        .onChange(of: item, initial: true) { old, new in
            if let new {
                if shown == nil { open(new) } else if old == nil { reopen(new) } else { shown = new }
            } else if shown != nil {
                close()
            }
        }
    }

    private func stage(_ shown: Item, size: CGSize, insets: EdgeInsets) -> some View {
        let from = start?.offsetBy(dx: insets.leading, dy: insets.top)
            ?? CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.04, dy: size.height * 0.04)
        return ZStack(alignment: .topLeading) {
            page(item ?? shown)
                #if os(iOS)
                .safeAreaPadding(insets)
                #endif
                .frame(width: size.width, height: size.height)
                .background(SumTheme.canvasBackground)
                .modifier(ZoomEffect(progress: progress, from: from, size: size, radius: radius, fades: start == nil))
                .allowsHitTesting(item != nil)
            if let face, start != nil {
                face
                    .frame(width: from.width, height: from.height)
                    .modifier(ZoomFaceEffect(progress: progress, from: from, size: size))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func findStart() {
        let frame = reduceMotion ? nil : origin?.place.frame(in: place)
        start = frame.flatMap { $0.width > 1 && $0.height > 1 ? $0 : nil }
        radius = origin?.radius ?? SumTheme.cornerRadius
        face = origin?.face
    }

    private func open(_ new: Item) {
        trip += 1
        findStart()
        progress = 0
        shown = new
        // Building the page takes a moment: the first frame draws it over the card, then it grows.
        let trip = trip
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(16))
            guard trip == self.trip else { return }
            withAnimation(reduceMotion ? SumMotion.page : SumMotion.zoom) { progress = 1 }
        }
    }

    /// Asked for again on its way back.
    private func reopen(_ new: Item) {
        trip += 1
        shown = new
        withAnimation(SumMotion.zoom) { progress = 1 }
    }

    private func close() {
        trip += 1
        findStart()
        let trip = trip
        withAnimation(reduceMotion ? SumMotion.page : SumMotion.zoom) {
            progress = 0
        } completion: {
            guard trip == self.trip else { return }
            shown = nil
            face = nil
        }
    }
}

/// The page between the card's frame and the whole screen: laid out once at full size, then only scaled, moved and cut.
private struct ZoomEffect: ViewModifier, Animatable {
    var progress: Double
    let from: CGRect
    let size: CGSize
    let radius: CGFloat
    /// No card to grow from: it fades too.
    let fades: Bool

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = min(max(progress, 0), 1.05)
        let rect = ZoomMath.rect(from: from, size: size, progress: p)
        let scale = rect.width / max(size.width, 1)
        content
            .clipShape(ZoomClip(height: p >= 1 ? nil : rect.height / max(scale, 0.01), radius: radius * (1 - p) / max(scale, 0.01)))
            .drawn(scale: scale)
            .shadow(color: SumTheme.shadowColor.opacity(p >= 1 || p <= 0 ? 0 : 0.35), radius: 24, y: 10)
            .drawn(x: rect.minX, y: rect.minY)
            // With a card in front, the page comes through it early on.
            .opacity(fades ? min(p, 1) : min(1, p * 5))
    }
}

/// The card's own face, scaled with the page and gone by a third of the way.
private struct ZoomFaceEffect: ViewModifier, Animatable {
    var progress: Double
    let from: CGRect
    let size: CGSize

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let rect = ZoomMath.rect(from: from, size: size, progress: progress)
        content
            .drawn(x: rect.minX, y: rect.minY, scale: rect.width / max(from.width, 1))
            .opacity(max(0, 1 - progress * 3.5))
    }
}

private enum ZoomMath {
    static func rect(from: CGRect, size: CGSize, progress p: Double) -> CGRect {
        CGRect(
            x: from.minX * (1 - p),
            y: from.minY * (1 - p),
            width: from.width + (size.width - from.width) * p,
            height: from.height + (size.height - from.height) * p
        )
    }
}

/// The top of the page down to `height`, with rounded corners; nil cuts nothing.
private struct ZoomClip: Shape {
    var height: CGFloat?
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        guard let height else { return Path(rect.insetBy(dx: -4000, dy: -4000)) }
        return RoundedRectangle(cornerRadius: max(0, radius), style: .continuous)
            .path(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: height))
    }
}

// MARK: - Pages

/// A page kept behind the others (Mac and iPad): the one picked comes in from its side of the sidebar while the
/// last one leaves the other way. The animation reaches only these two effects, never the page's own content.
struct PageTravel: ViewModifier {
    let isShown: Bool
    /// Below the page shown in the sidebar (1) or above it (-1).
    let side: CGFloat
    /// False until it has been drawn once (or true immediately for the initial launch page).
    @State private var isBuilt: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(isShown: Bool, side: CGFloat, startVisible: Bool = false) {
        self.isShown = isShown
        self.side = side
        _isBuilt = State(initialValue: startVisible)
    }

    func body(content: Content) -> some View {
        let shows = isShown && isBuilt
        // The first page of the window is just there; one built now comes from the side it was picked on.
        let from = isBuilt ? side : DashboardState.shared.travelSide
        content
            .animation(SumMotion.page) {
                $0
                    .opacity(shows ? 1 : 0)
                    .drawn(y: shows || reduceMotion ? 0 : from * 28)
            }
            .task(id: isShown) {
                guard isShown, !isBuilt else { return }
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                isBuilt = true
            }
    }
}

// MARK: - Arrivals

/// How new content in the same place comes in.
enum Arrival: Equatable {
    /// Later in time, or further right.
    case forward
    case back
    /// A closer look (a day of the week shown), and back out.
    case closer
    case wider
    /// Another thing altogether.
    case fresh

    fileprivate var offset: CGFloat {
        switch self {
        case .forward: 44
        case .back: -44
        default: 0
        }
    }

    fileprivate var scale: CGFloat {
        switch self {
        case .closer: 0.94
        case .wider: 1.05
        default: 1
        }
    }

    fileprivate var lift: CGFloat { self == .fresh ? 10 : 0 }
}

private struct ArrivalFrame {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var scale: CGFloat = 1
    var opacity: Double = 1
}

private struct ArrivalModifier<Key: Equatable>: ViewModifier {
    let key: Key
    let kind: (Key, Key) -> Arrival?
    @State private var arrival = Arrival.fresh
    @State private var count = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // Never from nothing: an empty moment between the two reads as a flicker.
        let from = reduceMotion ? ArrivalFrame(opacity: 0.4) : ArrivalFrame(x: arrival.offset, y: arrival.lift, scale: arrival.scale, opacity: 0.4)
        content
            .keyframeAnimator(initialValue: ArrivalFrame(), trigger: count) { view, frame in
                view
                    .drawn(x: frame.x, y: frame.y, scale: frame.scale, anchor: .top)
                    .opacity(frame.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.x) { MoveKeyframe(from.x); SpringKeyframe(0, duration: 0.38, spring: .smooth) }
                KeyframeTrack(\.y) { MoveKeyframe(from.y); SpringKeyframe(0, duration: 0.38, spring: .smooth) }
                KeyframeTrack(\.scale) { MoveKeyframe(from.scale); SpringKeyframe(1, duration: 0.38, spring: .smooth) }
                KeyframeTrack(\.opacity) { MoveKeyframe(from.opacity); CubicKeyframe(1, duration: 0.26) }
            }
            .onChange(of: key) { old, new in
                guard let kind = kind(old, new) else { return }
                arrival = kind
                count += 1
            }
    }
}

extension View {
    /// Content that stays in place but shows something else when `key` changes: it comes in the way `kind` says
    /// (nil for no movement).
    func arrives<Key: Equatable>(_ key: Key, as kind: @escaping (Key, Key) -> Arrival?) -> some View {
        modifier(ArrivalModifier(key: key, kind: kind))
    }

    /// A line of news floating at the top of a page, dropping in from its edge.
    func floatingBanner() -> some View {
        self
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background { ElevatedSurface(fill: SumTheme.floatingBackground, radius: 12, elevation: .high) }
            .overlay(RoundedRectangle.sum(12).strokeBorder(SumTheme.edge, lineWidth: 1))
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .transition(.move(edge: .top).combined(with: .opacity))
    }

    /// Lights up once when `isLit` turns on: "this is where you were taken".
    func arrivalGlow(_ isLit: Bool) -> some View { modifier(ArrivalGlow(isLit: isLit)) }
}

private struct ArrivalGlow: ViewModifier {
    let isLit: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle.sum()
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .shadow(color: Color.accentColor.opacity(0.6), radius: 8)
                    .opacity(isLit ? 1 : 0)
                    .animation(isLit ? SumMotion.snappy : .easeOut(duration: 0.7), value: isLit)
                    .allowsHitTesting(false)
            }
    }
}

// MARK: - Back

/// "‹ Week": a way back within a page, named after where it leads. Between pages it's the arrow beside the sidebar's
/// button (Mac, iPad) or the title bar's (iPhone): one way back, never two.
struct BackLink: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .bold))
                Text(title)
                    .font(SumType.body.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
        }
        .buttonStyle(.sumRow)
        .fixedSize()
        .accessibilityLabel("Back to \(title)")
    }
}
