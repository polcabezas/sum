import SwiftData
import SwiftUI
import SumCore

// MARK: - Loader

/// Builds briefs off the main thread, reading only the sessions a period and its comparison touch, and for the
/// headline numbers the 30 days before the period too (their normal range), in the same read.
// A plain actor, not @ModelActor: SwiftData's model executor ran these reads on the main thread. Each read
// opens its own contexts, so the actor needs none of its own and runs on the shared background pool.
actor BriefLoader {
    let modelContainer: ModelContainer

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    /// The brief, its time chart drawn as `chart` asks, and the headline numbers against their normal range.
    /// The sessions come from the day cache: only days changed since `stamp` (as `log` tells) are read again.
    func load(
        for period: BriefPeriod,
        deviceKinds: Set<DeviceKind> = [],
        categories: [CategoryDescriptor],
        blocked: BlockedAttemptsLog? = nil,
        chart options: BriefChartOptions,
        log: StoreChangeLog,
        stamp: Date
    ) async throws -> (report: BriefReport, chart: StackedSeries, kpis: BriefKPIs, coach: DailyCoachSummary) {
        let now = Date()
        let goals = FocusGoalStore.saved
        var kpis = BriefKPIs.Builder(period: period, metrics: BriefKPIs.overview + [.focusScore], deviceKinds: deviceKinds, categories: categories,
                                     goals: goals, blocked: blocked, now: now)
        let brief = period.fetchInterval(now: now)
        let extra = kpis.readInterval
        let range = DateInterval(start: min(brief.start, extra.start), end: max(brief.end, extra.end))
        let all = try await SessionDayCache.shared.records(in: range, container: modelContainer, log: log, stamp: stamp)
        var records: [ActivityRecord] = []
        for record in all {
            kpis.add(record)
            if record.startDate < brief.end && record.endDate > brief.start { records.append(record) }
        }
        try Task.checkCancellation()
        let report = BriefReport(records: records, categories: categories, period: period, deviceKinds: deviceKinds, includeSampleData: true, goals: goals, now: now)
        let finishedKPIs = kpis.finish()
        let coach = DailyCoachSummary.evaluate(report: report, kpis: finishedKPIs, goals: goals, now: now)
        return (report, report.chart(bars: options.bars, groupedBy: options.grouping, showing: options.kinds), finishedKPIs, coach)
    }

    /// Builds conditional-colored daily summaries for every day in `month` (plus 30-day lookback for baseline tones),
    /// reusing `SessionDayCache` off the main thread for the Bevel-style expandable calendar drawer.
    func loadCalendarMonth(
        for month: Date,
        categories: [CategoryDescriptor],
        log: StoreChangeLog,
        stamp: Date
    ) async throws -> [Date: OverviewCalendarDay] {
        let calendar = Calendar.current
        let now = Date()
        let goals = FocusGoalStore.saved
        guard let monthInterval = calendar.dateInterval(of: .month, for: month) else { return [:] }
        let todayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let effectiveEnd = min(monthInterval.end, todayEnd)
        guard effectiveEnd > monthInterval.start else { return [:] }

        let lookbackStart = calendar.date(byAdding: .day, value: -MetricBaseline.defaultWindow, to: monthInterval.start) ?? monthInterval.start
        let fetchRange = DateInterval(start: lookbackStart, end: effectiveEnd)
        let records = try await SessionDayCache.shared.records(in: fetchRange, container: modelContainer, log: log, stamp: stamp)
        try Task.checkCancellation()

        var builder = DailyMetricsBuilder(
            days: fetchRange,
            categories: categories,
            includeSampleData: true,
            goals: goals,
            now: now,
            calendar: calendar
        )
        for record in records { builder.add(record) }
        let daily = builder.finish()

        let seriesByMetric: [OverviewCalendarMetric: MetricSeries] = Dictionary(
            uniqueKeysWithValues: OverviewCalendarMetric.allCases.map { metric in
                (metric, daily.series(DailyMetric.named(metric.metricID)))
            }
        )

        var result: [Date: OverviewCalendarDay] = [:]
        for (index, tally) in daily.days.enumerated() {
            guard tally.start >= monthInterval.start && tally.start < effectiveEnd else { continue }
            let dayGoal = goals.goal(on: tally.start, calendar: calendar)
            let isEarly = goals.isEarly(tally.start, calendar: calendar)
            let scoreVal = tally.score?.score?.value
            let values: [OverviewCalendarMetric: Double] = {
                var dict: [OverviewCalendarMetric: Double] = [:]
                for metric in OverviewCalendarMetric.allCases {
                    if let val = seriesByMetric[metric]?.values[index] {
                        dict[metric] = val
                    }
                }
                return dict
            }()
            let tones: [OverviewCalendarMetric: MetricTone] = {
                var dict: [OverviewCalendarMetric: MetricTone] = [:]
                for metric in OverviewCalendarMetric.allCases {
                    if let tone = seriesByMetric[metric]?.tone(at: index) {
                        dict[metric] = tone
                    }
                }
                return dict
            }()
            result[tally.start] = OverviewCalendarDay(
                date: tally.start,
                isActive: dayGoal.isWorkday,
                hasData: tally.hasActivity,
                isEarly: isEarly,
                score: scoreVal,
                goalSeconds: dayGoal.seconds,
                values: values,
                tones: tones
            )
        }
        return result
    }

    func report(
        for period: BriefPeriod,
        deviceKinds: Set<DeviceKind> = [],
        categories: [CategoryDescriptor],
        includeSampleData: Bool = true
    ) throws -> BriefReport {
        try report(for: period, deviceKinds: deviceKinds, categories: categories, includeSampleData: includeSampleData, now: Date(), alsoReading: nil) { _ in }
    }

    /// One pass over the period, its comparison and `extra`: every record goes to `visit` (oldest first), and the
    /// brief keeps only those it covers.
    private func report(
        for period: BriefPeriod,
        deviceKinds: Set<DeviceKind>,
        categories: [CategoryDescriptor],
        includeSampleData: Bool = true,
        now: Date,
        alsoReading extra: DateInterval?,
        visit: (ActivityRecord) -> Void
    ) throws -> BriefReport {
        let brief = period.fetchInterval(now: now)
        let range = extra.map { DateInterval(start: min(brief.start, $0.start), end: max(brief.end, $0.end)) } ?? brief
        let start = range.start
        let end = range.end
        // Fresh contexts, a batch at a time: nothing cached by an earlier load, and memory stays flat over years of history.
        let predicate = includeSampleData
            ? #Predicate<ActivitySessionModel> { $0.startDate < end && $0.endDate > start }
            : #Predicate<ActivitySessionModel> { $0.startDate < end && $0.endDate > start && $0.isSampleData == false }
        var records: [ActivityRecord] = []
        try SumStore.forEachSession(in: modelContainer, matching: predicate) { session in
            let record = session.toRecord()
            visit(record)
            if record.startDate < brief.end && record.endDate > brief.start { records.append(record) }
        }
        try Task.checkCancellation()
        return BriefReport(
            records: records,
            categories: categories,
            period: period,
            deviceKinds: deviceKinds,
            includeSampleData: includeSampleData,
            goals: FocusGoalStore.saved,
            now: now
        )
    }

    @MainActor
    static func make() async -> BriefLoader {
        BriefLoader(modelContainer: SumStore.shared.container)
    }
}

