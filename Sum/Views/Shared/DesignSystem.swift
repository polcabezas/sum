import SwiftUI
import SumCore

// MARK: - Color

public extension Edge {
    /// Opens a popover below its trigger on both macOS and iOS:
    /// macOS `NSPopover` uses `.bottom` (anchor's bottom edge → opens downward), while iOS
    /// `UIPopoverPresentationController` uses `.top` (arrow at top of popover → opens downward).
    static var popoverBelow: Edge {
        #if os(macOS)
        .bottom
        #else
        .top
        #endif
    }
}

public extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (128, 128, 128)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}

public extension CategoryKind {
    var tintColor: Color {
        Color(hex: defaultColorHex)
    }
}

public extension DeviceKind {
    /// Devices are shades of ink, not colours: colour is reserved for meaning.
    var tintColor: Color {
        switch self {
        case .mac: return Color.primary
        case .iPhone: return Color.primary.opacity(0.6)
        case .iPad: return Color.primary.opacity(0.35)
        }
    }
}

public extension InsightTone {
    var tintColor: Color {
        switch self {
        case .positive: return SumTheme.positive
        case .neutral: return Color.primary
        case .warning: return SumTheme.negative
        }
    }
}

public extension MetricTrend {
    /// Green or orange only when there is something to compare against.
    var changeColor: Color {
        !hasComparison || isFlat ? Color.secondary : (isImproving ? SumTheme.positive : SumTheme.negative)
    }
}

extension Color {
    /// One colour in light mode and another in dark, resolved by the system on every appearance change.
    static func adaptive(light: Color, dark: Color) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
        #else
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
        #endif
    }
}

public enum SumTheme {
    // Surface palette aligned with Notion's warm-neutral light mode and neutral charcoal dark mode.
    // Light: warm off-white sidebar (#F9F8F6), pure white canvas/cards/dock (#FFFFFF) separated by borders & shadows.
    // Dark: deep charcoal canvas (#181818), slightly lighter sidebar & dock (#202020), cards (#222222), floating (#2B2B2B).

    /// Sidebar column (Notion light #F9F8F6 / dark #202020).
    public static let sidebarBackground = Color.adaptive(light: Color(hex: "#F9F8F6"), dark: Color(hex: "#202020"))

    /// Main window canvas behind every screen (Notion light #FFFFFF / dark #181818).
    public static let canvasBackground = Color.adaptive(light: Color(hex: "#FFFFFF"), dark: Color(hex: "#181818"))

    /// Cards and controls sitting on the canvas.
    public static let cardBackground = Color.adaptive(light: Color(hex: "#FFFFFF"), dark: Color(hex: "#222222"))

    /// Bottom entry dock bar.
    public static let dockBackground = Color.adaptive(light: Color(hex: "#FFFFFF"), dark: Color(hex: "#202020"))

    /// Chips, pills, tracks, wells, tiles and hover washes on a card.
    public static let subtleFill = Color.adaptive(light: Color(hex: "#37352F").opacity(0.045), dark: .white.opacity(0.07))

    /// Chosen sidebar section, toggled chip.
    public static let selectedFill = Color.adaptive(light: Color(hex: "#37352F").opacity(0.08), dark: .white.opacity(0.11))

    /// Tooltips, dropdowns, dock input and other floating surfaces (Notion dark #2B2B2B).
    public static let floatingBackground = Color.adaptive(light: Color(hex: "#FFFFFF"), dark: Color(hex: "#2B2B2B"))

    public static let hairline = Color.adaptive(light: Color(hex: "#37352F").opacity(0.09), dark: .white.opacity(0.09))

    /// Ultra-subtle border for quiet seams (e.g., the bottom dock's top edge).
    public static let subtleBorder = Color.adaptive(light: Color(hex: "#37352F").opacity(0.06), dark: .white.opacity(0.06))

    /// Subtle but crisp border for inputs on light surfaces (e.g., the bottom entry field).
    public static let inputBorder = Color.adaptive(light: Color(hex: "#37352F").opacity(0.13), dark: .white.opacity(0.06))

    /// Neutral charcoal shadow tint — avoids pure #000000 while matching Notion's neutral grays.
    public static let shadowColor = Color.adaptive(light: Color(hex: "#0F0F0F"), dark: Color(hex: "#080808"))

    /// 1 pt inner top-edge catch-light on elevated surfaces.
    public static let topHighlight = Color.adaptive(light: .white.opacity(0.75), dark: .white.opacity(0.08))

    /// Text a step below secondary: footnotes, "Usually …" lines. The system's tertiary grey is too faint to read
    /// at caption size, so this sits between it and secondary.
    public static let faint = Color.adaptive(light: Color(hex: "#37352F").opacity(0.5), dark: .white.opacity(0.46))

    /// The edge of a raised surface: a hairline lit from above in dark mode.
    public static var edge: LinearGradient {
        LinearGradient(colors: [edgeTop, edgeBottom], startPoint: .top, endPoint: .bottom)
    }

