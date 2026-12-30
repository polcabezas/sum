import SwiftUI
import SumCore

// MARK: - Colour

extension MetricTone {
    /// Green when better, orange when worse, grey otherwise.
    var color: Color {
        switch self {
        case .good: return SumTheme.positive
        case .bad: return SumTheme.negative
        case .neutral: return Color.secondary
        }
    }

    /// The same for marks on a chart: a solid grey rather than the text grey.
    var markColor: Color {
        switch self {
        case .good: return SumTheme.positive
        case .bad: return SumTheme.negative
        case .neutral: return Color.primary.opacity(0.55)
        }
    }
}

extension MetricZone {
    /// Poor orange, normal amber, good green: a fixed zone is about the value, not about a change.
    var color: Color {
        switch tone {
        case .good: return SumTheme.positive
        case .bad: return SumTheme.negative
        case .neutral: return Color(hex: "#F2A92C")
        }
    }
}

extension DailyMetric {
    /// Colour for a change in this metric: more or less, against which way is better.
    func tone(forChange delta: Double?) -> MetricTone {
        guard let delta, abs(delta) >= unit.flatThreshold else { return .neutral }
        switch direction {
        case .higherIsBetter: return delta > 0 ? .good : .bad
        case .lowerIsBetter: return delta < 0 ? .good : .bad
        case .neutral: return .neutral
        }
    }
}

/// "+12%", "−8%", "New", for a change against the period before.
func changeText(_ change: Double?) -> String {
    guard let change else { return "New" }
    if abs(change) < 0.02 { return "Same" }
    return "\(change > 0 ? "+" : "−")\(Int((abs(change) * 100).rounded()))%"
}

/// Green or orange for more or less focus or distraction; grey for leisure and neutral time, which are neither.
func changeColor(_ change: Double?, kind: CategoryKind) -> Color {
    guard let change, abs(change) >= 0.02 else { return .secondary }
    switch kind {
    case .work, .learning: return change > 0 ? SumTheme.positive : SumTheme.negative
    case .distraction: return change > 0 ? SumTheme.negative : SumTheme.positive
    case .leisure, .neutral: return .secondary
    }
}

// MARK: - Choice popover

/// "All kinds ▾": a tray button that opens a short list with a checkmark on the current choice.
/// Choices that don't fit are dimmed, with a reason.
struct ChoiceButton<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let label: String
    var symbol: String?
    let title: (Value) -> String
    var detail: (Value) -> String? = { _ in nil }
    var isEnabled: (Value) -> Bool = { _ in true }
    var help: String = ""
    /// A heading over each run of options that share one.
    var heading: (Value) -> String? = { _ in nil }
    /// Brightens the symbol while the choice hides something.
    var isActive = false
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isActive ? Color.primary : Color.secondary)
                }
                Text(label)
                    .font(SumType.headline)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
        }
        .buttonStyle(.sumRow)
        .controlTray()
        .fixedSize()
        .help(help)
        .popover(isPresented: $isPresented, arrowEdge: .popoverBelow) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.element) { index, option in
                    let enabled = isEnabled(option)
                    if let title = heading(option), index == 0 || heading(options[index - 1]) != title {
                        if index > 0 { Divider().padding(.vertical, 4) }
                        OptionHeading(title)
                    }
                    Button {
                        selection = option
                        isPresented = false
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(title(option)).font(SumType.body)
                                if let detail = detail(option) {
                                    Text(detail)
                                        .font(SumType.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 16)
                            if option == selection {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
                    }
                    .buttonStyle(.sumRow)
                    .disabled(!enabled)
                }
            }
            .padding(6)
            .frame(minWidth: 220)
            .presentationCompactAdaptation(.popover)
        }
    }
}

// MARK: - Device filter

