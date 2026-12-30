import Charts
import SwiftUI
import SumCore

/// Time by kind (or by category, device or app) as soft stacked bars on a card. Each slot is one bar, rounded
/// only at its foot and its top, with its series stacked inside it in flat bands. The header picks the bar size,
/// what the bars are split by and which kinds show; the legend's chips hide and show series. Hovering (or
/// dragging a finger across) a slot lights a column behind it, dims the others and shows that slot's time
/// beside the pointer.
struct BriefKindChart: View {
    let series: StackedSeries
    /// The period, to know which bar sizes fit it.
    let interval: DateInterval
    /// The bar size Auto picks for the period.
    let automatic: TimeGranularity
    @Binding var bars: ChartBarSize
    @Binding var grouping: ChartGrouping
    @Binding var kinds: KindFilter

    /// Series switched off in the legend, until the bars are split another way.
    @State private var hidden: Set<String> = []
    @State private var selected: Date?
    /// The slot dimmed around, kept while the dimming fades out.
    @State private var dimmedAround: Date?
    /// Where a finger is on the chart, on screens without a pointer.
    @State private var touch: CGPoint?
    @State private var plot = PlotGeometry()

    private let height: CGFloat = 180

    var body: some View {
        let shown = series.series.indices.filter { !hidden.contains(series.series[$0].id) }
        let total = shown.reduce(0) { $0 + series.series[$1].total }
        SumCard {
            VStack(alignment: .leading, spacing: 14) {
                header(total: total)
                chart(shown)
                legend
            }
        }
        .onChange(of: grouping) {
            hidden = []
            selected = nil
        }
    }

    // MARK: - Header

