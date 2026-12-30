import Charts
import SwiftUI
import SumCore

/// Where a period's time went: when, on what, on which device, in focus sessions, and the best of it.
struct AnalyticsSections: View {
    let insights: AnalyticsInsights
    @Binding var barSize: AnalyticsBarSize
    /// All devices: the over-time chart splits by device; one device: by kind.
    let showsDevices: Bool

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 16) {
            HeatmapCard(insights: insights)
            AppsCard(insights: insights)
            CategoriesCard(insights: insights)
            OverTimeCard(insights: insights, barSize: $barSize, byDevice: showsDevices)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                FocusSessionsCard(insights: insights)
                RecordsCard(insights: insights)
            }
        }
    }
}

/// "+12% vs before" in the colour of the change, for a tooltip.
private func comparisonRow(_ previous: TimeInterval, change: Double?, kind: CategoryKind = .neutral) -> some View {
    HStack(spacing: 6) {
        Text("Before").foregroundStyle(.secondary)
        Spacer(minLength: 12)
        Text(previous > 0 ? DurationFormatting.compact(previous) : "–")
            .font(SumType.caption.weight(.semibold).monospacedDigit())
        Text(changeText(change))
            .font(SumType.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(changeColor(change, kind: kind))
    }
}

private func percent(_ share: Double) -> String {
    share > 0 && share < 0.01 ? "<1%" : "\(Int((share * 100).rounded()))%"
}

/// Weekday numbers (1 = Sunday) in the order the calendar's weeks run.
private func orderedWeekdays(_ calendar: Calendar = .current) -> [Int] {
    (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
}

// MARK: - When you work

/// Hours across, weekdays down: the average time in each hour of each weekday in the period.
private struct HeatmapCard: View {
    let insights: AnalyticsInsights
    @AppStorage("analyticsHeatMetric") private var metricRaw = HeatMetric.focus.rawValue
    @State private var hovered: Int?

    private var metric: Binding<HeatMetric> {
        Binding { HeatMetric(rawValue: metricRaw) ?? .focus } set: { metricRaw = $0.rawValue }
    }

    private let labelWidth: CGFloat = 30
    private let gap: CGFloat = 3
    private let rowHeight: CGFloat = 18

    private func value(_ cell: AnalyticsInsights.HeatCell) -> TimeInterval {
        switch metric.wrappedValue {
        case .focus: return cell.focus
        case .distraction: return cell.distraction
        case .all: return cell.total
        }
    }

    /// Per occurrence of the weekday in the period, so a month with five Mondays doesn't favour them.
    private func average(_ cell: AnalyticsInsights.HeatCell) -> TimeInterval {
        value(cell) / Double(max(1, insights.weekdayCounts[cell.weekday - 1]))
    }

    private var color: Color {
        switch metric.wrappedValue {
        case .focus: return CategoryKind.work.tintColor
        case .distraction: return CategoryKind.distraction.tintColor
        case .all: return Color.primary
        }
    }

    var body: some View {
        let weekdays = orderedWeekdays()
        let averages = insights.heatmap.map(average)
        let peak = averages.max() ?? 0
        let busiest = peak > 0 ? averages.firstIndex(of: peak) : nil
        SumCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    SectionEyebrow("When you work")
                    CapsulePicker(options: HeatMetric.allCases, selection: metric, title: \.title)
                }
                grid(weekdays: weekdays, averages: averages, peak: peak)
                HStack(spacing: 6) {
                    Text("Less").foregroundStyle(SumTheme.faint)
                    ForEach([0.0, 0.25, 0.5, 0.75, 1], id: \.self) { level in
                        RoundedRectangle.sum(3)
                            .fill(level == 0 ? SumTheme.subtleFill : color.opacity(opacity(level)))
                            .frame(width: 12, height: 10)
                    }
                    Text("More").foregroundStyle(SumTheme.faint)
                    Spacer(minLength: 8)
                    if let busiest {
                        let cell = insights.heatmap[busiest]
                        Text("Busiest: \(weekdayName(cell.weekday, style: .abbreviated)) \(hourRange(cell.hour))")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .font(SumType.caption)
            }
        }
    }

    private func opacity(_ fraction: Double) -> Double {
        0.12 + 0.88 * fraction.squareRoot()
    }

    private func grid(weekdays: [Int], averages: [TimeInterval], peak: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Color.clear.frame(width: labelWidth, height: 1)
                GeometryReader { geo in
                    let cell = (geo.size.width - gap * 23) / 24
                    ForEach([0, 6, 12, 18], id: \.self) { hour in
                        Text(hourLabel(hour))
                            .font(SumType.micro)
                            .foregroundStyle(Color.secondary)
                            .fixedSize()
                            .position(x: CGFloat(hour) * (cell + gap) + cell / 2, y: 6)
                    }
                }
                .frame(height: 12)
            }
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: gap) {
                    ForEach(weekdays, id: \.self) { weekday in
                        Text(weekdayName(weekday, style: .abbreviated))
                            .font(SumType.micro)
                            .foregroundStyle(Color.secondary)
                            .frame(width: labelWidth, height: rowHeight, alignment: .leading)
                    }
                }
                GeometryReader { geo in
                    let cellWidth = (geo.size.width - gap * 23) / 24
                    Canvas { context, _ in
                        for (row, weekday) in weekdays.enumerated() {
                            for hour in 0..<24 {
                                let index = (weekday - 1) * 24 + hour
                                let rect = CGRect(x: CGFloat(hour) * (cellWidth + gap), y: CGFloat(row) * (rowHeight + gap), width: cellWidth, height: rowHeight)
                                let path = Path(roundedRect: rect, cornerRadius: min(4, cellWidth / 3), style: .continuous)
                                let average = averages[index]
                                if average > 0, peak > 0 {
                                    context.fill(path, with: .color(color.opacity(opacity(average / peak))))
                                } else {
                                    context.fill(path, with: .color(SumTheme.subtleFill))
                                }
                                if index == hovered {
                                    context.stroke(path, with: .color(Color.primary.opacity(0.7)), lineWidth: 1.5)
                                }
                            }
                        }
                    }
                    .pointerSelection(isShown: hovered != nil, onMove: { point in
                        guard let point else { hovered = nil; return }
                        let hour = Int(point.x / (cellWidth + gap))
                        let row = Int(point.y / (rowHeight + gap))
                        guard (0..<24).contains(hour), weekdays.indices.contains(row) else { hovered = nil; return }
                        let index = (weekdays[row] - 1) * 24 + hour
                        if index != hovered { hovered = index }
                    }) {
                        if let hovered { tip(insights.heatmap[hovered]) }
                    }
                }
                .frame(height: rowHeight * 7 + gap * 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time by weekday and hour")
    }

    private func tip(_ cell: AnalyticsInsights.HeatCell) -> some View {
        let count = insights.weekdayCounts[cell.weekday - 1]
        return TooltipCard {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(weekdayName(cell.weekday, style: .wide)), \(hourRange(cell.hour))")
                    .font(SumType.caption.weight(.semibold))
                TooltipRow(color: color, label: "\(metric.wrappedValue.title), on average", value: DurationFormatting.compact(average(cell)))
                TooltipRow(label: "Focus in all", value: DurationFormatting.compact(cell.focus))
                TooltipRow(label: "Distraction in all", value: DurationFormatting.compact(cell.distraction))
                TooltipRow(label: "Everything in all", value: DurationFormatting.compact(cell.total))
                Text(count == 1 ? "1 \(weekdayName(cell.weekday, style: .wide)) in the period" : "\(count) \(weekdayName(cell.weekday, style: .wide))s in the period")
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 200, alignment: .leading)
        }
    }

    private func weekdayName(_ weekday: Int, style: Date.FormatStyle.Symbol.Weekday) -> String {
        let calendar = Calendar.current
        let symbols = style == .wide ? calendar.weekdaySymbols : calendar.shortWeekdaySymbols
        return symbols[(weekday - 1) % 7]
    }

    private func hourLabel(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date(timeIntervalSinceReferenceDate: 0)) ?? Date()
        return date.formatted(.dateTime.hour())
    }

    private func hourRange(_ hour: Int) -> String {
        let base = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date(timeIntervalSinceReferenceDate: 0)) ?? Date()
        let end = base.addingTimeInterval(3600)
        return "\(base.formatted(date: .omitted, time: .shortened))–\(end.formatted(date: .omitted, time: .shortened))"
    }
}