// MARK: - Model

/// How the time chart is drawn: bar size, what the bars are split by, and which kinds show.
struct BriefChartOptions: Equatable, Sendable {
    var bars: ChartBarSize = .auto
    var grouping: ChartGrouping = .kind
    var kinds: KindFilter = .all
}

/// The Brief's data. Loads in the background, keeps the last report on screen while the next one loads,
/// and does no work while the window is hidden: data changes only mark it stale until it is seen again.
/// Changing how the chart is drawn rebuilds only the chart, from the report's table, off the main thread.
@MainActor
@Observable
final class BriefModel {
    /// One for the app: what the Overview showed is still there when it's opened again.
    static let shared = BriefModel()

    struct Request: Equatable {
        var period: BriefPeriod
        var deviceKinds: Set<DeviceKind>
        var categories: [CategoryDescriptor]
    }

    /// Complete rendered data for a single day, cached so horizontal swiping on iPhone shows full real pages.
    struct DaySnapshot {
        var report: BriefReport
        var kpis: BriefKPIs
        var coach: DailyCoachSummary
        var chart: StackedSeries
        var chartOptions: BriefChartOptions
        var stamp: Date
        var loadedAt: Date
    }

    private(set) var report: BriefReport?
    /// The headline numbers for `report`'s period, each against the person's normal range.
    private(set) var kpis: BriefKPIs?
    /// Actionable daily coaching & insights synthesized for the Liquid Glass coach card.
    private(set) var coach: DailyCoachSummary?
    /// The time chart for `report`, as the chart options ask.
    private(set) var chart: StackedSeries?
    /// Full per-day snapshots keyed by `startOfDay` for instant side-by-side paging on iPhone.
    private(set) var dayCache: [Date: DaySnapshot] = [:]
    /// A load the person asked for is running (not a quiet refresh after new data).
    private(set) var isLoading = false
    /// Cached daily summaries for the Bevel-style expandable calendar drawer, keyed by month key (`"yyyy-MM"`).
    private(set) var calendarMonths: [String: [Date: OverviewCalendarDay]] = [:]
    private(set) var loadingCalendarMonth: String?
    @ObservationIgnored private var calendarStamp: Date?
    @ObservationIgnored private var calendarTask: Task<Void, Never>?
    @ObservationIgnored private var dayCacheOrder: [Date] = []
    @ObservationIgnored private var dayCacheCategories: [CategoryDescriptor] = []
    @ObservationIgnored private var dayTasks: [Date: Task<Void, Never>] = [:]
    private static let maxCachedDays = 14

