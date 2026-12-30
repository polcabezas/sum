import Charts
import SwiftUI
import SumCore

/// One metric's history: its average over a window (or the hovered day) against its normal range, a chart of the
/// days, weeks or months in the window up to today so far, how the days split across zones, and how the 7-day average moved.
/// Everything comes from the series already worked out for the cards: nothing is read again.
struct MetricDetailView: View {
    let library: MetricLibrary
    @Binding var metric: DailyMetric.ID
    /// iPhone: smaller margins.
    let isCompact: Bool

    var body: some View {
        ScrollView {
            MetricDetailPage(library: library, metric: $metric, isCompact: isCompact)
                .fitsPageWidth()
        }
        .background(SumTheme.canvasBackground)
    }
}

/// The detail's content, without its scroll view.
struct MetricDetailPage: View {
    let library: MetricLibrary
    @Binding var metric: DailyMetric.ID
    let isCompact: Bool

    @AppStorage("analyticsMetricSpan") private var spanRaw = MetricWindow.Span.days30.rawValue
    @State private var window = MetricWindow()
    /// The bar size picked, when it suits the window; otherwise the window's own.
    @State private var chosenUnit: AnalyticsTimeUnit?
    /// The start of the point under the pointer.
    @State private var selected: Date?
    @State private var showsCustom = false

    /// What the chart shows: another metric, or another stretch of time.
    private struct ChartKey: Equatable {
        var metric: DailyMetric.ID
        var start: Date
        var days: Int

        func change(to new: ChartKey) -> Arrival? {
            if metric != new.metric { return .fresh }
            // "Last 30 days" moving on a day, or a month a day longer than the one before, isn't a change of scale.
            if abs(days - new.days) > 3 { return new.days < days ? .closer : .wider }
            return new.start > start ? .forward : new.start < start ? .back : nil
        }
    }

    private static let spans: [MetricWindow.Span] = [.days7, .days30, .months3, .months6, .year, .all]
    private static let units: [AnalyticsTimeUnit] = [.day, .week, .month]