/// All · Mac · iPhone · iPad, one at a time.
struct DeviceFilterControl: View {
    @Binding var selection: AnalyticsDevice

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AnalyticsDevice.allCases) { device in
                let on = device == selection
                Button {
                    selection = device
                } label: {
                    Group {
                        if let kind = device.kind {
                            Image(systemName: kind.symbolName)
                                .font(SumType.body)
                                .frame(width: 30)
                        } else {
                            Text("All")
                                .font(SumType.caption.weight(on ? .semibold : .medium))
                                .padding(.horizontal, 10)
                        }
                    }
                    .frame(height: 28)
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                    .background(RoundedRectangle.sum(SumTheme.compactRadius).fill(on ? SumTheme.selectedFill : .clear))
                    .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
                }
                .buttonStyle(.sumRow)
                .help(device.kind.map { "Only \($0.displayName)" } ?? "All devices")
                .accessibilityLabel(device.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .animation(SumMotion.snappy, value: selection)
        .controlTray()
        .fixedSize()
    }
}

// MARK: - Pointer and touch

/// A tooltip that follows the pointer (or a finger) over a chart, with the position reported so the chart
/// can pick what is under it. On touch screens: tap to show and hide, or touch and hold, then slide.
private struct PointerSelection<Tip: View>: ViewModifier {
    let isShown: Bool
    let onMove: (CGPoint?) -> Void
    let tip: Tip
    @State private var touch: CGPoint?

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .pointerTip(isShown: isShown, touch: touch, onMove: onMove) { tip }
            #if os(iOS)
            .onTapGesture { location in
                if touch == nil {
                    touch = location
                    onMove(location)
                } else {
                    touch = nil
                    onMove(nil)
                }
            }
            .chartHold { location in
                touch = location
                onMove(location)
            }
            #endif
    }
}

extension View {
    /// Follows the pointer or a finger, tells `onMove` where it is, and shows `tip` (a finished card) beside it while `isShown`.
    func pointerSelection<Tip: View>(isShown: Bool, onMove: @escaping (CGPoint?) -> Void, @ViewBuilder tip: () -> Tip) -> some View {
        modifier(PointerSelection(isShown: isShown, onMove: onMove, tip: tip()))
    }
}

// MARK: - Stacked bars

/// What the Analytics bar charts share: one bar per slot with its series stacked in flat bands, masked by one
/// rounded bar so only the foot and the top are round, on a y axis of 0 · half · top in round durations.
enum StackedBars {
    /// A slot's share given to its bar, and the bar's corner radius, for how many slots there are.
    static func style(count: Int) -> (width: Double, radius: CGFloat) {
        switch count {
        case ...7: return (0.42, 6)
        case ...31: return (0.62, 5)
        case ...120: return (0.7, 3)
        default: return (0.8, 1.5)
        }
    }

    /// Half the axis: the smallest round duration whose double clears the tallest bar.
    static func step(for tallest: TimeInterval) -> TimeInterval {
        let target = tallest > 0 ? tallest : 7200
        let minutes: [Double] = [5, 10, 15, 20, 30, 60, 120, 180, 240, 300, 360, 480, 600, 720, 960, 1200, 1440, 1800, 2400, 3000, 3600, 4800, 6000, 7200, 9000, 12_000, 18_000, 24_000, 36_000, 48_000, 60_000]
        let step = minutes.first { $0 * 60 * 2 >= target } ?? (target / 2 / 60).rounded(.up)
        return step * 60
    }
}

// MARK: - Sparkline

/// A small line over its normal band, with a soft gradient fill and the last value as a dot in its status colour.
/// Leading empty days are trimmed so early histories still fill the sparkline's width cleanly.
struct Sparkline: View {
    let values: [Double?]
    var low: [Double?] = []
    var high: [Double?] = []
    var dotColor: Color?
    var lineWidth: CGFloat = 1.6

    private var trimmed: (values: [Double?], low: [Double?], high: [Double?]) {
        guard let first = values.firstIndex(where: { $0 != nil }), first > 0 else {
            return (values, low, high)
        }
        let v = Array(values[first...])
        let l = first < low.count ? Array(low[first...]) : []
        let h = first < high.count ? Array(high[first...]) : []
        return (v, l, h)
    }

