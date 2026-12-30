import Foundation

/// Everything the Brief shows for one period, compared with the period before.
/// Holds only what is on screen, not the records, so it stays small: the chart's time comes as a compact
/// table it can rebucket and regroup.
public struct BriefReport: Sendable {
    public struct Device: Sendable, Identifiable {
        public var id: DeviceKind { kind }
        public var kind: DeviceKind
        public var share: Double
        public var focusDuration: TimeInterval
        public var topAppName: String?
        /// Time on this device now against the comparison period.
        public var trend: MetricTrend
    }

    public struct App: Sendable, Identifiable {
        public var id: String { app.id }
        public var app: AppBreakdown
        /// Time in this app or site now against the comparison period.
        public var trend: MetricTrend
    }

    public var title: String
    public var interval: DateInterval
    /// Completes "vs 54 …", e.g. "yesterday by this time".
    public var comparison: String
    /// Nothing tracked in either period.
    public var isEmpty: Bool
    public var score: MetricTrend
    /// Each day's score and its parts; the score is the average of those that count (`periodScore`).
    public var dayScores: [FocusDayScore]
    /// nil on a day off without focus, or with nothing tracked: there is no score to show.
    public var scoreValue: Double?
    public var metrics: [MetricTrend]
    public var devices: [Device]
    /// The chart's bars on Auto.
    public var granularity: TimeGranularity
    public var timeSeries: [TimeBucket]
    /// The period's time by slot, category, device and app, for the chart.
    public var table: TimeTable
    public var apps: [App]
    public var insights: [ProductivityInsight]
    public var markdown: String

    public init(
        records: [ActivityRecord],
        categories: [CategoryDescriptor],
        period: BriefPeriod,
        deviceKinds: Set<DeviceKind> = [],
        includeSampleData: Bool = true,
        goals: FocusGoals = .standard,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        let filter = AnalyticsFilter(
            dateInterval: period.interval(now: now, calendar: calendar),
            deviceKinds: deviceKinds,
            includeSampleData: includeSampleData
        )
        var before = filter
        before.dateInterval = period.comparisonInterval(now: now, calendar: calendar)
        let current = AnalyticsEngine.compute(records: records, categories: categories, filter: filter, goals: goals, now: now, calendar: calendar)
        // Days from before tracking was complete are no comparison.
        let counted = goals.countedFrom(calendar: calendar).map { start in records.filter { $0.startDate >= start } } ?? records
        let previous = AnalyticsEngine.compute(records: counted, categories: categories, filter: before, goals: goals, now: now, calendar: calendar)
        let trends = AnalyticsEngine.trends(current: current, previous: previous)

        title = period.title(now: now, calendar: calendar)
        interval = filter.dateInterval
        comparison = period.comparisonPhrase(now: now, calendar: calendar)
        isEmpty = current.isEmpty && previous.isEmpty
        score = trends[0]
        dayScores = current.dayScores
        scoreValue = current.score
        metrics = Array(trends.dropFirst())
        granularity = current.granularity
        timeSeries = current.timeSeries
        table = TimeTable(records: current.filteredRecords, interval: filter.dateInterval, categories: categories, calendar: calendar)
        insights = Array(current.insights.prefix(3))

        devices = DeviceKind.allCases.compactMap { kind in
            let now = current.byDeviceKind.first { $0.kind == kind }
            let before = previous.byDeviceKind.first { $0.kind == kind }?.duration ?? 0
            guard now != nil || before > 0 else { return nil }
            return Device(
                kind: kind,
                share: now?.share ?? 0,
                focusDuration: now?.focusDuration ?? 0,
                topAppName: now?.topAppName,
                trend: MetricTrend(title: kind.displayName, current: now?.duration ?? 0, previous: before, higherIsBetter: true, unit: .duration)
            )
        }

        let earlier = Dictionary(previous.byAppAndSite.map { ($0.id, $0.duration) }, uniquingKeysWith: +)
        apps = current.byAppAndSite.prefix(5).map { app in
            App(app: app, trend: MetricTrend(
                title: app.appName,
                current: app.duration,
                previous: earlier[app.id] ?? 0,
                higherIsBetter: app.category.kind.isGood,
                unit: .duration
            ))
        }

        markdown = BriefWriter.markdown(current: current, previous: previous, periodLabel: title, comparison: comparison)
    }
}

public extension BriefReport {
    /// The time chart with the chosen bars (Auto picks by the period's length), stacking and kinds.
    func chart(bars: ChartBarSize, groupedBy grouping: ChartGrouping, showing filter: KindFilter, calendar: Calendar = .current) -> StackedSeries {
        table.series(
            bars.resolved(automatic: granularity, interval: interval, calendar: calendar),
            groupedBy: grouping,
            showing: filter,
            calendar: calendar
        )
    }
}