    var body: some View {
        if let series = library[metric] {
            let interval = window.interval(firstDay: library.firstDay, now: library.now)
            let unit = resolvedUnit(for: interval)
            let points = series.points(in: interval, unit: unit, today: library.today)
            // Averages and the cards below count whole days: today so far is only drawn.
            let shown = series.indices(in: interval)
            let range = library.today.map { shown.clamped(to: 0..<$0) } ?? shown
            VStack(alignment: .leading, spacing: 20) {
                metricMenu
                    .besideSidebarButton()
                controls(interval: interval, unit: unit)
                SumCard(padding: 18) {
                    VStack(alignment: .leading, spacing: 16) {
                        summary(series, points: points, range: range, unit: unit)
                        if points.contains(where: { $0.value != nil }) {
                            MetricChart(series: series, points: points, unit: unit, average: series.average(in: range), selected: $selected)
                        } else {
                            Text("No \(series.metric.name.lowercased()) in these days.")
                                .font(SumType.body)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 160)
                        }
                        todaySoFar(series, in: shown)
                    }
                    .arrives(ChartKey(metric: metric, start: interval.start, days: Int(interval.duration / 86_400))) { $0.change(to: $1) }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                    MetricBreakdown(series: series, range: range)
                    MetricTrendsAnalysis(series: series, endIndex: range.last)
                    if metric == .blockedAttempts, let blocked = library.blocked {
                        MostBlocked(log: blocked, interval: interval)
                    }
                }
                MetricAbout(metric: metric)
            }
            .padding([.horizontal, .bottom], isCompact ? 16 : 24)
            .padding(.top, isCompact ? 16 : PageTop.padding(24))
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity)
            .onAppear {
                if window.span != .custom, let span = MetricWindow.Span(rawValue: spanRaw), span != .custom {
                    window = MetricWindow(span: span)
                }
            }
            .onChange(of: metric) { _, _ in selected = nil }
            #if os(iOS)
            .sensoryFeedback(.selection, trigger: metric)
            #endif
        }
    }

    private func resolvedUnit(for interval: DateInterval) -> AnalyticsTimeUnit {
        if let chosenUnit, MetricWindow.allows(chosenUnit, for: interval) { return chosenUnit }
        return MetricWindow.automaticUnit(for: interval)
    }

    // MARK: - Header

    /// Every metric with something to show, in a native menu under its groups.
    private var metricMenu: some View {
        let current = DailyMetric.named(metric)
        return Menu {
            Picker("Metric", selection: $metric) {
                ForEach(library.groups, id: \.id) { group in
                    Section(group.title) {
                        ForEach(group.metrics) { item in
                            Label(item.name, systemImage: item.symbol).tag(item.id)
                        }
                    }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: current.symbol)
                    .font(SumType.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(current.name)
                    .font(SumType.headline)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.sumRow)
        .controlTray()
        .fixedSize()
        .accessibilityLabel("Metric, \(current.name)")
    }

    // MARK: - Window

    private func controls(interval: DateInterval, unit: AnalyticsTimeUnit) -> some View {
        let spanPicker = HStack(spacing: 8) {
            CapsulePicker(options: Self.spans, selection: spanBinding, onCanvas: true, title: \.title)
            customButton
            stepper
        }
        let unitPicker = CapsulePicker(
            options: Self.units,
            selection: Binding { unit } set: { chosenUnit = $0; selected = nil },
            onCanvas: true,
            title: \.title,
            isEnabled: { MetricWindow.allows($0, for: interval) }
        )
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                spanPicker
                Spacer(minLength: 0)
                unitPicker
            }
            VStack(alignment: .leading, spacing: 10) {
                spanPicker
                unitPicker
            }
            VStack(alignment: .leading, spacing: 10) {
                CapsulePicker(options: Self.spans, selection: spanBinding, onCanvas: true, title: \.title)
                HStack(spacing: 8) {
                    customButton
                    stepper
                    Spacer(minLength: 0)
                    unitPicker
                }
            }
        }
    }

    private var spanBinding: Binding<MetricWindow.Span> {
        Binding { window.span } set: { span in
            window = MetricWindow(span: span)
            spanRaw = span.rawValue
            selected = nil
        }
    }

    private var customButton: some View {
        let on = window.span == .custom
        return Button {
            showsCustom = true
        } label: {
            Image(systemName: "calendar")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .frame(width: 30, height: 28)
                .background(RoundedRectangle.sum(SumTheme.compactRadius).fill(on ? SumTheme.selectedFill : .clear))
                .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
        }
        .buttonStyle(.sumRow)
        .controlTray()
        .help("Pick dates")
        .accessibilityLabel("Custom range")
        .popover(isPresented: $showsCustom, arrowEdge: .popoverBelow) {
            CustomRangePicker(
                initial: window.interval(firstDay: library.firstDay, now: library.now),
                firstDay: library.firstDay,
                now: library.now
            ) { from, to in
                window = .custom(from: from, to: to)
                selected = nil
                showsCustom = false
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    private var stepper: some View {
        HStack(spacing: 0) {
            step(-1, symbol: "chevron.left", help: "Earlier")
                .disabled(!window.canStepBack(firstDay: library.firstDay, now: library.now))
            step(1, symbol: "chevron.right", help: "Later")
                .disabled(!window.canStepForward(now: library.now))
        }
        .controlTray()
        .fixedSize()
    }

    private func step(_ count: Int, symbol: String, help: String) -> some View {
        Button {
            window = window.stepped(count)
            selected = nil
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
        }
        .buttonStyle(.sumRow)
        .help(help)
    }

    // MARK: - Value

    /// What the card's big number is: the window's daily average, or the point under the pointer.
    private struct Reading {
        var value: Double?
        var caption: String
        var status: MetricStatus = .noData
        var tone: MetricTone = .neutral
        var range: String?
        /// Replaces the status's own words.
        var label: String?
    }

    private func reading(_ series: MetricSeries, points: [MetricPoint], range: Range<Int>, unit: AnalyticsTimeUnit) -> Reading {
        let metric = series.metric
        if let point = points.first(where: { $0.start == selected }) { return reading(of: point, metric: metric, unit: unit) }
        let item = series.item(over: range, average: true)
        guard let value = item.value else {
            // No whole day here yet: today so far is all there is.
            return points.last { $0.value != nil }.map { reading(of: $0, metric: metric, unit: unit) } ?? Reading(caption: "No data")
        }
        let days = series.averaged(range)
        return Reading(
            value: value, caption: averageCaption(days.map { series.days[$0] }, active: days.allSatisfy { series.active[$0] }), status: item.status, tone: item.tone,
            range: item.range.map { "\(metric.unit.format($0.lowerBound)) – \(metric.unit.format($0.upperBound))" }
        )
    }

    private func reading(of point: MetricPoint, metric: DailyMetric, unit: AnalyticsTimeUnit) -> Reading {
        if point.isSoFar {
            return Reading(value: point.value, caption: "Today so far", label: "Still changing until the day ends")
        }
        return Reading(
            value: point.value, caption: Self.title(of: point, unit: unit), status: point.status,
            tone: point.status.tone(for: metric.direction), range: rangeText(point, unit: metric.unit)
        )
    }

    /// "Average of 12 active days · 1 Dec – 14 Dec 2026".
    private func averageCaption(_ days: [Date], active: Bool) -> String {
        guard let first = days.first, let last = days.last else { return "No data" }
        guard days.count > 1 else {
            return "1 \(active ? "active" : "inactive") day · \(first.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()))"
        }
        let from = first.formatted(.dateTime.day().month(.abbreviated))
        let to = last.formatted(.dateTime.day().month(.abbreviated).year())
        return "Average of \(days.count) \(active ? "active" : "inactive") days · \(from) – \(to)"
    }

    /// The metric's name, then the window's average (or the hovered point), what it covers, and where it sits.
    private func summary(_ series: MetricSeries, points: [MetricPoint], range: Range<Int>, unit: AnalyticsTimeUnit) -> some View {
        let metric = series.metric
        let reading = reading(series, points: points, range: range, unit: unit)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: metric.symbol)
                    .font(SumType.caption.weight(.semibold))
                Text(metric.name)
                    .font(SumType.caption.weight(.semibold))
                if let device = library.deviceKind {
                    Text("· \(device.displayName)")
                        .font(SumType.caption)
                }
            }
            .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let value = reading.value {
                    Text(metric.unit.number(value))
                        .font(SumType.display.monospacedDigit())
                    if let suffix = metric.unit.suffix {
                        Text(suffix)
                            .font(SumType.headline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("–").font(SumType.display)
                }
            }

            Text(reading.caption)
                .font(SumType.body)
                .foregroundStyle(.secondary)

            StatusLine(status: reading.status, tone: reading.tone, range: reading.range, label: reading.label)

            Text(metric.summary)
                .font(SumType.caption)
                .foregroundStyle(SumTheme.faint)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rangeText(_ point: MetricPoint, unit: MetricUnit) -> String? {
        switch point.status {
        case .noData, .building: return nil
        case .below, .normal, .above:
            guard let low = point.low, let high = point.high else { return nil }
            return "\(unit.format(low)) – \(unit.format(high))"
        }
    }

    /// "Mon 7 Dec", "Week of 30 Nov · avg. of 6 days", "November 2026 · daily average".
    static func title(of point: MetricPoint, unit: AnalyticsTimeUnit) -> String {
        switch unit {
        case .day, .hour:
            return point.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
        case .week:
            return "Week of \(point.start.formatted(.dateTime.day().month(.abbreviated).year())) · avg. of \(point.days) \(point.days == 1 ? "day" : "days")"
        case .month, .year:
            return "\(point.start.formatted(.dateTime.month(.wide).year())) · avg. of \(point.days) \(point.days == 1 ? "day" : "days")"
        }
    }

    /// Today has not ended: its number so far, the chart's hollow point, kept out of the average and the ranges.
    @ViewBuilder
    private func todaySoFar(_ series: MetricSeries, in shown: Range<Int>) -> some View {
        if let today = library.today, shown.contains(today), let value = series.values[today] {
            HStack(spacing: 6) {
                Circle()
                    .strokeBorder(Color.secondary, lineWidth: 1.2)
                    .frame(width: 7, height: 7)
                Text(series.metric.needsWholeDay ? "Today counts once the day ends" : "Today so far · \(series.metric.unit.format(value))")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Chart

/// The line, its points coloured by where each sits against the normal range, the range shaded behind,
/// and a dotted line at the window's average. Today so far ends it: a hollow point on a dashed line.
private struct MetricChart: View {
    let series: MetricSeries
    let points: [MetricPoint]
    let unit: AnalyticsTimeUnit
    let average: Double?
    @Binding var selected: Date?

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var height: CGFloat { sizeClass == .compact ? 200 : 240 }
    #else
    private let height: CGFloat = 240
    #endif

    private var metric: DailyMetric { series.metric }

    /// Consecutive points with a value, so the line and band break over gaps.
    private struct Run: Identifiable {
        let id: Int
        let points: [MetricPoint]
    }

    private var runs: [Run] {
        var runs: [Run] = []
        var current: [MetricPoint] = []
        for point in points where !point.isSoFar {
            if point.value != nil {
                current.append(point)
            } else if !current.isEmpty {
                runs.append(Run(id: runs.count, points: current))
                current = []
            }
        }
        if !current.isEmpty { runs.append(Run(id: runs.count, points: current)) }
        return runs
    }

    var body: some View {
        let scale = MetricScale(points: points, average: average, unit: metric.unit)
        let point = points.first { $0.start == selected }
        let dot: CGFloat = points.count > 70 ? 16 : (points.count > 35 ? 24 : 34)
        let runs = runs
        let soFar = points.last.flatMap { $0.isSoFar && $0.value != nil ? $0 : nil }
        // The whole day (or week) before today, when it has a value: the dashed line starts there.
        let before = points.dropLast().last.flatMap { $0.value != nil ? $0 : nil }
        Chart {
            ForEach(runs) { run in
                ForEach(run.points.filter { $0.low != nil && $0.high != nil }) { point in
                    AreaMark(
                        x: .value("Day", point.start),
                        yStart: .value("Low", point.low!),
                        yEnd: .value("High", point.high!),
                        series: .value("Band", "band-\(run.id)")
                    )
                    .foregroundStyle(Color.primary.opacity(0.07))
                    .interpolationMethod(.monotone)
                }
            }
            if let point {
                RuleMark(x: .value("Selected", point.start))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .foregroundStyle(Color.secondary.opacity(0.7))
            }
            ForEach(runs) { run in
                ForEach(run.points) { point in
                    LineMark(
                        x: .value("Day", point.start),
                        y: .value(metric.name, point.value ?? 0),
                        series: .value("Line", "line-\(run.id)")
                    )
                    .foregroundStyle(Color.primary.opacity(0.75))
                    .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
                }
            }
            if let soFar, let before {
                ForEach([before, soFar]) { point in
                    LineMark(
                        x: .value("Day", point.start),
                        y: .value(metric.name, point.value ?? 0),
                        series: .value("Line", "today")
                    )
                    .foregroundStyle(Color.primary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 4]))
                }
            }
            if let soFar {
                PointMark(
                    x: .value("Day", soFar.start),
                    y: .value(metric.name, soFar.value ?? 0)
                )
                .symbol {
                    Circle()
                        .fill(SumTheme.cardBackground)
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.8), lineWidth: 1.5))
                        .frame(width: soFar.start == selected ? 11 : 8, height: soFar.start == selected ? 11 : 8)
                }
                .accessibilityLabel("Today so far")
                .accessibilityValue(metric.unit.format(soFar.value ?? 0))
            }
            ForEach(points.filter { $0.value != nil && !$0.isSoFar }) { item in
                let tone = item.status.tone(for: metric.direction)
                PointMark(
                    x: .value("Day", item.start),
                    y: .value(metric.name, item.value ?? 0)
                )
                .foregroundStyle(tone.markColor)
                .symbolSize(item.start == selected ? dot * 3 : dot)
                .opacity(selected == nil || item.start == selected ? 1 : 0.55)
                .accessibilityLabel(MetricDetailPage.title(of: item, unit: unit))
                .accessibilityValue("\(metric.unit.format(item.value ?? 0)), \(item.status.title)")
            }
            // Last, so its label sits above the line.
            if let average {
                RuleMark(y: .value("Average", average))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4]))
                    .foregroundStyle(Color.secondary.opacity(0.8))
                    .annotation(position: .top, alignment: .leading, spacing: 4) {
                        Text("Avg. \(metric.unit.format(average))")
                            .font(SumType.body.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            // A clear step lighter than the card, and solid, so the chart doesn't show through.
                            .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.24)))
                            .background(Capsule(style: .continuous).fill(SumTheme.cardBackground))
                    }
            }
        }
        .chartYScale(domain: scale.domain)
        .chartXScale(domain: xDomain, range: .plotDimension(padding: 18))
        .chartYAxis {
            AxisMarks(position: .leading, values: scale.ticks) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(SumTheme.hairline)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(scale.label(number))
                    }
                }
                .font(SumType.micro)
                .foregroundStyle(Color.secondary)
            }
        }
        .chartXAxis {
            // Aligned centres each label under its point; beside it, the latest had no room and was dropped.
            // The strip of active and inactive days runs between them and the plot.
            AxisMarks(preset: .aligned, values: labelledDates) { value in
                let date = value.as(Date.self)
                AxisValueLabel(format: xFormat, verticalSpacing: DayStrip.height + DayStrip.gap * 2)
                    .font(SumType.micro)
                    .foregroundStyle(selected == nil ? Color.secondary : (date == selected ? Color.primary : SumTheme.faint))
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                let plot = proxy.plotFrame.map { geo[$0] } ?? CGRect(origin: .zero, size: geo.size)
                DayStrip(points: points, selected: selected) { proxy.position(forX: $0) }
                    .frame(width: plot.width, height: DayStrip.height)
                    .offset(x: plot.minX, y: plot.maxY + DayStrip.gap)
                if let point, let x = proxy.position(forX: point.start) {
                    DayStatusBadge(point: point)
                        .position(x: plot.minX + x, y: plot.minY - DayStatusBadge.size / 2 - 4)
                        .allowsHitTesting(false)
                }
                Rectangle()
                    .fill(.clear)
                    .pointerSelection(isShown: point != nil, onMove: { location in
                        guard let location else { selected = nil; return }
                        select(atX: location.x - plot.minX, proxy: proxy)
                    }) {
                        if let point { tip(point) }
                    }
            }
        }
        .frame(height: height)
        // Room for the selected day's status above the plot.
        .padding(.top, DayStatusBadge.size)
    }

    private var xDomain: ClosedRange<Date> {
        let first = points.first?.start ?? Date()
        let last = points.last?.start ?? first
        return first...max(last, first.addingTimeInterval(3600))
    }

    /// Up to six points to label, evenly apart, the latest always one: a label per point, never the same day twice.
    private var labelledDates: [Date] {
        let step = max(1, Int((Double(points.count) / 6).rounded(.up)))
        return stride(from: points.count - 1, through: 0, by: -step).map { points[$0].start }.reversed()
    }

    private var xFormat: Date.FormatStyle {
        switch unit {
        case .day, .hour, .week: return .dateTime.day().month(.abbreviated)
        case .month, .year: return .dateTime.month(.abbreviated).year(.twoDigits)
        }
    }

    private func select(atX x: CGFloat, proxy: ChartProxy) {
        guard let date: Date = proxy.value(atX: x) else { return }
        let nearest = points.filter { $0.value != nil }.min { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }
        if nearest?.start != selected { selected = nearest?.start }
    }

    private static func statusText(_ point: MetricPoint) -> String {
        if point.inactiveDays == 0 || point.activeDays == 0 {
            return DayStatus(isActive: point.activeDays > 0).title
        }
        return "\(point.activeDays) active, \(point.inactiveDays) inactive"
    }

    private func tip(_ point: MetricPoint) -> some View {
        let tone = point.isSoFar ? MetricTone.neutral : point.status.tone(for: metric.direction)
        return TooltipCard {
            VStack(alignment: .leading, spacing: 4) {
                Text(point.isSoFar ? "Today so far" : MetricDetailPage.title(of: point, unit: unit))
                    .font(SumType.caption.weight(.semibold))
                TooltipRow(color: tone.markColor, label: unit == .day ? metric.name : "Daily average", value: point.value.map { metric.unit.format($0) } ?? "No data")
                if let low = point.low, let high = point.high {
                    TooltipRow(label: "Normal range", value: "\(metric.unit.format(low)) – \(metric.unit.format(high))")
                }
                TooltipRow(color: DayStatus(isActive: point.activeDays >= point.inactiveDays).color, label: unit == .day ? "Day" : "Days", value: Self.statusText(point))
                if let value = point.value, let zone = metric.zone(for: value) {
                    TooltipRow(color: zone.color, label: "Zone", value: zone.name)
                }
                Text(point.isSoFar ? "Still changing until the day ends" : point.status.title)
                    .foregroundStyle(tone == .neutral ? Color.secondary : tone.color)
            }
            .frame(minWidth: 190, alignment: .leading)
        }
    }
}