// MARK: - Top apps and sites

private enum AppSort: String {
    case name, time, sessions, average, change
}

/// Every app and site in the period, sortable, searchable, the top 25 first.
private struct AppsCard: View {
    let insights: AnalyticsInsights
    @State private var sort = AppSort.time
    @State private var ascending = false
    @State private var search = ""
    @State private var visibleCount = Self.pageSize
    @State private var widthBand: WidthBand = .wide

    private enum WidthBand: Equatable {
        case tiny, narrow, compact, medium, wide

        init(width: CGFloat) {
            if width >= 560 { self = .wide }
            else if width >= 420 { self = .medium }
            else if width >= 400 { self = .compact }
            else if width >= 300 { self = .narrow }
            else { self = .tiny }
        }
    }

    private static let pageSize = 25
    private static let pageStep = 30

    /// Columns that fit: everything when wide, then time, share and change, then time and change.
    private var columns: Set<AppSort> {
        switch widthBand {
        case .wide: [.time, .sessions, .average, .change]
        case .medium, .compact, .narrow: [.time, .change]
        case .tiny: [.time]
        }
    }

    private var showsShare: Bool { widthBand == .wide || widthBand == .medium }

    private var rows: [AnalyticsInsights.App] {
        let query = search.trimmingCharacters(in: .whitespaces)
        var apps = query.isEmpty ? insights.apps : insights.apps.filter {
            $0.name.localizedStandardContains(query)
                || ($0.domain?.localizedStandardContains(query) ?? false)
                || $0.category.name.localizedStandardContains(query)
        }
        let order: (AnalyticsInsights.App, AnalyticsInsights.App) -> Bool
        switch sort {
        case .name: order = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .time: order = { $0.duration < $1.duration }
        case .sessions: order = { $0.sessions < $1.sessions }
        case .average: order = { $0.averageSession < $1.averageSession }
        case .change: order = { ($0.change ?? .infinity) < ($1.change ?? .infinity) }
        }
        apps.sort { ascending ? order($0, $1) : order($1, $0) }
        return apps
    }

