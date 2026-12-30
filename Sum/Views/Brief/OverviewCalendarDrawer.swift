import SwiftUI
import SumCore

/// Metrics available for conditional-colored mini rings in the Bevel-style Overview calendar drawer.
enum OverviewCalendarMetric: String, CaseIterable, Identifiable, Sendable {
    case focusScore
    case focusTime
    case deepWork
    case offTask
    case screenTime

    var id: String { rawValue }

    var metricID: DailyMetric.ID {
        switch self {
        case .focusScore: return .focusScore
        case .focusTime: return .focusTime
        case .deepWork: return .deepWork
        case .offTask: return .offTask
        case .screenTime: return .screenTime
        }
    }

    var title: String {
        switch self {
        case .focusScore: return "Focus Score"
        case .focusTime: return "Focus Time"
        case .deepWork: return "Deep Work"
        case .offTask: return "Off-task"
        case .screenTime: return "Screen Time"
        }
    }

    var shortTitle: String {
        switch self {
        case .focusScore: return "Score"
        case .focusTime: return "Focus"
        case .deepWork: return "Deep"
        case .offTask: return "Off-task"
        case .screenTime: return "Screen"
        }
    }

    var symbol: String {
        switch self {
        case .focusScore: return "gauge.with.dots.needle.67percent"
        case .focusTime: return "target"
        case .deepWork: return "bolt.fill"
        case .offTask: return "sparkles.tv"
        case .screenTime: return "display"
        }
    }
}

/// Precomputed summary for one day cell in the Overview calendar drawer.
struct OverviewCalendarDay: Sendable, Hashable, Identifiable {
    var id: Date { date }
    var date: Date
    var isActive: Bool
    var hasData: Bool
    var isEarly: Bool
    var score: Int?
    var goalSeconds: TimeInterval
    var values: [OverviewCalendarMetric: Double]
    var tones: [OverviewCalendarMetric: MetricTone]

    func value(for metric: OverviewCalendarMetric) -> Double? {
        if metric == .focusScore { return score.map(Double.init) }
        return values[metric]
    }

    /// Ring fill fraction (`0...1`) for the chosen calendar metric.
    func progress(for metric: OverviewCalendarMetric) -> Double {
        guard let value = value(for: metric) else { return 0 }
        switch metric {
        case .focusScore:
            return max(0, min(1, value / 100.0))
        case .focusTime:
            return max(0, min(1, value / max(1800, goalSeconds)))
        case .deepWork:
            return max(0, min(1, value / max(1800, goalSeconds * 0.75)))
        case .offTask:
            return max(0, min(1, value / (3 * 3600)))
        case .screenTime:
            return max(0, min(1, value / (10 * 3600)))
        }
    }

    /// Conditional ring color for the chosen metric.
    func color(for metric: OverviewCalendarMetric) -> Color {
        guard let value = value(for: metric) else { return SumTheme.faint.opacity(0.25) }
        switch metric {
        case .focusScore:
            return SumTheme.scoreColor(value)
        case .screenTime:
            return Color.primary.opacity(0.55)
        default:
            let tone = tones[metric] ?? .neutral
            switch tone {
            case .good: return SumTheme.positive
            case .bad: return SumTheme.negative
            case .neutral: return Color.accentColor
            }
        }
    }

    func formattedValue(for metric: OverviewCalendarMetric) -> String? {
        guard let value = value(for: metric) else { return nil }
        switch metric {
        case .focusScore:
            return "\(Int(value.rounded()))"
        default:
            return DurationFormatting.compact(value)
        }
    }
}

/// Bevel-style expandable month calendar drawer in a Liquid Glass container.
/// Each day displays a conditional-colored mini progress ring reflecting the selected metric.
struct OverviewCalendarDrawer: View {
    let selectedDay: Date
    let categories: [CategoryDescriptor]
    @Binding var metric: OverviewCalendarMetric
    let onSelectDay: (Date) -> Void

    @State private var model = BriefModel.shared
    @State private var displayedMonth: Date
    @Environment(\.horizontalSizeClass) private var sizeClass

    private let outerRadius: CGFloat = 20
    private let outerPadding: CGFloat = 16
    private var innerRadius: CGFloat { SumTheme.innerRadius(outer: outerRadius, inset: outerPadding) }

