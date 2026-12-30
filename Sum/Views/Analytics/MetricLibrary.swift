import SwiftUI
import SumCore

// MARK: - Results

/// Every daily metric's series for one device filter, worked out once per load: the cards' sparklines and
/// the detail charts all read from here.
struct MetricLibrary: Sendable {
    let deviceKind: DeviceKind?
    /// Each day's totals, kept so a refresh can replace the last days without reading everything again.
    let tallies: [DayTally]
    /// The start of each day, from the first day with activity through today.
    let days: [Date]
    let series: [DailyMetric.ID: MetricSeries]
    /// The metrics to show, in order: right for the device filter and with values in the last 30 days.
    let shown: [DailyMetric]
    /// Yesterday, the last full day (nil before there is one).
    let lastFullDay: Int?
    /// Today's position, for "Today so far".
    let today: Int?
    let now: Date
    /// Every Mac's blocked attempts, for the most blocked apps and sites.
    let blocked: BlockedAttemptsLog?

    static let recentDays = 30

    var firstDay: Date { days.first ?? now }

    /// The last 30 full days.
    var recent: Range<Int> {
        guard let last = lastFullDay else { return 0..<0 }
        return max(0, last - Self.recentDays + 1)..<(last + 1)
    }

    var isEmpty: Bool { shown.isEmpty }

    subscript(metric: DailyMetric.ID) -> MetricSeries? { series[metric] }

    /// The groups the cards show in. For all devices: the shared metrics, each device's own, then those that
    /// compare devices. For one device: all of its metrics together.
    var groups: [(id: String, title: String, metrics: [DailyMetric])] { groups(of: shown) }

    /// `metrics` in their groups, in order.
    func groups(of metrics: [DailyMetric]) -> [(id: String, title: String, metrics: [DailyMetric])] {
        let shown = metrics
        if let deviceKind {
            return shown.isEmpty ? [] : [(deviceKind.rawValue, deviceKind.displayName, shown)]
        }
        let order = ["shared"] + DeviceKind.allCases.map(\.rawValue) + ["across"]
        return order.compactMap { id in
            let metrics = shown.filter { Self.groupID(of: $0) == id }
            guard !metrics.isEmpty else { return nil }
            let title = id == "shared" ? "All devices" : (id == "across" ? "Across devices" : DeviceKind(rawValue: id)?.displayName ?? id)
            return (id, title, metrics)
        }
    }

    /// Each metric with something to show for the period, with its numbers, in order.
    func shownForPeriod(_ lens: TrendsLens) -> [(series: MetricSeries, item: BriefKPIs.Item)] {
        DailyMetric.all.compactMap { metric in
            guard let series = series[metric.id] else { return nil }
            let item = lens.item(series)
            return lens.isShown(series, item: item) ? (series, item) : nil
        }
    }

    private static func groupID(of metric: DailyMetric) -> String {
        if metric.devices.crossDevice { return "across" }
        return metric.devices.single?.rawValue ?? "shared"
    }

    init(_ metrics: DailyMetrics, blocked: BlockedAttemptsLog? = nil) {
        self.blocked = blocked
        deviceKind = metrics.deviceKind
        tallies = metrics.days
        days = metrics.days.map(\.start)
        now = metrics.now
        lastFullDay = metrics.lastFullDay
        let todayIndex = metrics.days.lastIndex { $0.start <= metrics.now }
        today = todayIndex.flatMap { $0 != metrics.lastFullDay ? $0 : nil }
        let all = metrics.allSeries()
        series = Dictionary(uniqueKeysWithValues: all.map { ($0.metric.id, $0) })
        let last = metrics.lastFullDay ?? -1
        let window = max(0, last - Self.recentDays + 1)..<(last + 1)
        shown = all.filter { !window.isEmpty && $0.hasValues(in: window) }.map(\.metric)
    }

    /// The same days, with those from `start` on taken from `recent` (a build over the last few days); nil
    /// when they don't line up.
    func replacingDays(from start: Date, with recent: DailyMetrics, blocked: BlockedAttemptsLog?) -> MetricLibrary? {
        guard let first = tallies.firstIndex(where: { $0.start >= start }) else { return nil }
        let fresh = recent.days.filter { $0.start >= start }
        guard fresh.count == tallies.count - first, zip(tallies[first...], fresh).allSatisfy({ $0.start == $1.start }) else { return nil }
        return MetricLibrary(DailyMetrics(days: Array(tallies[..<first]) + fresh, deviceKind: deviceKind, now: recent.now), blocked: blocked)
    }

    init(empty deviceKind: DeviceKind?, now: Date) {
        self.deviceKind = deviceKind
        tallies = []
        days = []
        series = [:]
        shown = []
        lastFullDay = nil
        today = nil
        self.now = now
        blocked = nil
    }
}

// MARK: - The chosen period

/// How the cards read the chosen period: today so far against earlier days by this time (as the Overview does),
/// one whole day against the 30 days before it, or the daily average of the period's whole days.
struct TrendsLens {
    let basis: BriefKPIs.Basis
    /// The days measured, as positions in the library.
    let measured: Range<Int>
    /// The days the sparklines draw.
    let chart: DateInterval
    /// One sparkline point per day, or per week or month over long periods.
    let unit: AnalyticsTimeUnit
    /// Today's position in the library, while it isn't over.
    let todayIndex: Int?
    /// Today's numbers by this time of day, when the period is today.
    private let today: BriefKPIs?