    var body: some View {
        let rows = rows
        let shown = Array(rows.prefix(visibleCount))
        let remaining = rows.count - shown.count
        SumCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    SectionEyebrow("Top apps and sites", trailing: "\(insights.apps.count)")
                    searchField
                }
                header
                if shown.isEmpty {
                    Text(search.isEmpty ? "Nothing here." : "Nothing matches “\(search)”.")
                        .font(SumType.body)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { app in
                            AppRow(app: app, columns: columns, showsShare: showsShare, comparison: insights.query.comparison)
                        }
                    }
                }
                if rows.count > Self.pageSize {
                    HStack(spacing: 8) {
                        if remaining > 0 {
                            Button {
                                withAnimation(SumMotion.smooth) { visibleCount += Self.pageStep }
                            } label: {
                                Text("Show more (\(remaining))")
                                    .font(SumType.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .background(Capsule(style: .continuous).fill(SumTheme.subtleFill))
                                    .contentShape(Capsule(style: .continuous))
                            }
                            .buttonStyle(.sumPress)
                        }
                        if visibleCount > Self.pageSize {
                            Button {
                                withAnimation(SumMotion.smooth) { visibleCount = Self.pageSize }
                            } label: {
                                Text("Show top \(Self.pageSize)")
                                    .font(SumType.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .background(Capsule(style: .continuous).fill(SumTheme.subtleFill))
                                    .contentShape(Capsule(style: .continuous))
                            }
                            .buttonStyle(.sumPress)
                        }
                    }
                }
            }
        }
        .onChange(of: search) { visibleCount = Self.pageSize }
        .onChange(of: sort) { visibleCount = Self.pageSize }
        .onChange(of: ascending) { visibleCount = Self.pageSize }
        .onGeometryChange(for: WidthBand.self) { WidthBand(width: $0.size.width) } action: { widthBand = $0 }
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("Search", text: $search)
                .textFieldStyle(.plain)
                .font(SumType.caption)
                .frame(width: (widthBand == .wide || widthBand == .medium || widthBand == .compact) ? 140 : 96)
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(SumTheme.faint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(Capsule(style: .continuous).fill(SumTheme.subtleFill))
    }

    private var header: some View {
        HStack(spacing: 8) {
            sortButton(.name, title: "Name", alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if columns.contains(.time) { sortButton(.time, title: "Time").frame(width: AppRow.timeWidth, alignment: .trailing) }
            if showsShare {
                Text("Share")
                    .frame(width: AppRow.shareWidth, alignment: .trailing)
                    .foregroundStyle(SumTheme.faint)
            }
            if columns.contains(.sessions) { sortButton(.sessions, title: "Sessions").frame(width: AppRow.sessionsWidth, alignment: .trailing) }
            if columns.contains(.average) { sortButton(.average, title: "Avg.").frame(width: AppRow.averageWidth, alignment: .trailing) }
            if columns.contains(.change) { sortButton(.change, title: "Change").frame(width: AppRow.changeWidth, alignment: .trailing) }
        }
        .font(SumType.micro)
        .textCase(.uppercase)
        .padding(.horizontal, 8)
    }

    private func sortButton(_ key: AppSort, title: String, alignment: HorizontalAlignment = .trailing) -> some View {
        let on = sort == key
        return Button {
            withAnimation(SumMotion.snappy) {
                if on {
                    ascending.toggle()
                } else {
                    sort = key
                    ascending = key == .name
                }
            }
        } label: {
            HStack(spacing: 2) {
                Text(title)
                if on {
                    Image(systemName: ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 7, weight: .bold))
                }
            }
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Sort by \(title.lowercased())")
    }
}

