import SwiftUI
import SumCore

// Shared motion and feedback. Every screen uses these, so the app moves and responds in one way.
// Every rounded shape uses `.continuous` corners: Apple's smooth G2 curvature, never circular arcs.

public enum SumMotion {
    /// Taps, presses and selection: fast and slightly springy.
    public static let snappy = Animation.snappy(duration: 0.22)
    /// Content changing in place: numbers, charts, rings.
    public static let smooth = Animation.smooth(duration: 0.45)
    /// Content arriving on screen.
    public static let enter = Animation.spring(response: 0.5, dampingFraction: 0.86)
    /// Crossfading between a loading skeleton and its loaded content.
    public static let skeletonFade = Animation.easeInOut(duration: 0.45)
}

public extension Shape where Self == RoundedRectangle {
    /// The app's rounded rectangle, with Apple's continuous (G2) corners.
    static func sum(_ radius: CGFloat = SumTheme.cornerRadius) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

// MARK: - Press feedback

/// Instant response to every press: a small spring scale-down and a dim, plus a hover wash on Mac and iPad.
public struct SumPressStyle: ButtonStyle {
    public var hoverFill: Bool

    public init(hoverFill: Bool = false) {
        self.hoverFill = hoverFill
    }

    public func makeBody(configuration: Configuration) -> some View {
        PressBody(configuration: configuration, hoverFill: hoverFill)
    }

    private struct PressBody: View {
        let configuration: ButtonStyleConfiguration
        let hoverFill: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle.sum(SumTheme.compactRadius)
                        .fill(hoverFill && hovered && isEnabled ? SumTheme.subtleFill : .clear)
                )
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .opacity(configuration.isPressed ? 0.8 : (isEnabled ? 1 : 0.4))
                .animation(SumMotion.snappy, value: configuration.isPressed)
                .animation(SumMotion.snappy, value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

public extension ButtonStyle where Self == SumPressStyle {
    static var sumPress: SumPressStyle { SumPressStyle() }
    static var sumRow: SumPressStyle { SumPressStyle(hoverFill: true) }
}

// MARK: - Loading

/// A soft block standing in for content that is still loading. Still: a moving shimmer redrew it every frame.
public struct SkeletonBlock: View {
    public var width: CGFloat?
    public var height: CGFloat
    public var radius: CGFloat

    public init(width: CGFloat? = nil, height: CGFloat = 14, radius: CGFloat = 6) {
        self.width = width
        self.height = height
        self.radius = radius
    }

    public var body: some View {
        RoundedRectangle.sum(radius)
            .fill(SumTheme.subtleFill)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}


/// A small spinner for work that updates content already on screen.
public struct InlineLoader: View {
    public var label: String?

    public init(_ label: String? = nil) {
        self.label = label
    }

    public var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            if let label {
                Text(label).font(SumType.caption).foregroundStyle(.secondary)
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }
}

// MARK: - Hover tooltips

/// The floating card used for every tooltip: chart hovers, bars and rows. The top of the
/// elevation scale, so it is the lightest surface in dark mode.
public struct TooltipCard<Content: View>: View {
    private let content: Content
    @Environment(\.colorScheme) private var colorScheme

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .font(SumType.caption)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .sumGlassSurface(radius: 12, clear: false, interactive: false)
            .fixedSize()
    }
}

/// One line of a tooltip: colour dot, label, value.
public struct TooltipRow: View {
    let color: Color?
    let label: String
    let value: String

    public init(color: Color? = nil, label: String, value: String) {
        self.color = color
        self.label = label
        self.value = value
    }

    public var body: some View {
        HStack(spacing: 6) {
            if let color {
                Circle().fill(color).frame(width: 7, height: 7)
            }
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).font(SumType.caption.weight(.semibold)).monospacedDigit()
        }
    }
}

// One layer per screen draws the tooltip, above everything on it: a tooltip drawn inside its own row would be
// covered by whatever comes later on the page. Hovered views publish their tip and where the pointer is over
// them; the layer puts the tip beside the pointer, always inside the screen.

private struct TooltipItem {
    let anchor: Anchor<CGRect>
    let point: CGPoint
    let view: AnyView
}

private struct TooltipPreference: PreferenceKey {
    static var defaultValue: TooltipItem? { nil }
    static func reduce(value: inout TooltipItem?, nextValue: () -> TooltipItem?) {
        value = nextValue() ?? value
    }
}

/// Where a tip of `size` goes for a pointer at `point` inside `bounds`: below and right of the pointer like a
/// system tooltip (above a finger on touch screens), flipped when it would spill, then kept 8 pt inside.
private func tooltipOrigin(for point: CGPoint, size: CGSize, in bounds: CGSize) -> CGPoint {
    let margin: CGFloat = 8
    var x = point.x + 14
    if x + size.width > bounds.width - margin { x = point.x - 14 - size.width }
    #if os(iOS)
    var y = point.y - 28 - size.height
    if y < margin { y = point.y + 28 }
    #else
    var y = point.y + 18
    if y + size.height > bounds.height - margin { y = point.y - 10 - size.height }
    #endif
    return CGPoint(
        x: min(max(margin, x), max(margin, bounds.width - margin - size.width)),
        y: min(max(margin, y), max(margin, bounds.height - margin - size.height))
    )
}

#if os(macOS)
/// `tooltipOrigin` on screen, where y runs up: the bottom-left corner of a tip for a pointer at `point`.
@MainActor
private func tooltipScreenOrigin(for point: CGPoint, size: CGSize, in screen: CGRect) -> CGPoint {
    let margin: CGFloat = 8
    var x = point.x + 14
    if x + size.width > screen.maxX - margin { x = point.x - 14 - size.width }
    var y = point.y - 18 - size.height
    if y < screen.minY + margin { y = point.y + 10 }
    return CGPoint(
        x: min(max(screen.minX + margin, x), max(screen.minX + margin, screen.maxX - margin - size.width)),
        y: min(max(screen.minY + margin, y), max(screen.minY + margin, screen.maxY - margin - size.height))
    )
}
#endif

private struct PointerTipModifier<Tip: View>: ViewModifier {
    let isShown: Bool
    let touch: CGPoint?
    let delay: Duration
    let onMove: ((CGPoint?) -> Void)?
    let tip: Tip
    /// Where the tip sits: set once it shows, then following the pointer. Lives here, so that redraws only the
    /// tip, never the view under it.
    @State private var pointer: CGPoint?
    /// The pointer before the tip shows, kept without redrawing anything.
    @State private var resting = PointerBox()
    @State private var wait: Task<Void, Never>?
    @Environment(\.showsHoverTips) private var showsHoverTips