    init(
        selectedDay: Date,
        categories: [CategoryDescriptor],
        metric: Binding<OverviewCalendarMetric>,
        onSelectDay: @escaping (Date) -> Void
    ) {
        self.selectedDay = selectedDay
        self.categories = categories
        _metric = metric
        self.onSelectDay = onSelectDay
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month], from: selectedDay)
        _displayedMonth = State(initialValue: cal.date(from: comps) ?? cal.startOfDay(for: selectedDay))
    }

    private var calendar: Calendar {
        var cal = Calendar.current
        cal.firstWeekday = 2 // Monday-first grid (matching Sum & Bevel)
        return cal
    }

    private var today: Date { calendar.startOfDay(for: Date()) }

    private var canStepNextMonth: Bool {
        guard let next = calendar.date(byAdding: .month, value: 1, to: displayedMonth) else { return false }
        return next <= today
    }

    private var monthDays: [Date: OverviewCalendarDay] {
        model.calendarMonths[BriefModel.monthKey(displayedMonth)] ?? [:]
    }

    private var isLoadingMonth: Bool {
        model.loadingCalendarMonth == BriefModel.monthKey(displayedMonth) && monthDays.isEmpty
    }

    private var weekdaySymbols: [String] {
        // Mon–Sun short headers matching firstWeekday = 2
        ["M", "T", "W", "T", "F", "S", "S"]
    }

    /// Leading blanks + every calendar day in `displayedMonth`.
    private var gridCells: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: displayedMonth) else { return [] }
        let firstWeekday = calendar.component(.weekday, from: interval.start)
        // Monday (2) -> 0 leading blanks; Sunday (1) -> 6 leading blanks
        let leading = (firstWeekday + 5) % 7
        var cells: [Date?] = Array(repeating: nil, count: leading)
        var cursor = interval.start
        while cursor < interval.end {
            cells.append(cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return cells
    }

    var body: some View {
        Group {
            if #available(iOS 26.0, macOS 26.0, *) {
                GlassEffectContainer(spacing: 12) {
                    drawerContent
                }
            } else {
                drawerContent
            }
        }
        .task(id: BriefModel.monthKey(displayedMonth)) {
            model.loadCalendarMonth(displayedMonth, categories: categories)
        }
        .onChange(of: selectedDay) { _, newDay in
            let comps = calendar.dateComponents([.year, .month], from: newDay)
            if let m = calendar.date(from: comps), !calendar.isDate(m, equalTo: displayedMonth, toGranularity: .month) {
                withAnimation(SumMotion.snappy) { displayedMonth = m }
            }
        }
    }

    private var drawerContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            topBar
            weekdayHeader
            calendarGrid
            legendFooter
        }
        .padding(outerPadding)
        .sumGlassSurface(radius: outerRadius, clear: false, interactive: false)
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                monthStepButton(-1, symbol: "chevron.left", help: "Previous month")
                Text(displayedMonth.formatted(.dateTime.month(.wide).year()))
                    .font(SumType.headline.weight(.semibold))
                    .lineLimit(1)
                    .frame(minWidth: 112)
                    .contentTransition(.opacity)
                monthStepButton(1, symbol: "chevron.right", help: "Next month")
                    .disabled(!canStepNextMonth)
            }

            if isLoadingMonth {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.65)
            }

            Spacer(minLength: 4)

            if !calendar.isDate(selectedDay, inSameDayAs: today) {
                Button("Today") {
                    onSelectDay(today)
                }
                .font(SumType.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .sumGlassCapsule()
                .buttonStyle(.sumPress)
            }

            metricMenu
        }
    }

    private func monthStepButton(_ delta: Int, symbol: String, help: String) -> some View {
        Button {
            if let next = calendar.date(byAdding: .month, value: delta, to: displayedMonth) {
                withAnimation(SumMotion.snappy) { displayedMonth = next }
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 28, height: 28)
                .contentShape(RoundedRectangle.sum(8))
        }
        .buttonStyle(.sumRow)
        .help(help)
    }

    private var metricMenu: some View {
        Menu {
            ForEach(OverviewCalendarMetric.allCases) { option in
                Button {
                    withAnimation(SumMotion.snappy) { metric = option }
                } label: {
                    Label(option.title, systemImage: option == metric ? "checkmark" : option.symbol)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: metric.symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(sizeClass == .compact ? metric.shortTitle : metric.title)
                    .font(SumType.caption.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .sumGlassCapsule()
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .fixedSize()
        #endif
        .help("Color days by metric")
    }

    // MARK: - Grid

    private var weekdayHeader: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, letter in
                Text(letter)
                    .font(SumType.micro.weight(.semibold))
                    .foregroundStyle(SumTheme.faint)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var calendarGrid: some View {
        let cells = gridCells
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 8) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                if let date {
                    dayCell(date)
                } else {
                    Color.clear.frame(height: 44)
                }
            }
        }
    }

    private func dayCell(_ date: Date) -> some View {
        let start = calendar.startOfDay(for: date)
        let summary = monthDays[start]
        let isFuture = start > today
        let isSelected = calendar.isDate(start, inSameDayAs: selectedDay)
        let isToday = calendar.isDate(start, inSameDayAs: today)
        let hasMetricValue = summary?.value(for: metric) != nil
        let progress = summary?.progress(for: metric) ?? 0
        let ringColor = summary?.color(for: metric) ?? SumTheme.faint.opacity(0.25)
        let isInactive = summary.map { !$0.isActive } ?? false
        let ringSize: CGFloat = sizeClass == .compact ? 34 : 36
        let strokeWidth: CGFloat = isSelected ? 3.2 : 2.6

        return Button {
            onSelectDay(start)
        } label: {
            VStack(spacing: 2) {
                ZStack {
                    if isSelected {
                        Circle()
                            .fill(Color.primary.opacity(0.11))
                            .frame(width: ringSize + 4, height: ringSize + 4)
                    }
                    // Base ring track
                    Circle()
                        .stroke(
                            isFuture
                                ? SumTheme.hairline.opacity(0.35)
                                : (hasMetricValue ? ringColor.opacity(isInactive ? 0.14 : 0.22) : SumTheme.hairline),
                            style: StrokeStyle(lineWidth: strokeWidth, dash: isInactive && !isFuture ? [2.5, 2.5] : [])
                        )
                        .frame(width: ringSize, height: ringSize)

                    // Conditional progress arc
                    if !isFuture && hasMetricValue && progress > 0 {
                        Circle()
                            .trim(from: 0, to: max(0.06, progress))
                            .stroke(
                                ringColor.opacity(isInactive ? 0.65 : 1.0),
                                style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: ringSize, height: ringSize)
                    }

                    Text("\(calendar.component(.day, from: start))")
                        .font(.system(size: 12, weight: isSelected || isToday ? .bold : .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(isFuture ? SumTheme.faint.opacity(0.45) : (isSelected ? Color.primary : (isInactive ? .secondary : Color.primary)))
                }
                .frame(height: ringSize + 4)

                // Today indicator dot
                Circle()
                    .fill(isToday ? Color.accentColor : Color.clear)
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.sumPress)
        .disabled(isFuture)
        .help(tooltipText(for: start, summary: summary))
        .accessibilityLabel(accessibilityText(for: start, summary: summary))
    }

    private func tooltipText(for date: Date, summary: OverviewCalendarDay?) -> String {
        let dayName = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        guard let summary, let formatted = summary.formattedValue(for: metric) else {
            return "\(dayName) · No data"
        }
        let status = summary.isActive ? "" : " · Inactive"
        return "\(dayName) · \(metric.shortTitle): \(formatted)\(status)"
    }

    private func accessibilityText(for date: Date, summary: OverviewCalendarDay?) -> String {
        let dayName = date.formatted(date: .complete, time: .omitted)
        guard let summary, let formatted = summary.formattedValue(for: metric) else {
            return "\(dayName), no data"
        }
        return "\(dayName), \(metric.title) \(formatted)\(summary.isActive ? "" : ", inactive day")"
    }

    // MARK: - Legend

    private var legendFooter: some View {
        HStack(spacing: 12) {
            if metric == .focusScore {
                legendDot(color: SumTheme.scoreColor(90), label: "Optimal")
                legendDot(color: SumTheme.scoreColor(62), label: "Normal")
                legendDot(color: SumTheme.scoreColor(25), label: "Poor")
            } else if metric == .screenTime {
                legendDot(color: Color.primary.opacity(0.55), label: "Daily total")
            } else {
                legendDot(color: SumTheme.positive, label: "Better")
                legendDot(color: Color.accentColor, label: "Normal")
                legendDot(color: SumTheme.negative, label: "Worse")
            }
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                Circle()
                    .stroke(SumTheme.inactiveDay, style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
                    .frame(width: 8, height: 8)
                Text("Inactive")
                    .font(SumType.micro)
                    .foregroundStyle(SumTheme.faint)
            }
        }
        .padding(.top, 2)
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(SumType.micro)
                .foregroundStyle(.secondary)
        }
    }
}