private struct AppRow: View {
    let app: AnalyticsInsights.App
    let columns: Set<AppSort>
    let showsShare: Bool
    let comparison: DateInterval

    static let timeWidth: CGFloat = 62
    static let shareWidth: CGFloat = 44
    static let sessionsWidth: CGFloat = 58
    static let averageWidth: CGFloat = 54
    static let changeWidth: CGFloat = 54

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 9) {
                ActivityIconView(
                    appName: app.name,
                    bundleID: app.bundleID,
                    domain: app.domain,
                    isWebsite: app.isWebsite,
                    fallbackSymbol: app.category.symbol,
                    size: 20
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name)
                        .font(SumType.body.weight(.medium))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color(hex: app.category.colorHex))
                            .frame(width: 6, height: 6)
                        Text("\(app.category.name) · \(app.category.kind.displayName)")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if columns.contains(.time) {
                Text(DurationFormatting.compact(app.duration))
                    .font(SumType.numeric)
                    .frame(width: Self.timeWidth, alignment: .trailing)
            }
            if showsShare {
                Text(percent(app.share))
                    .font(SumType.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: Self.shareWidth, alignment: .trailing)
            }
            if columns.contains(.sessions) {
                Text("\(app.sessions)")
                    .font(SumType.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: Self.sessionsWidth, alignment: .trailing)
            }
            if columns.contains(.average) {
                Text(DurationFormatting.compact(app.averageSession))
                    .font(SumType.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: Self.averageWidth, alignment: .trailing)
            }
            if columns.contains(.change) {
                Text(changeText(app.change))
                    .font(SumType.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(changeColor(app.change, kind: app.category.kind))
                    .frame(width: Self.changeWidth, alignment: .trailing)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .hoverTip { tip }
        .accessibilityElement(children: .combine)
    }

    private var tip: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(app.name).font(SumType.caption.weight(.semibold))
            if let domain = app.domain, app.isWebsite, domain.lowercased() != app.name.lowercased() {
                Text(domain).foregroundStyle(.secondary)
            }
            TooltipRow(color: Color(hex: app.category.colorHex), label: app.category.name, value: DurationFormatting.compact(app.duration))
            TooltipRow(label: "Share", value: percent(app.share))
            TooltipRow(label: "Sessions", value: "\(app.sessions)")
            TooltipRow(label: "Average session", value: DurationFormatting.compact(app.averageSession))
            ForEach(app.deviceKinds, id: \.self) { kind in
                TooltipRow(color: kind.tintColor, label: kind.displayName, value: DurationFormatting.compact(app.byDevice[kind] ?? 0))
            }
            comparisonRow(app.previousDuration, change: app.change, kind: app.category.kind)
        }
        .frame(minWidth: 200, alignment: .leading)
    }
}

// MARK: - Categories

/// Categories ranked by time, each with its share and change.
private struct CategoriesCard: View {
    let insights: AnalyticsInsights
    @State private var visibleCount = Self.pageSize

    private static let pageSize = 10
    private static let pageStep = 20