    func body(content: Content) -> some View {
        content
            .onContinuousHover { phase in
                guard showsHoverTips else { return }
                switch phase {
                case .active(let point):
                    onMove?(point)
                    if pointer != nil {
                        pointer = point
                    } else {
                        resting.point = point
                        if wait == nil { arm() }
                    }
                case .ended:
                    onMove?(nil)
                    wait?.cancel()
                    wait = nil
                    if pointer != nil { TooltipTiming.closed() }
                    pointer = nil
                }
            }
            .anchorPreference(key: TooltipPreference.self, value: .bounds) { [tip] anchor in
                guard isShown, let point = touch ?? pointer else { return nil }
                return TooltipItem(anchor: anchor, point: point, view: AnyView(tip))
            }
    }

    /// Shows the tip once the pointer has rested `delay`, or at once while another tip has only just closed.
    private func arm() {
        guard !TooltipTiming.isWarm else {
            pointer = resting.point
            return
        }
        wait = Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            wait = nil
            pointer = resting.point
        }
    }
}

private final class PointerBox {
    var point: CGPoint?
}

/// Moving from one tip straight to the next shows it at once, as system tooltips do.
@MainActor
private enum TooltipTiming {
    private static var lastClosed: ContinuousClock.Instant?

    static var isWarm: Bool {
        lastClosed.map { ContinuousClock.now - $0 < .milliseconds(400) } ?? false
    }

    static func closed() { lastClosed = .now }
}

public extension View {
    /// Draws the tooltips of everything inside, on top of it. Put it once at the root of a screen.
    func tooltipLayer() -> some View {
        overlayPreferenceValue(TooltipPreference.self) { item in
            GeometryReader { geo in
                // A stack, not a bare `if`: an overlay ignores the alignment guides of conditional content.
                ZStack(alignment: .topLeading) {
                    Color.clear
                    if let item {
                        let frame = geo[item.anchor]
                        let point = CGPoint(x: frame.minX + item.point.x, y: frame.minY + item.point.y)
                        let bounds = geo.size
                        item.view
                            .alignmentGuide(.leading) { d in -tooltipOrigin(for: point, size: CGSize(width: d.width, height: d.height), in: bounds).x }
                            .alignmentGuide(.top) { d in -tooltipOrigin(for: point, size: CGSize(width: d.width, height: d.height), in: bounds).y }
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.12), value: item == nil)
            }
            .allowsHitTesting(false)
        }
    }