    private func header(total: TimeInterval) -> some View {
        let eyebrow = SectionEyebrow("Time by \(grouping.title.lowercased())", trailing: DurationFormatting.compact(total))
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                eyebrow
                controls
            }
            VStack(alignment: .leading, spacing: 10) {
                eyebrow
                controls
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            barsControl
            groupingControl
            kindsControl
        }
    }

    private var barsControl: some View {
        OptionButton(title: ChartBarSize(series.granularity).title, symbol: "chart.bar.xaxis", help: "Bar size") { dismiss in
            OptionHeading("One bar per")
            ForEach(ChartBarSize.allCases) { size in
                let fits = size.fits(interval)
                OptionRow(
                    title: size.title,
                    detail: size == .auto ? "\(ChartBarSize(automatic).title) for this period" : (fits ? nil : "Too many bars for this period"),
                    isOn: size == bars,
                    isEnabled: fits
                ) {
                    bars = size
                    dismiss()
                }
            }
        }
    }

    private var groupingControl: some View {
        OptionButton(title: grouping.title, symbol: "square.stack.3d.up", help: "Split bars by") { dismiss in
            OptionHeading("Split bars by")
            ForEach(ChartGrouping.allCases) { option in
                OptionRow(title: option.title, detail: option == .app ? "Top 6 and the rest" : nil, isOn: option == grouping) {
                    grouping = option
                    dismiss()
                }
            }
        }
    }

    private var kindsControl: some View {
        OptionButton(title: kinds.title, symbol: kinds.symbol, isActive: kinds != .all, help: "Kinds shown") { dismiss in
            OptionHeading("Show")
            ForEach(KindFilter.allCases) { filter in
                OptionRow(title: filter.title, detail: filter.detail, isOn: filter == kinds) {
                    kinds = filter
                    dismiss()
                }
            }
            if !hidden.isEmpty {
                Divider().padding(.vertical, 6)
                OptionRow(title: "Show hidden series", isOn: false) {
                    hidden = []
                    dismiss()
                }
            }
        }
    }

    // MARK: - Chart

    private var domain: ClosedRange<Date> {
        let start = series.buckets.first?.start ?? series.interval.start
        return start...max(start.addingTimeInterval(1), series.buckets.last?.end ?? start.addingTimeInterval(3600))
    }

    private func chart(_ shown: [Int]) -> some View {
        let tops = series.buckets.map { bucket in shown.reduce(0) { $0 + max(0, bucket.values[$1]) } }
        let tallest = tops.max() ?? 0
        let step = Self.step(for: tallest, granularity: series.granularity)
        let top = step * 2
        let style = barStyle
        let highlighted = series.buckets.contains { $0.start == selected } ? selected : nil
        return ZStack(alignment: .topLeading) {
            highlightColumn(highlighted)
            KindBars(
                series: series,
                shown: shown,
                step: step,
                top: top,
                ratio: style.ratio,
                radius: style.radius,
                axis: axis,
                domain: domain,
                plot: $plot
            )
            .equatable()
            dimLayer(tops: tops, top: top, style: style)
                .opacity(highlighted == nil ? 0 : 1)
            hoverSurface
            if tallest <= 0, plot.isReady {
                Text(series.isEmpty ? (kinds == .all ? "Nothing tracked" : "Nothing tracked for these kinds") : "Every series is hidden")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .position(x: plot.frame.midX, y: plot.frame.midY)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: height)
    }

    /// A slot's share given to its bar, and the bar's corner radius, for how many slots there are. A lone bar
    /// stays a bar, not a block, and thin bars round only as much as they are wide.
    private var barStyle: (ratio: Double, radius: CGFloat) {
        let count = max(1, series.buckets.count)
        let base: Double
        let radius: CGFloat
        switch count {
        case ...7: (base, radius) = (0.42, 6)
        case ...31: (base, radius) = (0.62, 5)
        case ...120: (base, radius) = (0.62, 3)
        default: (base, radius) = (0.7, 2)
        }
        let slot = (plot.isReady ? plot.frame.width : 600) / CGFloat(count)
        let ratio = min(base, Double(46 / max(slot, 1)))
        return (ratio, max(0.5, min(radius, slot * CGFloat(ratio) / 2.5)))
    }

    /// About six quiet labels across, each under the middle of its bar and naming the bar's start: every six
    /// hours of a day, each day of a longer run of hours, each day of a week, every few days, weeks or months,
    /// or each year. Long runs start half a step in, so the first and last labels are never cut by the edges.
    private var axis: AxisLabels {
        let buckets = series.buckets
        guard !buckets.isEmpty else { return AxisLabels(values: [], labels: []) }
        let calendar = Calendar.current
        let spansYears = calendar.component(.year, from: buckets[0].start) != calendar.component(.year, from: buckets[buckets.count - 1].start)
        func middle(_ bucket: StackedSeries.Bucket) -> Date {
            bucket.start.addingTimeInterval(bucket.end.timeIntervalSince(bucket.start) / 2)
        }
        func labels(_ picked: [StackedSeries.Bucket], _ format: Date.FormatStyle, atStart: Bool = false) -> AxisLabels {
            AxisLabels(values: picked.map { atStart ? $0.start : middle($0) }, labels: picked.map { $0.start.formatted(format) })
        }
        func spread(_ list: [StackedSeries.Bucket]) -> [StackedSeries.Bucket] {
            let every = max(1, Int((Double(list.count) / 6).rounded(.up)))
            let inset = list.count > 24 ? every / 2 : 0
            guard list.count - 1 - inset >= inset else { return [list[list.count / 2]] }
            return stride(from: inset, through: list.count - 1 - inset, by: every).map { list[$0] }
        }
        switch series.granularity {
        case .hourly where buckets.count <= 26:
            return labels(buckets.filter { calendar.component(.hour, from: $0.start) % 6 == 0 }, .dateTime.hour())
        case .hourly:
            // A label at noon, naming the day.
            let noons = buckets.filter { calendar.component(.hour, from: $0.start) == 12 }
            let n = max(1, Int((Double(noons.count) / 6).rounded(.up)))
            return labels(stride(from: 0, to: noons.count, by: n).map { noons[$0] }, .dateTime.weekday(.abbreviated).day(), atStart: true)
        case .daily where buckets.count <= 7:
            return labels(buckets, .dateTime.weekday(.abbreviated))
        case .daily, .weekly:
            // Months, with the year, once the labels are months apart across years.
            let monthsApart = buckets.count > 60 && spansYears
            return labels(spread(buckets), monthsApart ? .dateTime.month(.abbreviated).year(.twoDigits) : .dateTime.day().month(.abbreviated))
        case .monthly:
            return labels(spread(buckets), spansYears ? .dateTime.month(.abbreviated).year(.twoDigits) : .dateTime.month(.abbreviated))
        case .yearly:
            return labels(spread(buckets), .dateTime.year())
        }
    }

    /// Half the axis: the smallest round duration whose double clears the tallest slot (0 · 30m · 1h).
    private static func step(for tallest: TimeInterval, granularity: TimeGranularity) -> TimeInterval {
        let target = tallest > 0 ? tallest : (granularity == .hourly ? 3600 : 7200)
        let minutes: [Double] = [5, 10, 15, 20, 30, 60, 120, 180, 240, 300, 360, 480, 600, 720, 960, 1200, 1440, 1800, 2160, 2880, 3600, 4320, 5760]
        let hours: [Double] = [120, 150, 200, 250, 300, 400, 500, 600, 800, 1000, 1250, 1500, 2000, 2500, 3000, 4000, 5000, 6000, 8000, 10_000]
        let steps = minutes.map { $0 * 60 } + hours.map { $0 * 3600 }
        return steps.first { $0 * 2 >= target } ?? steps[steps.count - 1]
    }

    // MARK: - Hover

    /// A soft rounded column behind the hovered slot, a step above the card.
    @ViewBuilder
    private func highlightColumn(_ date: Date?) -> some View {
        if let bucket = series.buckets.first(where: { $0.start == date }), plot.isReady {
            let x0 = plot.x(bucket.start, in: domain)
            let x1 = plot.x(bucket.end, in: domain)
            let width = max(8, (x1 - x0) * 0.86)
            RoundedRectangle.sum(min(8, width / 2))
                .fill(SumTheme.subtleFill)
                .frame(width: width, height: plot.frame.height + 12)
                .position(x: (x0 + x1) / 2, y: plot.frame.midY)
                .transition(.opacity)
        }
    }

    /// Veils every bar but the hovered one in the card's colour, drawn in one pass so hovering never redraws the
    /// chart itself (the same look as fading the other bars to 30%).
    private func dimLayer(tops: [Double], top: Double, style: (ratio: Double, radius: CGFloat)) -> some View {
        let around = dimmedAround
        let plot = plot
        let domain = domain
        let buckets = series.buckets
        return Canvas { context, _ in
            guard let around, plot.isReady, top > 0 else { return }
            let veil = GraphicsContext.Shading.color(SumTheme.cardBackground.opacity(0.7))
            for (index, bucket) in buckets.enumerated() where bucket.start != around && tops[index] > 0 {
                let x0 = plot.x(bucket.start, in: domain)
                let x1 = plot.x(bucket.end, in: domain)
                let width = (x1 - x0) * CGFloat(style.ratio) + 2
                let height = CGFloat(min(1, tops[index] / top)) * plot.frame.height + 2
                let rect = CGRect(x: (x0 + x1 - width) / 2, y: plot.frame.maxY + 1 - height, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: style.radius + 1, style: .continuous), with: veil)
            }
        }
        .allowsHitTesting(false)
    }

    private var hoverSurface: some View {
        let bucket = series.buckets.first { $0.start == selected }
        return Rectangle()
            .fill(.clear)
            .contentShape(Rectangle())
            .pointerTip(isShown: bucket != nil, touch: touch, onMove: { point in
                if let point { select(atX: point.x) } else { selected = nil }
            }) {
                if let bucket { tooltip(bucket) }
            }
            #if os(iOS)
            // As on the other charts: tap to show and hide, or touch and hold, then slide.
            .onTapGesture { location in
                touch = touch == nil ? location : nil
                if touch == nil { selected = nil } else { select(atX: location.x) }
            }
            .chartHold { location in
                touch = location
                if let location { select(atX: location.x) } else { selected = nil }
            }
            #endif
    }

    private func select(atX x: CGFloat) {
        guard plot.isReady else { return }
        let date = plot.date(atX: x, in: domain)
        let start = series.buckets.first { $0.start <= date && date < $0.end }?.start
        guard start != selected else { return }
        selected = start
        if let start { dimmedAround = start }
    }

    // MARK: - Legend

    /// One capsule per series with time: colour, name, total. Click to hide or show it; Option-click (or the
    /// context menu) to show only it. Wraps onto more rows when narrow.
    private var legend: some View {
        ChipFlow(spacing: 6) {
            ForEach(series.series) { chip($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ item: StackedSeries.Series) -> some View {
        let isHidden = hidden.contains(item.id)
        let color = ChartPalette.color(item.style)
        return Button {
            toggle(item.id)
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(isHidden ? Color.clear : color)
                    .overlay(Circle().strokeBorder(color, lineWidth: 1.2))
                    .frame(width: 7, height: 7)
                Text(item.label)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 140, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                Text(DurationFormatting.compact(item.total))
                    .font(SumType.caption.weight(.semibold).monospacedDigit())
            }
            .font(SumType.caption)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Capsule(style: .continuous).fill(SumTheme.subtleFill))
            .opacity(isHidden ? 0.45 : 1)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.sumPress)
        .help(isHidden ? "Show \(item.label)" : "Hide \(item.label). Option-click to show only \(item.label)")
        .contextMenu {
            Button("Show only \(item.label)") { showOnly(item.id) }
            if !hidden.isEmpty {
                Button("Show all") { hidden = [] }
            }
        }
        .accessibilityLabel(item.label)
        .accessibilityValue(isHidden ? "Hidden" : DurationFormatting.compact(item.total))
        .accessibilityHint(isHidden ? "Shows it on the chart" : "Hides it from the chart")
    }

    private func toggle(_ id: String) {
        #if os(macOS)
        if NSEvent.modifierFlags.contains(.option) {
            showOnly(id)
            return
        }
        #endif
        if hidden.contains(id) { hidden.remove(id) } else { hidden.insert(id) }
    }

    /// Hides every other series; again on the only one shown brings them all back.
    private func showOnly(_ id: String) {
        let others = Set(series.series.map(\.id)).subtracting([id])
        let isAlone = !hidden.contains(id) && others.isSubset(of: hidden)
        hidden = isAlone ? [] : others
    }

    // MARK: - Tooltip

    private func tooltip(_ bucket: StackedSeries.Bucket) -> some View {
        let shown = series.series.indices.filter { !hidden.contains(series.series[$0].id) }
        let total = shown.reduce(0) { $0 + bucket.values[$1] }
        let withDay = series.granularity == .hourly && series.buckets.count > 26
        return TooltipCard {
            VStack(alignment: .leading, spacing: 4) {
                Text(series.granularity.title(start: bucket.start, end: bucket.end, withDay: withDay))
                    .font(SumType.caption.weight(.semibold))
                if total > 0 {
                    ForEach(shown, id: \.self) { index in
                        let value = bucket.values[index]
                        if value > 0 {
                            TooltipRow(color: ChartPalette.color(series.series[index].style), label: series.series[index].label, value: DurationFormatting.compact(value))
                        }
                    }
                    Divider().padding(.vertical, 2)
                    TooltipRow(label: "Total", value: DurationFormatting.compact(total))
                    if kinds == .all && hidden.isEmpty {
                        TooltipRow(label: "Focus", value: DurationFormatting.percentage(bucket.focusShare))
                    }
                } else {
                    Text(bucket.total > 0 ? "Nothing shown" : "Nothing tracked").foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 140, alignment: .leading)
        }
    }
}

// MARK: - Bars

/// Where the plot sits in the chart, and where its first and last moments fall, so hovering can find a slot
/// without asking the chart.
private struct PlotGeometry: Equatable {
    var frame: CGRect = .zero
    var startX: CGFloat = 0
    var endX: CGFloat = 0

    var isReady: Bool { frame.width > 0 && endX > startX }

    func x(_ date: Date, in domain: ClosedRange<Date>) -> CGFloat {
        let span = max(1, domain.upperBound.timeIntervalSince(domain.lowerBound))
        return startX + (endX - startX) * CGFloat(date.timeIntervalSince(domain.lowerBound) / span)
    }

    func date(atX x: CGFloat, in domain: ClosedRange<Date>) -> Date {
        let span = domain.upperBound.timeIntervalSince(domain.lowerBound)
        return domain.lowerBound.addingTimeInterval(span * Double((x - startX) / max(1, endX - startX)))
    }
}

/// Where the axis labels sit, and what each says.
private struct AxisLabels: Equatable {
    let values: [Date]
    let labels: [String]

    func label(at date: Date) -> String? {
        values.firstIndex(of: date).map { labels[$0] }
    }
}

/// The bars alone. Equatable, so hovering (which changes only the layers around it) never redraws them:
/// a year of day bars split six ways is a few thousand marks.
private struct KindBars: View, Equatable {
    let series: StackedSeries
    let shown: [Int]
    let step: Double
    let top: Double
    let ratio: Double
    let radius: CGFloat
    let axis: AxisLabels
    let domain: ClosedRange<Date>
    @Binding var plot: PlotGeometry

    nonisolated static func == (a: KindBars, b: KindBars) -> Bool {
        a.series.id == b.series.id && a.shown == b.shown && a.step == b.step && a.top == b.top
            && a.ratio == b.ratio && a.radius == b.radius && a.axis == b.axis && a.domain == b.domain
    }

    private struct Segment: Identifiable {
        struct ID: Hashable {
            let date: Date
            let series: Int
        }
        let date: Date
        let series: Int
        let start: Double
        let end: Double
        var id: ID { ID(date: date, series: series) }
    }

    /// A whole bar, for the rounded mask.
    private struct Stack: Identifiable {
        let start: Date
        let height: Double
        var id: Date { start }
    }

    /// Each slot's shown series stacked bottom-up, touching.
    private var segments: [Segment] {
        var result: [Segment] = []
        result.reserveCapacity(series.buckets.count * shown.count)
        for bucket in series.buckets {
            var base = 0.0
            for index in shown {
                let value = bucket.values[index]
                guard value > 0 else { continue }
                result.append(Segment(date: bucket.start, series: index, start: base, end: base + value))
                base += value
            }
        }
        return result
    }

    var body: some View {
        let unit = series.granularity.calendarUnit
        let colors = series.series.map { ChartPalette.color($0.style) }
        let labels = series.series.map(\.label)
        let format: Date.FormatStyle = series.granularity == .hourly ? .dateTime.day().month().hour() : .dateTime.day().month().year()
        let stacks = series.buckets.compactMap { bucket -> Stack? in
            let height = shown.reduce(0) { $0 + max(0, bucket.values[$1]) }
            return height > 0 ? Stack(start: bucket.start, height: height) : nil
        }
        Chart {
            ForEach(segments) { segment in
                BarMark(
                    x: .value("Time", segment.date, unit: unit),
                    yStart: .value("From", segment.start),
                    yEnd: .value("To", segment.end),
                    width: .ratio(ratio)
                )
                .foregroundStyle(colors[segment.series])
                .accessibilityLabel(Text("\(labels[segment.series]), ") + Text(segment.date, format: format))
                .accessibilityValue(DurationFormatting.compact(segment.end - segment.start))
            }
            // One rounded bar per slot cuts the bands: only the ends of a stack are round.
            .mask {
                ForEach(stacks) { stack in
                    BarMark(
                        x: .value("Time", stack.start, unit: unit),
                        yStart: .value("From", 0.0),
                        yEnd: .value("To", stack.height),
                        width: .ratio(ratio)
                    )
                    .cornerRadius(radius, style: .continuous)
                }
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...top)
        .chartXAxis {
            AxisMarks(values: axis.values) { value in
                if let date = value.as(Date.self), let label = axis.label(at: date) {
                    // An explicit grey: a hierarchical style here picks up the first series' colour.
                    AxisValueLabel(anchor: .top) { Text(label) }
                        .font(SumType.micro)
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .chartYAxis {
            // Three faint lines: the baseline, half way and the top, labelled "30m", "1h".
            AxisMarks(values: [0, step, top]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(SumTheme.hairline)
                AxisValueLabel {
                    if let seconds = value.as(Double.self), seconds > 0 {
                        Text(DurationFormatting.compact(seconds))
                    }
                }
                .font(SumType.micro)
                .foregroundStyle(Color.secondary)
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                let measured = measure(proxy: proxy, geo: geo)
                Color.clear
                    .onAppear { plot = measured }
                    .onChange(of: measured) { _, new in plot = new }
            }
        }
    }

    private func measure(proxy: ChartProxy, geo: GeometryProxy) -> PlotGeometry {
        guard let anchor = proxy.plotFrame else { return PlotGeometry() }
        let frame = geo[anchor]
        guard let start = proxy.position(forX: domain.lowerBound), let end = proxy.position(forX: domain.upperBound) else {
            return PlotGeometry(frame: frame, startX: frame.minX, endX: frame.maxX)
        }
        return PlotGeometry(frame: frame, startX: frame.minX + start, endX: frame.minX + end)
    }
}