    var body: some View {
        let categories = insights.categories.filter { $0.duration > 0 }
        let top = categories.first?.duration ?? 1
        let shown = Array(categories.prefix(visibleCount))
        let remaining = categories.count - shown.count
        SumCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("Categories", trailing: "\(categories.count)")
                LazyVStack(spacing: 10) {
                    ForEach(shown) { item in
                        row(item, top: top)
                    }
                }
                if categories.count > Self.pageSize {
                    HStack(spacing: 8) {
                        if remaining > 0 {
                            Button {
                                withAnimation(SumMotion.smooth) { visibleCount += Self.pageStep }
                            } label: {
                                Text("Show more (\(remaining))")
                                    .font(SumType.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .background(Capsule(style: .continuous).fill(SumTheme.subtleFill))
                                    .contentShape(Capsule(style: .continuous))
                            }
                            .buttonStyle(.sumPress)
                        }
                        if visibleCount > Self.pageSize {
                            Button {
                                withAnimation(SumMotion.smooth) { visibleCount = Self.pageSize }
                            } label: {
                                Text("Show top \(Self.pageSize)")
                                    .font(SumType.caption.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .background(Capsule(style: .continuous).fill(SumTheme.subtleFill))
                                    .contentShape(Capsule(style: .continuous))
                            }
                            .buttonStyle(.sumPress)
                        }
                    }
                }
            }
        }
    }

    private func row(_ item: AnalyticsInsights.Category, top: TimeInterval) -> some View {
        let color = Color(hex: item.category.colorHex)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: item.category.symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 14)
                Text(item.category.name)
                    .font(SumType.body.weight(.medium))
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(item.category.kind.displayName)
                    .font(SumType.caption)
                    .foregroundStyle(SumTheme.faint)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(DurationFormatting.compact(item.duration))
                    .font(SumType.numeric)
                Text(percent(item.share))
                    .font(SumType.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
                Text(changeText(item.change))
                    .font(SumType.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(changeColor(item.change, kind: item.category.kind))
                    .frame(width: 46, alignment: .trailing)
            }
            GeometryReader { geo in
                Capsule(style: .continuous)
                    .fill(SumTheme.subtleFill)
                    .overlay(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(color)
                            .frame(width: max(4, geo.size.width * item.duration / max(1, top)))
                    }
            }
            .frame(height: 6)
        }
        .contentShape(Rectangle())
        .hoverTip {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.category.name).font(SumType.caption.weight(.semibold))
                TooltipRow(color: color, label: item.category.kind.displayName, value: DurationFormatting.compact(item.duration))
                TooltipRow(label: "Share", value: percent(item.share))
                TooltipRow(label: "Sessions", value: "\(item.sessions)")
                ForEach(DeviceKind.allCases.filter { (item.byDevice[$0] ?? 0) > 0 }, id: \.self) { kind in
                    TooltipRow(color: kind.tintColor, label: kind.displayName, value: DurationFormatting.compact(item.byDevice[kind] ?? 0))
                }
                comparisonRow(item.previousDuration, change: item.change, kind: item.category.kind)
            }
            .frame(minWidth: 200, alignment: .leading)
        }
    }
}

// MARK: - Over time

/// Time in each bar of the period, split by device (all devices) or by kind (one device). The bar size
/// picks hours, days, weeks, months or years whatever the period.
private struct OverTimeCard: View {
    let insights: AnalyticsInsights
    @Binding var barSize: AnalyticsBarSize
    let byDevice: Bool
    @State private var selected: Date?

    private struct Key: Hashable, Identifiable {
        let id: String
        let name: String
        let color: Color
    }

    private struct Segment: Identifiable {
        let date: Date
        let key: Key
        let duration: TimeInterval
        let start: Double
        let end: Double
        var id: String { "\(date.timeIntervalSinceReferenceDate)|\(key.id)" }
    }

    private var keys: [Key] {
        if byDevice {
            return insights.devices.filter { $0.duration > 0 }.map { Key(id: $0.kind.rawValue, name: $0.kind.displayName, color: $0.kind.tintColor) }
        }
        return insights.query.kinds.kinds.filter { insights.current.duration($0) > 0 }.map { Key(id: $0.rawValue, name: $0.displayName, color: $0.tintColor) }
    }

    private func duration(_ bucket: AnalyticsInsights.Bucket, _ key: Key) -> TimeInterval {
        if byDevice {
            return DeviceKind(rawValue: key.id).flatMap { bucket.byDevice[$0] } ?? 0
        }
        return CategoryKind(rawValue: key.id).map { bucket.measures.duration($0) } ?? 0
    }