    @ObservationIgnored private var request: Request?
    @ObservationIgnored private var chartOptions = BriefChartOptions()
    @ObservationIgnored private var loader: BriefLoader?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var chartTask: Task<Void, Never>?
    @ObservationIgnored private var isVisible = true
    @ObservationIgnored private var isStale = false
    @ObservationIgnored private var watch = 0
    @ObservationIgnored private var isShowing = false
    /// `SumStore.lastMutationAt` when the report on screen was read.
    @ObservationIgnored private var loadedStamp: Date?
    @ObservationIgnored private var loadedRequest: Request?
    @ObservationIgnored private var loadedAt: Date = .distantPast
    /// New activity reloads the report at most this often while it's on screen: today changes every few seconds.
    private static let liveInterval: TimeInterval = 15

    /// Called when the page appears and whenever the period, devices or categories change.
    func show(_ request: Request) {
        if !isShowing {
            isShowing = true
            watch += 1
            watchStore(watch)
        }
        guard request != self.request || report == nil || task == nil && isOutOfDate else { return }
        self.request = request
        if request.categories != dayCacheCategories {
            clearDayCache()
            dayCacheCategories = request.categories
        }
        // Serve cached single-day snapshots synchronously so day switches & swipes never flash a skeleton.
        if request.period.span == .day, request.deviceKinds.isEmpty {
            let day = Calendar.current.startOfDay(for: request.period.interval().start)
            if let cached = dayCache[day] {
                applySnapshot(cached, for: request)
                if isDayOutOfDate(day, snapshot: cached) {
                    load(quietly: true, after: .milliseconds(700))
                }
                prefetchAdjacent(around: day, categories: request.categories)
                return
            }
        }
        // The same report as last time: keep it and only catch up, quietly, if its days changed meanwhile.
        if request == loadedRequest, report != nil {
            // After the page has drawn what it had.
            if isOutOfDate { load(quietly: true, after: .milliseconds(700)) }
            return
        }
        load(quietly: false)
    }