    private static let edgeTop = Color.adaptive(light: Color(hex: "#37352F").opacity(0.06), dark: .white.opacity(0.10))
    private static let edgeBottom = Color.adaptive(light: Color(hex: "#37352F").opacity(0.10), dark: .white.opacity(0.04))

    /// Better / worse. The only non-category colours in the app.
    public static let positive = Color(hex: "#38C04A")
    public static let negative = Color(hex: "#EC5A2A")

    public static let cornerRadius: CGFloat = 14
    public static let compactRadius: CGFloat = 9

    /// Concentric inner corner radius (`outer - inset`) so nested rounded shapes share the same center.
    public static func innerRadius(outer: CGFloat = cornerRadius, inset: CGFloat) -> CGFloat {
        max(0, outer - inset)
    }

    /// Concentric outer corner radius (`inner + inset`) so a container shares the same center as its inner items.
    public static func outerRadius(inner: CGFloat = compactRadius, inset: CGFloat) -> CGFloat {
        inner + inset
    }
}

// MARK: - Type

/// Helvetica Neue in a few sizes and weights; every style scales with Dynamic Type.
public enum SumType {
    private static func helvetica(_ size: CGFloat, _ weight: Font.Weight, _ style: Font.TextStyle) -> Font {
        Font.custom("Helvetica Neue", size: size, relativeTo: style).weight(weight)
    }

    /// Big numbers and page heroes. Pair with `.tracking(-1.5)`.
    public static let display = helvetica(44, .bold, .largeTitle)
    public static let title = helvetica(20, .bold, .title3)
    public static let headline = helvetica(14, .medium, .headline)
    public static let body = helvetica(13, .regular, .body)
    public static let caption = helvetica(12, .regular, .caption)
    public static let micro = helvetica(10, .medium, .caption2)
    public static let numeric = helvetica(14, .medium, .headline).monospacedDigit()
}

// MARK: - Building Blocks

/// Realistic multi-layered elevation levels: each pairs a directional key shadow (with negative spread so it
/// doesn't bleed out the sides) with a soft ambient umbra, tinted in desaturated slate rather than pure black.
public enum SumElevation {
    /// Resting cards, control trays, dock input.
    case low
    /// Hovered interactive cards, sticky bars.
    case medium
    /// Floating tooltips, dropdowns, popovers.
    case high

    struct Spec {
        let keyY: CGFloat
        let keyBlur: CGFloat
        let keyOpacity: Double
        let keyInset: CGFloat
        let ambientY: CGFloat
        let ambientBlur: CGFloat
        let ambientOpacity: Double
    }

    func spec(for colorScheme: ColorScheme) -> Spec {
        let dark = colorScheme == .dark
        switch self {
        case .low:
            return Spec(
                keyY: 2.5, keyBlur: 4, keyOpacity: dark ? 0.36 : 0.08, keyInset: 2,
                ambientY: 1, ambientBlur: 2, ambientOpacity: dark ? 0.22 : 0.04
            )
        case .medium:
            return Spec(
                keyY: 6, keyBlur: 12, keyOpacity: dark ? 0.44 : 0.10, keyInset: 3,
                ambientY: 2, ambientBlur: 6, ambientOpacity: dark ? 0.26 : 0.05
            )
        case .high:
            return Spec(
                keyY: 14, keyBlur: 24, keyOpacity: dark ? 0.52 : 0.14, keyInset: 4,
                ambientY: 4, ambientBlur: 10, ambientOpacity: dark ? 0.30 : 0.06
            )
        }
    }
}

/// An elevated rounded surface: dual-layer slate shadow (key with negative spread + ambient umbra) and a
/// 1 pt inner top-edge catch-light. Applied inside `.background { ... }` so child text gets no halo.
public struct ElevatedSurface: View {
    public let fill: Color
    public let radius: CGFloat
    public let elevation: SumElevation
    @Environment(\.colorScheme) private var colorScheme

    public init(fill: Color, radius: CGFloat = SumTheme.cornerRadius, elevation: SumElevation = .low) {
        self.fill = fill
        self.radius = radius
        self.elevation = elevation
    }

    public var body: some View {
        let s = elevation.spec(for: colorScheme)
        let shape = RoundedRectangle.sum(radius)
        ZStack {
            // Directional key shadow with negative horizontal spread so it tucks cleanly underneath.
            shape
                .fill(fill)
                .padding(.horizontal, s.keyInset)
                .shadow(color: SumTheme.shadowColor.opacity(s.keyOpacity), radius: s.keyBlur, x: 0, y: s.keyY)
            // Soft ambient umbra + surface fill.
            shape
                .fill(fill)
                .shadow(color: SumTheme.shadowColor.opacity(s.ambientOpacity), radius: s.ambientBlur, x: 0, y: s.ambientY)
            // 1 pt inner top highlight catching overhead light (rendered directly as a stroke, no offscreen clip mask).
            shape
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: SumTheme.topHighlight, location: 0),
                            .init(color: SumTheme.topHighlight.opacity(0), location: 0.14),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        }
    }
}