    #if os(macOS)
    /// `tooltipLayer()` for the entry bar and what sits beside it: the tips float in a panel over the window, beside
    /// the pointer as a system tooltip sits, always inside the screen.
    func tooltipPanelLayer() -> some View {
        overlayPreferenceValue(TooltipPreference.self) { item in
            GeometryReader { geo in
                let point = item.map { item in
                    let frame = geo[item.anchor]
                    return CGPoint(x: frame.minX + item.point.x, y: frame.minY + item.point.y)
                }
                Color.clear
                    .overlayPanel(item.map(\.view), interactive: false, point: point) { pointer, size, screen in
                        tooltipScreenOrigin(for: pointer.origin, size: size, in: screen)
                    }
            }
            .allowsHitTesting(false)
        }
        // Shown here: a `tooltipLayer()` further out would show it a second time.
        .transformPreference(TooltipPreference.self) { $0 = nil }
    }
    #endif

    /// Shows `tip` (a finished card) beside the pointer once it has rested `delay` over this view, while
    /// `isShown` holds. `onMove` hears the pointer at once, in this view's coordinates, for views that pick what to
    /// show by position. `touch` places it where a finger is on screens without a pointer, straight away.
    func pointerTip<Tip: View>(
        isShown: Bool = true,
        touch: CGPoint? = nil,
        delay: Duration = .milliseconds(300),
        onMove: ((CGPoint?) -> Void)? = nil,
        @ViewBuilder _ tip: () -> Tip
    ) -> some View {
        modifier(PointerTipModifier(isShown: isShown, touch: touch, delay: delay, onMove: onMove, tip: tip()))
    }

    /// A tooltip card that follows the pointer over the view, after a moment's rest: passing over a button
    /// shows nothing.
    func hoverTip<Tip: View>(@ViewBuilder _ tip: () -> Tip) -> some View {
        pointerTip(delay: .milliseconds(600)) { TooltipCard { tip() } }
    }
}

// MARK: - Score

public extension SumTheme {
    /// Bad to good to great: orange, amber, green, then blue at the top.
    static func scoreColor(_ score: Double) -> Color {
        let stops: [(Double, (Double, Double, Double))] = [
            (0, (0xEC, 0x5A, 0x2A)),
            (45, (0xF2, 0xA9, 0x2C)),
            (70, (0x38, 0xC0, 0x4A)),
            (90, (0x2E, 0x80, 0xE0)),
        ]
        let s = max(0, min(100, score))
        guard let upper = stops.firstIndex(where: { $0.0 >= s }), upper > 0 else {
            let c = s <= 0 ? stops[0].1 : stops[stops.count - 1].1
            return Color(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255)
        }
        let (a, ca) = stops[upper - 1]
        let (b, cb) = stops[upper]
        let t = (s - a) / (b - a)
        return Color(
            red: (ca.0 + (cb.0 - ca.0) * t) / 255,
            green: (ca.1 + (cb.1 - ca.1) * t) / 255,
            blue: (ca.2 + (cb.2 - ca.2) * t) / 255
        )
    }

    static func scoreWord(_ score: Double) -> String {
        switch score {
        case 90...: return "Great"
        case 70..<90: return "Good"
        case 45..<70: return "Fair"
        default: return "Low"
        }
    }
}

// MARK: - Change

/// The change against the previous period: an arrow and a percentage in a tinted pill.
/// Green or orange only when there is something to compare against; grey otherwise.
public struct ChangePill: View {
    let trend: MetricTrend
    var size: CGFloat

    public init(_ trend: MetricTrend, size: CGFloat = 13) {
        self.trend = trend
        self.size = size
    }

    private var tint: Color {
        guard trend.hasComparison, !trend.isFlat else { return .secondary }
        return trend.isImproving ? SumTheme.positive : SumTheme.negative
    }

    /// Grey "No change" sits a step above the card it is on; changes keep their colour.
    private var fill: Color {
        guard trend.hasComparison, !trend.isFlat else { return SumTheme.subtleFill }
        return tint.opacity(0.14)
    }

    private var symbol: String? {
        guard let change = trend.change, !trend.isFlat else { return nil }
        return change > 0 ? "arrow.up.right" : "arrow.down.right"
    }

    private var text: String {
        guard let change = trend.change else { return trend.current > 0 ? "No data before" : "No change" }
        if trend.isFlat { return "No change" }
        return "\(Int((abs(change) * 100).rounded()))%"
    }

    public var body: some View {
        HStack(spacing: 3) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.85, weight: .bold))
            }
            Text(text)
                .font(Font.custom("Helvetica Neue", size: size).weight(.semibold).monospacedDigit())
        }
        .foregroundStyle(tint)
        .padding(.horizontal, size * 0.6)
        .padding(.vertical, size * 0.25)
        .background(Capsule(style: .continuous).fill(fill))
    }
}