    /// Returns a cached full snapshot for `day` if present.
    func snapshot(for day: Date) -> DaySnapshot? {
        let key = Calendar.current.startOfDay(for: day)
        return dayCache[key]
    }

    /// Loads `day` into `dayCache` if missing or stale, and optionally prefetches its immediate neighbors.
    func ensureDay(_ day: Date, categories: [CategoryDescriptor], prefetchNeighbors: Bool = false) {
        let cal = Calendar.current
        let key = cal.startOfDay(for: day)
        let today = cal.startOfDay(for: Date())
        guard key <= today else { return }
        if categories != dayCacheCategories {
            clearDayCache()
            dayCacheCategories = categories
        }
        if let existing = dayCache[key] {
            if isDayOutOfDate(key, snapshot: existing) {
                loadDayIntoCache(key, categories: categories)
            }
        } else {
            loadDayIntoCache(key, categories: categories)
        }
        if prefetchNeighbors {
            prefetchAdjacent(around: key, categories: categories)
        }
    }

    /// Prefetches the previous and next days around `day` so horizontal swiping reveals fully rendered pages immediately.
    func prefetchAdjacent(around day: Date, categories: [CategoryDescriptor]) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        for delta in [-1, 1] {
            guard let neighbor = cal.date(byAdding: .day, value: delta, to: cal.startOfDay(for: day)),
                  neighbor <= today else { continue }
            if let existing = dayCache[neighbor], !isDayOutOfDate(neighbor, snapshot: existing) {
                continue
            }
            loadDayIntoCache(neighbor, categories: categories)
        }
    }

    private func loadDayIntoCache(_ day: Date, categories: [CategoryDescriptor]) {
        guard dayTasks[day] == nil else { return }
        let options = chartOptions
        let period = BriefPeriod.custom(from: day, to: day)
        let task = Task { [weak self] in
            guard !Task.isCancelled, let loader = await self?.makeLoader(), !Task.isCancelled else { return }
            let blocked = BlockedAttemptsStore.shared.combined
            let store = SumStore.shared
            let stamp = store.lastMutationAt
            let loaded = try? await loader.load(
                for: period,
                deviceKinds: [],
                categories: categories,
                blocked: blocked,
                chart: options,
                log: store.changeLog,
                stamp: stamp
            )
            guard let self else { return }
            self.dayTasks[day] = nil
            guard !Task.isCancelled, let loaded else { return }
            let snapshot = DaySnapshot(
                report: loaded.report,
                kpis: loaded.kpis,
                coach: loaded.coach,
                chart: loaded.chart,
                chartOptions: options,
                stamp: stamp,
                loadedAt: Date()
            )
            self.storeSnapshot(snapshot, for: day)
            if self.chartOptions != options {
                self.redrawCachedDay(day, report: loaded.report, options: self.chartOptions)
            }
            // If this day is currently active and we had no report yet, mirror it onto the main properties.
            if let req = self.request,
               req.period.span == .day,
               req.deviceKinds.isEmpty,
               Calendar.current.isDate(req.period.interval().start, inSameDayAs: day) {
                self.applySnapshot(self.dayCache[day] ?? snapshot, for: req)
            }
        }
        dayTasks[day] = task
    }

    private func storeSnapshot(_ snapshot: DaySnapshot, for day: Date) {
        let key = Calendar.current.startOfDay(for: day)
        dayCache[key] = snapshot
        dayCacheOrder.removeAll { $0 == key }
        dayCacheOrder.append(key)
        while dayCacheOrder.count > Self.maxCachedDays {
            let evicted = dayCacheOrder.removeFirst()
            // Don't evict the currently visible day.
            if let req = request, req.period.span == .day,
               Calendar.current.isDate(req.period.interval().start, inSameDayAs: evicted) {
                dayCacheOrder.append(evicted)
                continue
            }
            dayCache.removeValue(forKey: evicted)
        }
    }

    private func clearDayCache() {
        for (_, task) in dayTasks { task.cancel() }
        dayTasks = [:]
        dayCache = [:]
        dayCacheOrder = []
    }

    private func applySnapshot(_ snapshot: DaySnapshot, for request: Request) {
        self.report = snapshot.report
        self.kpis = snapshot.kpis
        self.coach = snapshot.coach
        self.chart = snapshot.chart
        self.loadedStamp = snapshot.stamp
        self.loadedRequest = request
        self.loadedAt = snapshot.loadedAt
        self.isLoading = false
        if snapshot.chartOptions != chartOptions {
            redrawChart(snapshot.report)
        }
    }

    private func isDayOutOfDate(_ day: Date, snapshot: DaySnapshot) -> Bool {
        let period = BriefPeriod.custom(from: day, to: day).fetchInterval(now: Date())
        let start = Calendar.current.date(byAdding: .day, value: -31, to: period.start) ?? period.start
        let watched = DateInterval(start: start, end: period.end)
        return SumStore.shared.changeLog.changed(since: snapshot.stamp, overlapping: watched)
    }

    private func redrawCachedDay(_ day: Date, report: BriefReport, options: BriefChartOptions) {
        Task { [weak self] in
            let chart = await Task.detached(priority: .userInitiated) {
                report.chart(bars: options.bars, groupedBy: options.grouping, showing: options.kinds)
            }.value
            guard let self, !Task.isCancelled else { return }
            if var snap = self.dayCache[day], self.chartOptions == options {
                snap.chart = chart
                snap.chartOptions = options
                self.dayCache[day] = snap
            }
        }
    }

    /// Sessions in the shown period's days changed since it was read, or it's a new day for "Today".
    private var isOutOfDate: Bool {
        guard let request, let report, let loadedStamp else { return true }
        if report.interval != request.period.interval() { return true }
        return SumStore.shared.changeLog.changed(since: loadedStamp, overlapping: watchedInterval(request))
    }

    /// The days the report reads: the period and the 30 days of normal range before it.
    private func watchedInterval(_ request: Request) -> DateInterval {
        let period = request.period.fetchInterval(now: Date())
        let start = Calendar.current.date(byAdding: .day, value: -31, to: period.start) ?? period.start
        return DateInterval(start: start, end: period.end)
    }

    /// The window was shown, hidden, minimised or covered.
    func setVisible(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        guard visible, isShowing, request != nil else { return }
        // Catch up on data that arrived while hidden, or a new day for "Today".
        if isStale || isOutOfDate { load(quietly: true) }
    }

    /// The chart's bar size, stacking or kinds changed: redraw the chart from the report already loaded.
    func setChart(_ options: BriefChartOptions) {
        guard options != chartOptions else { return }
        chartOptions = options
        if let report { redrawChart(report) }
        for (day, snap) in dayCache {
            redrawCachedDay(day, report: snap.report, options: options)
        }
    }

    /// The page went away: stop watching and working, but keep the report to show at once next time.
    func stop() {
        task?.cancel()
        task = nil
        chartTask?.cancel()
        chartTask = nil
        for (_, t) in dayTasks { t.cancel() }
        dayTasks = [:]
        watch += 1
        isShowing = false
        loader = nil
        isLoading = false
        isStale = false
        // A load cut short leaves the report on screen behind its request: next time, load again.
        if request != loadedRequest { request = nil }
    }

    private func load(quietly: Bool, after delay: Duration? = nil) {
        guard let request else { return }
        task?.cancel()
        isStale = false
        if !quietly, !isLoading { isLoading = true }
        let options = chartOptions
        task = Task { [weak self] in
            if let delay { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let loader = await self?.makeLoader(), !Task.isCancelled else { return }
            let blocked = BlockedAttemptsStore.shared.combined
            let store = SumStore.shared
            let stamp = store.lastMutationAt
            let loaded = try? await loader.load(for: request.period, deviceKinds: request.deviceKinds, categories: request.categories,
                                                blocked: blocked, chart: options, log: store.changeLog, stamp: stamp)
            guard let self, !Task.isCancelled else { return }
            self.task = nil
            if loaded != nil {
                self.loadedStamp = stamp
                self.loadedRequest = request
                self.loadedAt = Date()
            }
            // A chart still being redrawn belongs to the old report.
            if loaded != nil { self.chartTask?.cancel() }
            // At once: animating a whole report in redrew every card and bar for half a second.
            if let loaded {
                self.report = loaded.report
                self.kpis = loaded.kpis
                self.coach = loaded.coach
                self.chart = loaded.chart
                if request.period.span == .day, request.deviceKinds.isEmpty {
                    let day = Calendar.current.startOfDay(for: request.period.interval().start)
                    let snapshot = DaySnapshot(
                        report: loaded.report,
                        kpis: loaded.kpis,
                        coach: loaded.coach,
                        chart: loaded.chart,
                        chartOptions: options,
                        stamp: stamp,
                        loadedAt: Date()
                    )
                    self.storeSnapshot(snapshot, for: day)
                    self.prefetchAdjacent(around: day, categories: request.categories)
                }
            }
            self.isLoading = false
            if let loaded, self.chartOptions != options { self.redrawChart(loaded.report) }
        }
    }

    private func redrawChart(_ report: BriefReport) {
        chartTask?.cancel()
        let options = chartOptions
        chartTask = Task { [weak self] in
            let chart = await Task.detached(priority: .userInitiated) {
                report.chart(bars: options.bars, groupedBy: options.grouping, showing: options.kinds)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.chart = chart
        }
    }

    /// Loads (or returns cached) conditional-colored daily summaries for `month` in the expandable calendar drawer.
    func loadCalendarMonth(_ month: Date, categories: [CategoryDescriptor]) {
        let key = Self.monthKey(month)
        let stamp = SumStore.shared.lastMutationAt
        if calendarStamp != stamp {
            calendarMonths = [:]
            calendarStamp = stamp
        }
        if calendarMonths[key] != nil || loadingCalendarMonth == key { return }
        calendarTask?.cancel()
        loadingCalendarMonth = key
        calendarTask = Task { [weak self] in
            guard let self else { return }
            let loader = await self.makeLoader()
            guard !Task.isCancelled else { return }
            let days = try? await loader.loadCalendarMonth(for: month, categories: categories, log: SumStore.shared.changeLog, stamp: stamp)
            guard !Task.isCancelled else { return }
            if let days {
                self.calendarMonths[key] = days
            }
            if self.loadingCalendarMonth == key { self.loadingCalendarMonth = nil }
        }
    }

    static func monthKey(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", comps.year ?? 0, comps.month ?? 0)
    }

    private func makeLoader() async -> BriefLoader {
        if let loader { return loader }
        let made = await BriefLoader.make()
        if request != nil { loader = made }
        return made
    }

    /// Reloads quietly when sessions change, but only marks the report stale while the window is hidden.
    private func watchStore(_ id: Int) {
        withObservationTracking {
            _ = SumStore.shared.lastMutationAt
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.watch == id, self.request != nil else { return }
                self.watchStore(id)
                // Changes to other days (a sync of last month, today while looking at last week) leave it be.
                guard self.isOutOfDate else { return }
                if self.isVisible {
                    // A refresh already waiting covers this change too.
                    guard self.task == nil else { return }
                    let wait = max(0.6, Self.liveInterval - Date().timeIntervalSince(self.loadedAt))
                    self.load(quietly: true, after: .seconds(wait))
                } else {
                    self.isStale = true
                }
            }
        }
    }
}

// MARK: - Window visibility

#if os(macOS)
/// Reports whether the window holding this view can be seen: false when it is minimised, hidden or fully covered.
struct WindowVisibilityReader: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ReaderView {
        ReaderView(onChange: onChange)
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onChange = onChange
    }

    final class ReaderView: NSView {
        var onChange: (Bool) -> Void
        private var observer: NSObjectProtocol?

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }
            report()
        }

        private func report() {
            onChange(window?.occlusionState.contains(.visible) ?? false)
        }
    }
}
#endif