    var body: some View {
        let keys = keys
        let buckets = insights.buckets
        let unit = insights.query.unit
        SumCard {
            VStack(alignment: .leading, spacing: 14) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        SectionEyebrow(byDevice ? "Devices" : "Time by kind")
                        sizePicker
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        SectionEyebrow(byDevice ? "Devices" : "Time by kind")
                        sizePicker
                    }
                }
                chart(keys: keys, buckets: buckets, unit: unit)
                if byDevice {
                    deviceTotals
                }
            }
        }
    }

    private var sizePicker: some View {
        CapsulePicker(
            options: AnalyticsBarSize.allCases,
            selection: $barSize,
            title: { size in size == .auto ? "Auto" : size.title },
            isEnabled: { $0.isAvailable(for: insights.query.interval) }
        )
        .help("Bar size")
    }

    private func segments(keys: [Key], buckets: [AnalyticsInsights.Bucket]) -> [Segment] {
        var result: [Segment] = []
        for bucket in buckets {
            var base = 0.0
            for key in keys {
                let time = duration(bucket, key)
                guard time > 0 else { continue }
                result.append(Segment(date: bucket.start, key: key, duration: time, start: base, end: base + time))
                base += time
            }
        }
        return result
    }

    private func chart(keys: [Key], buckets: [AnalyticsInsights.Bucket], unit: AnalyticsTimeUnit) -> some View {
        let totals = buckets.map { bucket in keys.reduce(0) { $0 + duration(bucket, $1) } }
        let step = StackedBars.step(for: totals.max() ?? 0)
        let style = StackedBars.style(count: buckets.count)
        let highlighted = buckets.contains { $0.start == selected } ? selected : nil
        let bucket = buckets.first { $0.start == highlighted }
        return Chart {
            ForEach(segments(keys: keys, buckets: buckets)) { segment in
                BarMark(
                    x: .value("Time", segment.date, unit: unit.component),
                    yStart: .value("From", segment.start),
                    yEnd: .value("To", segment.end),
                    width: .ratio(style.width)
                )
                .foregroundStyle(segment.key.color)
                .opacity(highlighted == nil || highlighted == segment.date ? 1 : 0.35)
                .accessibilityLabel(segment.key.name)
                .accessibilityValue(DurationFormatting.compact(segment.duration))
            }
            // One rounded bar per slot cuts the bands: only the ends of a stack are round.
            .mask {
                ForEach(Array(zip(buckets, totals)), id: \.0.start) { bucket, total in
                    BarMark(
                        x: .value("Time", bucket.start, unit: unit.component),
                        yStart: .value("From", 0.0),
                        yEnd: .value("To", total),
                        width: .ratio(style.width)
                    )
                    .cornerRadius(style.radius, style: .continuous)
                }
            }
        }
        .chartXScale(domain: (buckets.first?.start ?? Date())...(buckets.last?.end ?? Date().addingTimeInterval(3600)))
        .chartYScale(domain: 0...(step * 2))
        .chartXAxis {
            // About six labels, each under its bar.
            AxisMarks(values: .stride(by: unit.component, count: max(1, Int((Double(buckets.count) / 6).rounded(.up))))) { _ in
                AxisValueLabel(format: xFormat(unit: unit, count: buckets.count), centered: true)
                    .font(SumType.micro)
                    .foregroundStyle(Color.secondary)
            }
        }
        .chartYAxis {
            AxisMarks(values: [0, step, step * 2]) { value in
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
                let plot = proxy.plotFrame.map { geo[$0] } ?? CGRect(origin: .zero, size: geo.size)
                Rectangle()
                    .fill(.clear)
                    .pointerSelection(isShown: bucket != nil, onMove: { point in
                        guard let point, let date: Date = proxy.value(atX: point.x - plot.minX) else { selected = nil; return }
                        let hit = buckets.first { $0.start <= date && date < $0.end }?.start
                        if hit != selected { selected = hit }
                    }) {
                        if let bucket { tip(bucket, keys: keys, unit: unit) }
                    }
            }
        }
        .frame(height: 180)
    }

    private func xFormat(unit: AnalyticsTimeUnit, count: Int) -> Date.FormatStyle {
        switch unit {
        case .hour: return .dateTime.hour()
        case .day: return count <= 7 ? .dateTime.weekday(.abbreviated) : .dateTime.day().month(.abbreviated)
        case .week: return .dateTime.day().month(.abbreviated)
        case .month: return count <= 12 ? .dateTime.month(.abbreviated) : .dateTime.month(.abbreviated).year(.twoDigits)
        case .year: return .dateTime.year()
        }
    }

    private func title(_ bucket: AnalyticsInsights.Bucket, unit: AnalyticsTimeUnit) -> String {
        let interval = bucket.interval
        switch unit {
        case .hour:
            return "\(interval.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))), \(interval.start.formatted(date: .omitted, time: .shortened))–\(interval.end.formatted(date: .omitted, time: .shortened))"
        case .day:
            return interval.start.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        case .week, .month, .year:
            let last = interval.end.addingTimeInterval(-1)
            return "\(interval.start.formatted(.dateTime.day().month(.abbreviated))) – \(last.formatted(.dateTime.day().month(.abbreviated).year()))"
        }
    }

    private func tip(_ bucket: AnalyticsInsights.Bucket, keys: [Key], unit: AnalyticsTimeUnit) -> some View {
        let total = keys.reduce(0) { $0 + duration(bucket, $1) }
        return TooltipCard {
            VStack(alignment: .leading, spacing: 4) {
                Text(title(bucket, unit: unit)).font(SumType.caption.weight(.semibold))
                ForEach(keys) { key in
                    let time = duration(bucket, key)
                    if time > 0 {
                        TooltipRow(color: key.color, label: "\(key.name) · \(percent(time / max(1, total)))", value: DurationFormatting.compact(time))
                    }
                }
                Divider().padding(.vertical, 2)
                TooltipRow(label: "Total", value: DurationFormatting.compact(total))
                if bucket.isPartial {
                    Text(bucket.interval.end > insights.query.now ? "So far" : "Part of the period").foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 190, alignment: .leading)
        }
    }

    /// Each device's time, share and change, with the names of the devices behind it.
    private var deviceTotals: some View {
        VStack(spacing: 8) {
            ForEach(insights.devices.filter { $0.duration > 0 || $0.previousDuration > 0 }) { device in
                HStack(spacing: 8) {
                    Image(systemName: device.kind.symbolName)
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 16)
                    Circle().fill(device.kind.tintColor).frame(width: 7, height: 7)
                    Text(device.kind.displayName).font(SumType.body.weight(.medium))
                    Text(device.names.joined(separator: ", "))
                        .font(SumType.caption)
                        .foregroundStyle(SumTheme.faint)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(DurationFormatting.compact(device.duration)).font(SumType.numeric)
                    Text(percent(device.share))
                        .font(SumType.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                    Text(changeText(device.change))
                        .font(SumType.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 46, alignment: .trailing)
                }
                .contentShape(Rectangle())
                .hoverTip {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(device.kind.displayName).font(SumType.caption.weight(.semibold))
                        TooltipRow(color: device.kind.tintColor, label: "Time", value: DurationFormatting.compact(device.duration))
                        TooltipRow(color: CategoryKind.work.tintColor, label: "Focus", value: DurationFormatting.compact(device.focus))
                        TooltipRow(label: "Share", value: percent(device.share))
                        comparisonRow(device.previousDuration, change: device.change)
                    }
                    .frame(minWidth: 190, alignment: .leading)
                }
            }
        }
    }
}