/// Under the plot, each point's day in green (active) or grey (inactive). A week's or month's piece is split by
/// how many of each it has.
private struct DayStrip: View {
    static let height: CGFloat = 4
    static let gap: CGFloat = 5

    let points: [MetricPoint]
    let selected: Date?
    /// Where a point's date falls across the plot.
    let x: (Date) -> CGFloat?

    var body: some View {
        Canvas { context, size in
            let centres = points.map { x($0.start) ?? 0 }
            let space = points.count > 70 ? 0.5 : (points.count > 35 ? 1 : 2.0)
            for (index, point) in points.enumerated() {
                // Half way to each neighbour; the first and last reach as far out as in, within the plot.
                let before = index > 0 ? (centres[index] - centres[index - 1]) / 2 : nil
                let after = index + 1 < points.count ? (centres[index + 1] - centres[index]) / 2 : nil
                let from = max(0, centres[index] - (before ?? after ?? size.width / 2))
                let to = min(size.width, centres[index] + (after ?? before ?? size.width / 2))
                let width = max(0.5, to - from - space)
                let days = point.activeDays + point.inactiveDays
                let share = days == 0 ? 0 : CGFloat(point.activeDays) / CGFloat(days)
                var layer = context
                layer.opacity = selected == nil || selected == point.start ? 1 : 0.45
                let left = from + space / 2
                layer.fill(Path(CGRect(x: left, y: 0, width: width * share, height: size.height)), with: .color(DayStatus.active.color))
                layer.fill(Path(CGRect(x: left + width * share, y: 0, width: width * (1 - share), height: size.height)), with: .color(DayStatus.inactive.color))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The selected point's status over its line. With days of both kinds, the other one peeks out behind.
private struct DayStatusBadge: View {
    static let size: CGFloat = 24
    let point: MetricPoint

    var body: some View {
        let main = DayStatus(isActive: point.activeDays >= point.inactiveDays)
        let isMixed = point.activeDays > 0 && point.inactiveDays > 0
        circle(main)
            .overlay { if isMixed { Circle().strokeBorder(.white, lineWidth: 1.5) } }
            .background {
                if isMixed { circle(main == .active ? .inactive : .active).offset(x: Self.size * 0.55) }
            }
            .accessibilityHidden(true)
    }

    private func circle(_ status: DayStatus) -> some View {
        Image(systemName: status.symbol)
            .font(.system(size: status == .active ? 11 : 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: Self.size, height: Self.size)
            .background(Circle().fill(status.color))
    }
}

/// Round steps for a metric's axis: minutes and hours for time, whole points for shares, 1–2–5 otherwise.
private struct MetricScale {
    let ticks: [Double]
    let unit: MetricUnit

    var domain: ClosedRange<Double> { (ticks.first ?? 0)...(ticks.last ?? 1) }

    init(points: [MetricPoint], average: Double?, unit: MetricUnit) {
        self.unit = unit
        var values = points.flatMap { [$0.value, $0.low, $0.high].compactMap { $0 } }
        if let average { values.append(average) }
        var low = values.min() ?? 0
        var high = values.max() ?? 1
        let steps: [Double]
        switch unit {
        case .duration, .timeOfDay:
            steps = [60, 300, 600, 900, 1800, 3600, 7200, 10_800, 14_400, 21_600, 43_200]
        case .percent:
            steps = [0.01, 0.02, 0.05, 0.1, 0.2, 0.25, 0.5]
        default:
            steps = (-1...4).flatMap { power in [1.0, 2, 5].map { $0 * pow(10, Double(power)) } }
        }
        if high - low < 1e-9 {
            low -= steps[0]
            high += steps[0]
        }
        if case .timeOfDay = unit {} else { low = max(0, low) }
        let step = steps.first { (($0 > 0) ? (high / $0).rounded(.up) - (low / $0).rounded(.down) : 99) <= 4 } ?? steps[steps.count - 1]
        var first = (low / step).rounded(.down) * step
        var last = (high / step).rounded(.up) * step
        if case .percent = unit { last = min(last, max(1, high)); first = max(0, first) }
        if last <= first { last = first + step }
        ticks = Array(stride(from: first, through: last + step / 2, by: step))
    }

    func label(_ value: Double) -> String {
        switch unit {
        case .count: return unit.number(value)
        default: return unit.format(value)
        }
    }
}

// MARK: - Breakdown

/// How the window's days split across the metric's fixed zones, or else against the normal range.
private struct MetricBreakdown: View {
    let series: MetricSeries
    let range: Range<Int>

    private struct Part: Identifiable {
        let id: String
        let name: String
        let detail: String
        let color: Color
        let days: Int
        let share: Double
    }

    private var metric: DailyMetric { series.metric }

    private var parts: [Part] {
        if !metric.zones.isEmpty {
            let zones = metric.zones.sorted { $0.lowerBound < $1.lowerBound }
            return series.zoneShares(in: range).map { item in
                let index = zones.firstIndex(of: item.zone) ?? 0
                let next = index + 1 < zones.count ? zones[index + 1].lowerBound : nil
                let detail: String
                if index == 0, let next {
                    detail = "Under \(metric.unit.format(next))"
                } else if let next {
                    detail = "\(metric.unit.format(item.zone.lowerBound)) – \(metric.unit.format(next))"
                } else {
                    detail = "\(metric.unit.format(item.zone.lowerBound)) and over"
                }
                return Part(id: item.zone.name, name: item.zone.name, detail: detail, color: item.zone.color, days: item.days, share: item.share)
            }
        }
        var below = 0, normal = 0, above = 0
        for index in series.averaged(range.clamped(to: series.values.indices)) {
            switch series.status(at: index) {
            case .below: below += 1
            case .normal: normal += 1
            case .above: above += 1
            case .building, .noData: break
            }
        }
        let total = max(1, below + normal + above)
        let direction = metric.direction
        return [
            Part(id: "below", name: "Below normal", detail: "Under your range", color: MetricStatus.below.tone(for: direction).markColor, days: below, share: Double(below) / Double(total)),
            Part(id: "normal", name: "Normal range", detail: "Inside your range", color: Color.primary.opacity(0.22), days: normal, share: Double(normal) / Double(total)),
            Part(id: "above", name: "Above normal", detail: "Over your range", color: MetricStatus.above.tone(for: direction).markColor, days: above, share: Double(above) / Double(total))
        ]
    }

    var body: some View {
        let parts = parts
        let days = parts.reduce(0) { $0 + $1.days }
        SumCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionEyebrow("Breakdown", trailing: days == 1 ? "1 day" : "\(days) days")
                if days == 0 {
                    Text(metric.zones.isEmpty ? "Your range needs 14 days of history first." : "No days with a value here.")
                        .font(SumType.body)
                        .foregroundStyle(.secondary)
                } else {
                    bar(parts.filter { $0.days > 0 })
                    VStack(spacing: 8) {
                        ForEach(parts) { part in
                            HStack(spacing: 8) {
                                Circle().fill(part.color).frame(width: 7, height: 7)
                                Text(part.name).font(SumType.body)
                                Text(part.detail)
                                    .font(SumType.caption)
                                    .foregroundStyle(SumTheme.faint)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text("\(part.days) d")
                                    .font(SumType.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text("\(Int((part.share * 100).rounded()))%")
                                    .font(SumType.numeric)
                                    .frame(minWidth: 38, alignment: .trailing)
                            }
                        }
                    }
                }
            }
        }
    }

    /// One capsule split into zones by their share of days: only its two ends are round.
    private func bar(_ parts: [Part]) -> some View {
        GeometryReader { geo in
            let gaps = CGFloat(max(0, parts.count - 1)) * 2
            HStack(spacing: 2) {
                ForEach(parts) { part in
                    Rectangle()
                        .fill(part.color)
                        .frame(width: max(2, (geo.size.width - gaps) * part.share))
                        .hoverTip {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(part.name).font(SumType.caption.weight(.semibold))
                                TooltipRow(color: part.color, label: part.detail, value: "\(Int((part.share * 100).rounded()))%")
                                TooltipRow(label: "Days", value: "\(part.days)")
                            }
                            .frame(minWidth: 170, alignment: .leading)
                        }
                }
            }
            .clipShape(Capsule(style: .continuous))
        }
        .frame(height: 12)
    }
}

// MARK: - Most blocked

/// The apps and sites the Blocker stopped most often in the window.
private struct MostBlocked: View {
    let log: BlockedAttemptsLog
    let interval: DateInterval

    private struct Row: Identifiable {
        let target: BlockedTarget
        let count: Int
        var id: BlockedTarget { target }
    }

    var body: some View {
        let last = interval.end.addingTimeInterval(-1)
        let rows = log.top(from: BlockedAttemptsLog.dayKey(interval.start), through: BlockedAttemptsLog.dayKey(max(interval.start, last)), limit: 5)
            .map { Row(target: $0.target, count: $0.count) }
        let most = Double(rows.first?.count ?? 1)
        SumCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("Most blocked")
                if rows.isEmpty {
                    Text("Nothing blocked in these days.")
                        .font(SumType.body)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 10) {
                        ForEach(rows) { row in
                            HStack(spacing: 8) {
                                Image(systemName: row.target.isSite ? "globe" : "app")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 14)
                                Text(Self.name(row.target))
                                    .font(SumType.body)
                                    .lineLimit(1)
                                    .frame(width: 130, alignment: .leading)
                                GeometryReader { geo in
                                    Capsule(style: .continuous)
                                        .fill(Color.primary.opacity(0.22))
                                        .frame(width: max(4, geo.size.width * Double(row.count) / most), height: 6)
                                        .frame(maxHeight: .infinity, alignment: .center)
                                }
                                .frame(height: 14)
                                Text("\(row.count)")
                                    .font(SumType.numeric)
                                    .frame(minWidth: 28, alignment: .trailing)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }

    /// An app's name rather than its bundle ID, where this Mac knows the app.
    private static func name(_ target: BlockedTarget) -> String {
        #if os(macOS)
        if case .app(let entry) = target { return Blocker.displayName(entry) }
        #endif
        return target.name
    }
}

// MARK: - Trends analysis

/// How the 7-day average moved over the last 3, 7, 14, 30 and 90 days of the window.
private struct MetricTrendsAnalysis: View {
    let series: MetricSeries
    let endIndex: Int?

    var body: some View {
        let metric = series.metric
        SumCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("Trends analysis")
                if let endIndex {
                    VStack(spacing: 4) {
                        ForEach(series.changes(endingAt: endIndex)) { change in
                            row(change, metric: metric, endIndex: endIndex)
                        }
                    }
                } else {
                    Text("No days here.").font(SumType.body).foregroundStyle(.secondary)
                }
                Text("Based on 7-day rolling averages.")
                    .font(SumType.caption)
                    .foregroundStyle(SumTheme.faint)
            }
        }
    }

    private func row(_ change: MetricChange, metric: DailyMetric, endIndex: Int) -> some View {
        HStack(spacing: 12) {
            Text("\(change.days)-day")
                .font(SumType.body)
                .frame(width: 56, alignment: .leading)
            Sparkline(values: change.averages, dotColor: change.tone.markColor, lineWidth: 1.4)
                .frame(height: 22)
            HStack(spacing: 4) {
                if let delta = change.delta {
                    Image(systemName: abs(delta) < metric.unit.flatThreshold ? "arrow.right" : (delta > 0 ? "arrow.up.right" : "arrow.down.right"))
                        .font(.system(size: 10, weight: .bold))
                    Text(abs(delta) < metric.unit.flatThreshold ? "No change" : metric.unit.formatChange(delta))
                        .font(SumType.caption.weight(.semibold).monospacedDigit())
                } else {
                    Text("Not enough data")
                        .font(SumType.caption)
                }
            }
            .foregroundStyle(change.delta == nil || change.tone == .neutral ? Color.secondary : change.tone.color)
            .frame(width: 104, alignment: .trailing)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .hoverTip { tip(change, metric: metric, endIndex: endIndex) }
    }

    private func tip(_ change: MetricChange, metric: DailyMetric, endIndex: Int) -> some View {
        let from = endIndex - change.days
        return VStack(alignment: .leading, spacing: 4) {
            Text("7-day average over \(change.days) days").font(SumType.caption.weight(.semibold))
            if from >= 0, let then = series.rolling[from] {
                TooltipRow(label: series.days[from].formatted(.dateTime.day().month(.abbreviated)), value: metric.unit.format(then))
            }
            if let now = series.rolling[endIndex] {
                TooltipRow(label: series.days[endIndex].formatted(.dateTime.day().month(.abbreviated)), value: metric.unit.format(now))
            }
            if change.delta == nil {
                Text("Needs \(change.days + 1) days of history.").foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 180, alignment: .leading)
    }
}

// MARK: - About

/// What the metric measures and how to read it, in plain words: written per metric in SumCore
/// (`DailyMetric.explanation(goalHours:)`), reflecting the user's current daily focus goal.
private struct MetricAbout: View {
    let metric: DailyMetric.ID
    private var goalStore: FocusGoalStore { FocusGoalStore.shared }

    var body: some View {
        let about = DailyMetric.named(metric).explanation(goalHours: goalStore.goals.current.hours)
        SumCard(padding: 18) {
            VStack(alignment: .leading, spacing: 18) {
                SectionEyebrow("About this metric")
                AboutColumns {
                    measures(about)
                    reading(about)
                }
                Rectangle()
                    .fill(SumTheme.hairline)
                    .frame(height: 1)
                AboutColumns(rowSpacing: 12) {
                    ForEach(about.background) { line in
                        AboutRow(label: line.label, text: line.text, small: true)
                    }
                }
            }
        }
    }

    /// How the day's value is worked out, which devices count, the thresholds, and what no data means.
    private func measures(_ about: MetricExplanation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What it measures")
                .font(SumType.headline)
            Text(about.measures)
                .font(SumType.body)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(about.details) { line in
                AboutRow(label: line.label, text: line.text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Which way is better, what each status and trend means, the zones, and the grey building status.
    private func reading(_ about: MetricExplanation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How to read it")
                .font(SumType.headline)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: Self.symbol(for: about.direction))
                        .font(.system(size: 10, weight: .bold))
                    Text(about.directionTitle)
                        .font(SumType.body.weight(.medium))
                }
                Text(about.directionReason)
                    .font(SumType.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            ForEach(about.statuses + about.trends) { line in
                AboutRow(label: line.label, text: line.text, dot: line.tone?.markColor)
            }
            if !about.zones.isEmpty {
                Text("Zones")
                    .font(SumType.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                ForEach(about.zones) { item in
                    AboutRow(label: item.zone.name, detail: item.range, text: item.text, dot: item.zone.color)
                }
            }
            AboutRow(label: about.building.label, text: about.building.text, dot: MetricTone.neutral.markColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func symbol(for direction: MetricDirection) -> String {
        switch direction {
        case .higherIsBetter: return "arrow.up"
        case .lowerIsBetter: return "arrow.down"
        case .neutral: return "arrow.up.arrow.down"
        }
    }
}

/// A label, with a status dot when it names one, and its text under it.
private struct AboutRow: View {
    let label: String
    var detail: String?
    let text: String
    var dot: Color?
    /// The quieter footer size.
    var small = false

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 2 : 3) {
            HStack(spacing: 6) {
                if let dot {
                    Circle().fill(dot).frame(width: 6, height: 6)
                }
                Text(label)
                    .font(small ? SumType.caption.weight(.semibold) : SumType.body.weight(.medium))
                    .foregroundStyle(small ? HierarchicalShapeStyle.secondary : .primary)
                if let detail {
                    Text(detail)
                        .font(SumType.caption.monospacedDigit())
                        .foregroundStyle(SumTheme.faint)
                }
            }
            Text(text)
                .font(small ? SumType.caption : SumType.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, dot == nil ? 0 : 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Its views side by side in equal columns when each gets at least `minimumColumn`, else one above the other.
private struct AboutColumns: Layout {
    var minimumColumn: CGFloat = 280
    var spacing: CGFloat = 32
    var rowSpacing: CGFloat = 20

    private func columnWidth(_ width: CGFloat, count: Int) -> CGFloat? {
        guard count > 1 else { return width }
        let column = (width - spacing * CGFloat(count - 1)) / CGFloat(count)
        return column >= minimumColumn ? column : nil
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimumColumn * 2 + spacing
        if let column = columnWidth(width, count: subviews.count) {
            let height = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)).height }.max() ?? 0
            return CGSize(width: width, height: height)
        }
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        return CGSize(width: width, height: heights.reduce(0, +) + rowSpacing * CGFloat(max(0, subviews.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if let column = columnWidth(bounds.width, count: subviews.count) {
            for (index, subview) in subviews.enumerated() {
                let x = bounds.minX + CGFloat(index) * (column + spacing)
                subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: column, height: nil))
            }
            return
        }
        var y = bounds.minY
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: nil))
            y += size.height + rowSpacing
        }
    }
}

// MARK: - Custom range

/// Two dates and Apply, inside the history and before today.
private struct CustomRangePicker: View {
    let firstDay: Date
    let now: Date
    let apply: (Date, Date) -> Void
    @State private var from: Date
    @State private var to: Date

    init(initial: DateInterval, firstDay: Date, now: Date, apply: @escaping (Date, Date) -> Void) {
        self.firstDay = firstDay
        self.now = now
        self.apply = apply
        let last = min(now, initial.end.addingTimeInterval(-1))
        _to = State(initialValue: max(firstDay, last))
        _from = State(initialValue: min(max(firstDay, initial.start), max(firstDay, last)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionEyebrow("Custom range")
            DatePicker("From", selection: $from, in: min(firstDay, to)...to, displayedComponents: .date)
            DatePicker("To", selection: $to, in: from...max(from, now), displayedComponents: .date)
            HStack {
                Spacer()
                Button {
                    apply(from, to)
                } label: {
                    Text("Apply")
                        .font(SumType.headline)
                        .foregroundStyle(SumTheme.canvasBackground)
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(Capsule(style: .continuous).fill(Color.primary))
                }
                .buttonStyle(.sumPress)
            }
        }
        .font(SumType.body)
        .padding(16)
        .frame(width: 260)
    }
}

// MARK: - Flow layout

/// Lays its views out in rows, wrapping when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    /// Between rows; as between items when nil.
    var lineSpacing: CGFloat?
    private var rowGap: CGFloat { lineSpacing ?? spacing }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + rowGap * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = fitted(subviews[index], width: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + rowGap
        }
    }

    /// One too long for a row of its own is cut to it.
    private func fitted(_ view: LayoutSubview, width: CGFloat) -> CGSize {
        let size = view.sizeThatFits(.unspecified)
        return size.width <= width ? size : view.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = fitted(subviews[index], width: width)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