    init(period: BriefPeriod, library: MetricLibrary, today: BriefKPIs?, now: Date = .now, calendar: Calendar = .current) {
        let (basis, measured) = BriefKPIs.basis(for: period, goals: FocusGoalStore.saved, now: now, calendar: calendar)
        self.basis = basis
        self.today = today
        todayIndex = library.today
        let first = library.days.firstIndex { $0 >= measured.start } ?? library.days.count
        let end = library.days[first...].firstIndex { $0 >= measured.end } ?? library.days.count
        self.measured = first..<end
        func days(_ count: Int, endingBefore end: Date) -> DateInterval {
            DateInterval(start: calendar.date(byAdding: .day, value: -count, to: end) ?? end, end: end)
        }
        switch basis {
        case .todaySoFar:
            chart = days(MetricLibrary.recentDays, endingBefore: measured.end)
        case .day:
            chart = days(MetricLibrary.recentDays, endingBefore: measured.end)
        case .dailyAverage:
            // The average is of whole days; the line still runs to today's value so far.
            let running = period.interval(now: now, calendar: calendar)
            let end = period.isRunning(now: now, calendar: calendar)
                ? min(running.end, calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now)
                : measured.end
            chart = measured.duration < 7 * 86_400 ? days(7, endingBefore: end) : DateInterval(start: measured.start, end: max(end, measured.end))
        }
        unit = MetricWindow.automaticUnit(for: chart)
    }

    /// Today's numbers haven't come yet.
    var isWaiting: Bool {
        if case .todaySoFar = basis { return today == nil }
        return false
    }

    var isToday: Bool {
        if case .todaySoFar = basis { return true }
        return false
    }

    /// The metric's value, range and status for the period.
    func item(_ series: MetricSeries) -> BriefKPIs.Item {
        switch basis {
        case .todaySoFar:
            return today?[series.metric.id]
                ?? BriefKPIs.Item(metric: series.metric, value: nil, range: nil, status: .noData, history: 0)
        case .day:
            return series.item(over: measured, average: false)
        case .dailyAverage:
            return series.item(over: measured, average: true)
        }
    }

    /// Shown when it has a value now or in the days drawn.
    func isShown(_ series: MetricSeries, item: BriefKPIs.Item) -> Bool {
        item.value != nil || series.hasValues(in: series.indices(in: chart))
    }

    /// Under the title: what the cards measure.
    var subtitle: String {
        switch basis {
        case .todaySoFar(let now):
            return "Today so far, against your last 30 days by \(now.formatted(date: .omitted, time: .shortened))."
        case .day(let day):
            return "\(Self.dayName(day)), against the 30 days before it."
        case .dailyAverage(let days):
            return "Daily average of \(days == 1 ? "1 full day" : "\(days) full days"), against your normal range."
        }
    }

    /// Beside each card's value.
    var cardLabel: String {
        switch basis {
        case .todaySoFar: return "So far"
        case .day(let day): return Self.dayName(day)
        case .dailyAverage: return "Daily avg."
        }
    }

    private static func dayName(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

/// Which metric cards to show: by how they compare with the normal range, or by topic.
enum MetricFilter: String, CaseIterable, Identifiable {
    case all, outside, worse, better, focus, distraction, rhythm

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All metrics"
        case .outside: return "Outside your range"
        case .worse: return "Worse than usual"
        case .better: return "Better than usual"
        case .focus: return "Focus"
        case .distraction: return "Distraction"
        case .rhythm: return "Daily rhythm"
        }
    }

    var detail: String? {
        switch self {
        case .all: return nil
        case .outside: return "Above or below your normal range"
        case .worse: return "Outside your range the wrong way"
        case .better: return "Outside your range the right way"
        case .focus: return "Focus time, deep work, sessions, switching"
        case .distraction: return "Off-task, phone use and blocked attempts"
        case .rhythm: return "Screen time, start and end of day, device mix"
        }
    }

    var heading: String {
        switch self {
        case .all, .outside, .worse, .better: return "Show"
        case .focus, .distraction, .rhythm: return "Topic"
        }
    }

    /// The empty state when nothing passes.
    var emptyTitle: String {
        switch self {
        case .all: return "Nothing tracked in this period"
        case .outside: return "Everything is in your normal range"
        case .worse: return "Nothing worse than usual"
        case .better: return "Nothing better than usual"
        case .focus, .distraction, .rhythm: return "No \(title.lowercased()) metrics for this period"
        }
    }

    func includes(_ item: BriefKPIs.Item) -> Bool {
        switch self {
        case .all: return true
        case .outside: return item.status == .above || item.status == .below
        case .worse: return item.tone == .bad
        case .better: return item.tone == .good
        case .focus, .distraction, .rhythm: return Self.topic(of: item.metric.id) == self
        }
    }

    private static func topic(of metric: DailyMetric.ID) -> MetricFilter {
        switch metric {
        case .focusScore, .focusTime, .focusShare, .deepWork, .longestFocus, .focusTimer, .contextSwitches, .scheduleAdherence, .iPadLearning:
            return .focus
        case .offTask, .blockedAttempts, .phoneSessions, .phoneEntertainment, .lateNightPhone, .phoneDuringFocus, .iPadEvening:
            return .distraction
        case .screenTime, .dayStart, .dayEnd, .firstPhoneUse, .iPhoneShare, .iPadShare:
            return .rhythm
        }
    }
}

// MARK: - Settings

/// The device filter, saved as text.
enum AnalyticsDevice: String, CaseIterable, Identifiable {
    case all, mac, iPhone, iPad

    var id: String { rawValue }

    var kind: DeviceKind? {
        switch self {
        case .all: return nil
        case .mac: return .mac
        case .iPhone: return .iPhone
        case .iPad: return .iPad
        }
    }

    var title: String { kind?.displayName ?? "All devices" }
}

/// What the heatmap counts.
enum HeatMetric: String, CaseIterable, Identifiable {
    case focus, distraction, all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .focus: return "Focus"
        case .distraction: return "Distraction"
        case .all: return "All"
        }
    }
}