// MARK: - Focus sessions

/// Focus timer sessions in the period: how many, how long, and on which weekdays.
private struct FocusSessionsCard: View {
    let insights: AnalyticsInsights

    var body: some View {
        let sessions = insights.sessions
        let previous = insights.previousSessions
        SumCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionEyebrow("Focus sessions", trailing: previous.count > 0 ? "\(previous.count) before" : nil)
                if sessions.count == 0 {
                    Text("No focus sessions in this period. Start one with the timer.")
                        .font(SumType.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                        GridRow {
                            stat("Sessions", "\(sessions.count)")
                            stat("Total", DurationFormatting.compact(sessions.total))
                        }
                        GridRow {
                            stat("Average", DurationFormatting.compact(sessions.average))
                            stat("Longest", sessions.longest.map { DurationFormatting.compact($0.duration) } ?? "–", detail: sessions.longest?.start.formatted(.dateTime.day().month(.abbreviated)))
                        }
                    }
                    weekdays(sessions)
                }
            }
        }
    }

    private func stat(_ title: String, _ value: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(SumType.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value).font(SumType.title.monospacedDigit())
                if let detail {
                    Text(detail).font(SumType.caption).foregroundStyle(SumTheme.faint)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func weekdays(_ sessions: AnalyticsInsights.FocusSessions) -> some View {
        let order = orderedWeekdays()
        let top = sessions.totalByWeekday.max() ?? 0
        let symbols = Calendar.current.veryShortWeekdaySymbols
        let names = Calendar.current.weekdaySymbols
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(order, id: \.self) { weekday in
                let total = sessions.totalByWeekday[weekday - 1]
                let count = sessions.countByWeekday[weekday - 1]
                VStack(spacing: 4) {
                    RoundedRectangle.sum(4)
                        .fill(total > 0 ? CategoryKind.work.tintColor : SumTheme.subtleFill)
                        .frame(maxWidth: 22)
                        .frame(height: max(4, 54 * total / max(1, top)))
                    Text(symbols[weekday - 1])
                        .font(SumType.micro)
                        .foregroundStyle(Color.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 70, alignment: .bottom)
                .contentShape(Rectangle())
                .hoverTip {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(names[weekday - 1])s").font(SumType.caption.weight(.semibold))
                        TooltipRow(color: CategoryKind.work.tintColor, label: "Focus timer", value: DurationFormatting.compact(total))
                        TooltipRow(label: "Sessions", value: "\(count)")
                    }
                    .frame(minWidth: 160, alignment: .leading)
                }
            }
        }
    }
}