    var body: some View {
        let data = trimmed
        let tint = dotColor ?? Color.primary
        GeometryReader { geo in
            let inset: CGFloat = 4
            let width = max(1, geo.size.width - inset * 2)
            let height = max(1, geo.size.height - inset * 2)
            let scale = Scale(values: data.values, low: data.low, high: data.high, height: height, topInset: inset)
            let step = data.values.count > 1 ? width / CGFloat(data.values.count - 1) : 0
            let x = { (index: Int) in data.values.count > 1 ? inset + CGFloat(index) * step : geo.size.width / 2 }
            ZStack {
                band(low: data.low, high: data.high, count: data.values.count, scale: scale, x: x)
                    .fill(Color.primary.opacity(0.08))
                area(values: data.values, scale: scale, x: x, bottom: geo.size.height - 1)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.16), tint.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                line(values: data.values, scale: scale, x: x)
                    .stroke(Color.primary.opacity(0.82), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                if let last = data.values.lastIndex(where: { $0 != nil }), let value = data.values[last] {
                    Circle()
                        .fill(tint)
                        .overlay(Circle().strokeBorder(SumTheme.cardBackground, lineWidth: 1.5))
                        .frame(width: 7, height: 7)
                        .position(x: x(last), y: scale.y(value))
                }
            }
        }
    }

    private struct Scale {
        let low: Double
        let high: Double
        let height: CGFloat
        let topInset: CGFloat

        init(values: [Double?], low lows: [Double?], high highs: [Double?], height: CGFloat, topInset: CGFloat) {
            let all = (values + lows + highs).compactMap { $0 }
            var low = all.min() ?? 0
            var high = all.max() ?? 1
            if high - low < 1e-9 { low -= 1; high += 1 }
            let pad = (high - low) * 0.08
            self.low = low - pad
            self.high = high + pad
            self.height = height
            self.topInset = topInset
        }

        func y(_ value: Double) -> CGFloat {
            topInset + height - CGFloat((value - low) / (high - low)) * height
        }
    }

    private func line(values: [Double?], scale: Scale, x: (Int) -> CGFloat) -> Path {
        Path { path in
            var drawing = false
            for (index, value) in values.enumerated() {
                guard let value else { continue }
                let point = CGPoint(x: x(index), y: scale.y(value))
                if drawing { path.addLine(to: point) } else { path.move(to: point); drawing = true }
            }
        }
    }

    private func area(values: [Double?], scale: Scale, x: (Int) -> CGFloat, bottom: CGFloat) -> Path {
        Path { path in
            let valid = values.enumerated().compactMap { index, value -> (Int, Double)? in
                value.map { (index, $0) }
            }
            guard valid.count > 1, let first = valid.first, let last = valid.last else { return }
            path.move(to: CGPoint(x: x(first.0), y: bottom))
            for (index, value) in valid {
                path.addLine(to: CGPoint(x: x(index), y: scale.y(value)))
            }
            path.addLine(to: CGPoint(x: x(last.0), y: bottom))
            path.closeSubpath()
        }
    }

    /// The band, one closed shape per run of days that have one.
    private func band(low: [Double?], high: [Double?], count: Int, scale: Scale, x: (Int) -> CGFloat) -> Path {
        Path { path in
            var run: [Int] = []
            func close() {
                guard run.count > 1 else { run = []; return }
                path.move(to: CGPoint(x: x(run[0]), y: scale.y(high[run[0]]!)))
                for index in run.dropFirst() { path.addLine(to: CGPoint(x: x(index), y: scale.y(high[index]!))) }
                for index in run.reversed() { path.addLine(to: CGPoint(x: x(index), y: scale.y(low[index]!))) }
                path.closeSubpath()
                run = []
            }
            for index in 0..<count {
                if index < low.count, index < high.count, low[index] != nil, high[index] != nil {
                    run.append(index)
                } else {
                    close()
                }
            }
            close()
        }
    }
}