/// A floating card (elevation 1): continuous corners, a top-lit hairline edge and realistic dual shadows.
/// Pass `interactive: true` to lift its elevation under the pointer (it never changes size).
public struct SumCard<Content: View>: View {
    private let padding: CGFloat
    private let interactive: Bool
    private let content: Content
    @State private var hovered = false

    public init(padding: CGFloat = 16, interactive: Bool = false, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.interactive = interactive
        self.content = content()
    }

    public var body: some View {
        let lifted = interactive && hovered
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Shadows on the card's shape only: on the whole view SwiftUI shadows every text and shape inside
            // (a halo round the words, and a shadow layer per element to draw).
            .background {
                ElevatedSurface(fill: SumTheme.cardBackground, elevation: lifted ? .medium : .low)
            }
            .overlay(RoundedRectangle.sum().strokeBorder(SumTheme.edge, lineWidth: 1))
            .onHover { if interactive { hovered = $0 } }
    }
}

public extension View {
    /// A group of controls sitting straight on the canvas, in a card-level (elevation 1) tray.
    /// Their hover and selected fills are a step above it; outer radius is concentric with `compactRadius` + `2 pt` padding.
    func controlTray(radius: CGFloat = SumTheme.outerRadius(inner: SumTheme.compactRadius, inset: 2)) -> some View {
        padding(2)
            .background {
                ElevatedSurface(fill: SumTheme.cardBackground, radius: radius, elevation: .low)
            }
            .overlay(RoundedRectangle.sum(radius).strokeBorder(SumTheme.edge, lineWidth: 1))
    }
}

public struct SectionEyebrow: View {
    public let title: String
    public var trailing: String?

    public init(_ title: String, trailing: String? = nil) {
        self.title = title
        self.trailing = trailing
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased())
                .font(SumType.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(SumType.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(SumTheme.faint)
            }
        }
    }
}

/// The focus score in a ring whose colour runs from orange (low) through green (good) to blue (great).
public struct FocusScoreRing: View {
    /// nil when there is none: a day off, or nothing tracked.
    public let score: Int?
    public var size: CGFloat = 92
    public var lineWidth: CGFloat = 8
    @State private var drawn: Double = 0
    @Environment(\.isZoomFace) private var isZoomFace

    public init(score: Int?, size: CGFloat = 92, lineWidth: CGFloat = 8) {
        self.score = score
        self.size = size
        self.lineWidth = lineWidth
    }

    private var progress: Double {
        max(0, min(1, Double(score ?? 0) / 100.0))
    }

    public var body: some View {
        let color = SumTheme.scoreColor(Double(score ?? 0))
        ZStack {
            Circle()
                .stroke(color.opacity(0.14), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: isZoomFace ? progress : drawn)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(0.45), radius: lineWidth * 0.9)
            VStack(spacing: 0) {
                Text(score.map { "\($0)" } ?? "–")
                    .font(Font.custom("Helvetica Neue", size: size * 0.34).weight(.bold).monospacedDigit())
                    .tracking(-0.5)
                    .contentTransition(.numericText(value: Double(score ?? 0)))
                if size >= 80, let score {
                    Text(SumTheme.scoreWord(Double(score)))
                        .font(Font.custom("Helvetica Neue", size: size * 0.11).weight(.semibold))
                        .foregroundStyle(color)
                }
            }
        }
        .frame(width: size, height: size)
        .animation(SumMotion.smooth, value: score)
        .onAppear { withAnimation(SumMotion.smooth.delay(0.1)) { drawn = progress } }
        .onChange(of: progress) { _, new in withAnimation(SumMotion.smooth) { drawn = new } }
    }
}

public struct DeviceTagChip: View {
    public let kind: DeviceKind
    public var compact: Bool = true

    public var body: some View {
        HStack(spacing: 4) {
            Image(systemName: kind.symbolName)
                .font(compact ? SumType.micro : SumType.caption.weight(.medium))
            if !compact {
                Text(kind.displayName)
                    .font(SumType.caption.weight(.medium))
            }
        }
        .foregroundStyle(kind.tintColor)
        .padding(.horizontal, compact ? 5 : 8)
        .padding(.vertical, compact ? 2 : 4)
        .background(Capsule(style: .continuous).fill(SumTheme.subtleFill))
    }
}

/// No data for the period yet: what sum. needs to fill it, and the way to the hub settings.
public struct EmptyDashboardCard: View {
    public init() {}

    public var body: some View {
        SumCard(padding: 28) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Nothing here yet")
                    .font(SumType.title)

                Text("sum. tracks your Macs in the background, and every device syncs through your hub over Tailscale. Keep a Mac awake and Tailscale on, and check the hub in Settings › Sync.")
                    .font(SumType.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    DashboardState.shared.jumpToSettings(.sync)
                } label: {
                    Label("Open Settings", systemImage: "gearshape")
                }
                .buttonStyle(.bordered)
            }
        }
    }
}