// MARK: - Records

/// The best of the period: the day with most focus, the longest deep-work block, and streaks of days with enough deep work.
private struct RecordsCard: View {
    let insights: AnalyticsInsights
    @AppStorage("analyticsStreakHours") private var streakHours = 2

    private static let thresholds = [1, 2, 3, 4]

    var body: some View {
        let streaks = insights.streaks(minimumDeepWork: TimeInterval(streakHours) * 3600)
        SumCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("Records")
                VStack(spacing: 2) {
                    if let day = insights.bestDay {
                        record("Best focus day", value: DurationFormatting.compact(day.measures.attention.focus), detail: day.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) {
                            Text(day.start.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(SumType.caption.weight(.semibold))
                            TooltipRow(color: CategoryKind.work.tintColor, label: "Focus", value: DurationFormatting.compact(day.measures.attention.focus))
                            TooltipRow(label: "Deep work", value: DurationFormatting.compact(day.measures.deepWork))
                            TooltipRow(label: "Tracked", value: DurationFormatting.compact(day.measures.tracked))
                            TooltipRow(label: "Focus score", value: day.measures.score.map { "\(Int($0))" } ?? "–")
                        }
                    }
                    if let block = insights.longestBlock {
                        record("Longest deep work", value: DurationFormatting.compact(block.interval.duration), detail: "\(block.appName) · \(block.interval.start.formatted(.dateTime.day().month(.abbreviated)))") {
                            Text("Longest deep-work block").font(SumType.caption.weight(.semibold))
                            TooltipRow(label: block.interval.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)), value: "\(block.interval.start.formatted(date: .omitted, time: .shortened))–\(block.interval.end.formatted(date: .omitted, time: .shortened))")
                            TooltipRow(label: "Mostly in", value: block.appName)
                            TooltipRow(label: "Blocks in the period", value: "\(insights.deepWorkBlocks)")
                        }
                    }
                    streak("Current streak", streaks.current)
                    streak("Longest streak", streaks.longest)
                }
                HStack(spacing: 8) {
                    Text("Streak day: deep work of at least")
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    CapsulePicker(options: Self.thresholds, selection: $streakHours, title: { "\($0)h" })
                }
                if insights.bestDay == nil && insights.longestBlock == nil {
                    Text("No focus time in this period yet.")
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func streak(_ title: String, _ streak: AnalyticsInsights.Streak) -> some View {
        record(title, value: streak.days == 1 ? "1 day" : "\(streak.days) days", detail: streakRange(streak)) {
            Text(title).font(SumType.caption.weight(.semibold))
            Text("Days in a row with at least \(streakHours)h of deep work.").foregroundStyle(.secondary)
            if let range = streakRange(streak) {
                TooltipRow(label: "Days", value: range)
            }
        }
    }

    private func streakRange(_ streak: AnalyticsInsights.Streak) -> String? {
        guard let first = streak.first, let last = streak.last else { return nil }
        if Calendar.current.isDate(first, inSameDayAs: last) { return first.formatted(.dateTime.day().month(.abbreviated)) }
        return "\(first.formatted(.dateTime.day().month(.abbreviated))) – \(last.formatted(.dateTime.day().month(.abbreviated)))"
    }

    private func record<Tip: View>(_ title: String, value: String, detail: String?, @ViewBuilder tip: () -> Tip) -> some View {
        let tip = tip()
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(SumType.body)
                if let detail {
                    Text(detail)
                        .font(SumType.caption)
                        .foregroundStyle(SumTheme.faint)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(value).font(SumType.headline.monospacedDigit())
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .hoverTip {
            VStack(alignment: .leading, spacing: 4) { tip }
                .frame(minWidth: 190, alignment: .leading)
        }
    }
}
