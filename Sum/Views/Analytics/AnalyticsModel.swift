import SwiftData
import SwiftUI
import SumCore

// MARK: - Loader

/// Reads sessions off the main thread, a batch at a time, straight into running totals: nothing per record is kept.
// A plain actor, not @ModelActor: SwiftData's model executor ran these reads on the main thread. Each read
// opens its own contexts, so the actor needs none of its own and runs on the shared background pool.
actor AnalyticsLoader {
    let modelContainer: ModelContainer

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    struct Trends: Sendable, Equatable {
        var deviceKind: DeviceKind?
        var schedules: [FocusSchedule]
        var categories: [CategoryDescriptor]
    }

    struct Loaded: Sendable {
        var library: MetricLibrary?
        var insights: AnalyticsInsights?
        /// Today so far for every metric, against earlier days by the same time of day.
        var today: BriefKPIs?
    }

    /// One pass for whatever was asked: the whole history for the daily metrics (the period's records are
    /// part of it), or only the period and the one before it. With `refreshing`, the daily metrics re-read only
    /// their last few days (new data lands there), unless the day has turned and everything is read again.
    /// `today` adds today's numbers by this time of day (the last 30 days). `blocked` is every Mac's blocked
    /// attempts, kept outside the store.
    func load(trends: Trends?, refreshing base: MetricLibrary? = nil, period: AnalyticsQuery?, today: Trends? = nil, categories: [CategoryDescriptor], blocked: BlockedAttemptsLog? = nil) throws -> Loaded {
        let calendar = Calendar.current
        let now = period?.now ?? Date()
        var trends = trends
        var refreshed: MetricLibrary?
        if let base, let wanted = trends {
            refreshed = try refreshRecent(base, trends: wanted, blocked: blocked, now: now, calendar: calendar)
            if refreshed != nil { trends = nil }
        }
        let device = trends?.deviceKind ?? period?.deviceKind ?? today?.deviceKind

        var daily: DailyMetricsBuilder?
        var range: DateInterval?
        if let trends {
            guard let first = try earliestStart(device: device) else {
                return Loaded(library: MetricLibrary(empty: device, now: now), insights: period.map { AnalyticsInsights.compute(records: [], categories: categories, query: $0, calendar: calendar) })
            }
            let start = calendar.startOfDay(for: min(first, now))
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            daily = DailyMetricsBuilder(days: DateInterval(start: start, end: end), deviceKind: device, schedules: trends.schedules, categories: trends.categories, goals: FocusGoalStore.saved, blocked: blocked, now: now, calendar: calendar)
            range = DateInterval(start: start, end: end)
        }
        var insights = period.map { AnalyticsInsights.Builder(query: $0, categories: categories, calendar: calendar) }
        if let period {
            let fetch = period.fetchInterval
            range = range.map { DateInterval(start: min($0.start, fetch.start), end: max($0.end, fetch.end)) } ?? fetch
        }
        var kpis = today.map { today in
            BriefKPIs.Builder(
                period: .today,
                metrics: DailyMetric.all.filter { $0.devices.isShown(for: today.deviceKind) && !$0.needsWholeDay }.map(\.id),
                deviceKinds: today.deviceKind.map { [$0] } ?? [],
                categories: today.categories,
                goals: FocusGoalStore.saved,
                blocked: blocked,
                now: now,
                calendar: calendar
            )
        }
        if let read = kpis?.readInterval {
            range = range.map { DateInterval(start: min($0.start, read.start), end: max($0.end, read.end)) } ?? read
        }
        guard let range else { return Loaded(library: refreshed) }
        let kpiRange = kpis?.readInterval

        var count = 0
        try SumStore.forEachSession(in: modelContainer, matching: Self.predicate(range: range)) { session in
            count += 1
            if count % 2_000 == 0, Task.isCancelled { throw CancellationError() }
            let record = session.toRecord()
            daily?.add(record)
            insights?.add(record)
            if let kpiRange, record.endDate > kpiRange.start, record.startDate < kpiRange.end { kpis?.add(record) }
        }
        try Task.checkCancellation()
        let library = daily.map { builder -> MetricLibrary in
            var builder = builder
            return MetricLibrary(builder.finish(), blocked: blocked)
        }
        let built = insights.map { builder -> AnalyticsInsights in
            var builder = builder
            return builder.finish()
        }
        let todayNumbers = kpis.map { builder -> BriefKPIs in
            var builder = builder
            return builder.finish()
        }
        return Loaded(library: refreshed ?? library, insights: built, today: todayNumbers)
    }

    /// Days a refresh reads again before the ones it keeps, so stretches and phone sessions that started
    /// earlier are known.
    private static let warmUpDays = 2

    /// `base` with yesterday and today read again, or nil when it is from another day.
    private func refreshRecent(_ base: MetricLibrary, trends: Trends, blocked: BlockedAttemptsLog?, now: Date, calendar: Calendar) throws -> MetricLibrary? {
        let today = calendar.startOfDay(for: now)
        guard base.deviceKind == trends.deviceKind, base.days.last == today,
              let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
              let warmUp = calendar.date(byAdding: .day, value: -1 - Self.warmUpDays, to: today),
              let end = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }
        let start = max(warmUp, base.firstDay)
        var builder = DailyMetricsBuilder(days: DateInterval(start: start, end: end), deviceKind: trends.deviceKind, schedules: trends.schedules, categories: trends.categories, goals: FocusGoalStore.saved, blocked: blocked, now: now, calendar: calendar)
        try SumStore.forEachSession(in: modelContainer, matching: Self.predicate(range: DateInterval(start: start, end: end))) { session in
            builder.add(session.toRecord())
        }
        try Task.checkCancellation()
        return base.replacingDays(from: max(yesterday, base.firstDay), with: builder.finish(), blocked: blocked)
    }

    private func earliestStart(device: DeviceKind?) throws -> Date? {
        let context = ModelContext(modelContainer)
        let wantSample = DemoMode.isEnabled
        var descriptor: FetchDescriptor<ActivitySessionModel>
        if let raw = device?.rawValue {
            descriptor = FetchDescriptor(predicate: #Predicate { $0.deviceKindRaw == raw && $0.isSampleData == wantSample }, sortBy: [SortDescriptor(\.startDate)])
        } else {
            descriptor = FetchDescriptor(predicate: #Predicate { $0.isSampleData == wantSample }, sortBy: [SortDescriptor(\.startDate)])
        }
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first?.startDate
    }

    /// Every device's sessions, even when one is shown: the timer counts only where none of them tracked anything.
    private static func predicate(range: DateInterval) -> Predicate<ActivitySessionModel> {
        let start = range.start
        let end = range.end
        let wantSample = DemoMode.isEnabled
        return #Predicate { $0.startDate < end && $0.endDate > start && $0.isSampleData == wantSample }
    }

    @MainActor
    static func make() async -> AnalyticsLoader {
        AnalyticsLoader(modelContainer: SumStore.shared.container)
    }
}

// MARK: - Cache

/// The Analytics screen's last results, kept for a few minutes after it goes away: switching tabs and back
/// shows them at once. About a megabyte for years of history; dropped when the time is up.
@MainActor
enum AnalyticsCache {
    struct Kept {
        var library: MetricLibrary
        var trends: AnalyticsLoader.Trends
        var insights: AnalyticsInsights?
        var period: AnalyticsModel.PeriodKey?
        var today: (deviceKind: DeviceKind?, kpis: BriefKPIs)?
        var day: Date
        /// `SumStore.lastMutationAt` when the daily metrics, and the period, were read.
        var trendsStamp: Date
        var periodStamp: Date?
    }

    static let lifetime: Duration = .seconds(600)

    private static var kept: Kept?
    private static var expiry: Task<Void, Never>?

    static func keep(_ value: Kept) {
        kept = value
        expiry?.cancel()
        expiry = Task {
            try? await Task.sleep(for: lifetime)
            guard !Task.isCancelled else { return }
            kept = nil
            expiry = nil
        }
    }

    /// Hands the results back (once) and stops the clock.
    static func take() -> Kept? {
        expiry?.cancel()
        expiry = nil
        defer { kept = nil }
        return kept
    }
}

// MARK: - Model

/// The Analytics screen's data. Two parts load separately: the daily metrics (the whole history, per device
/// filter) and the period's breakdown. The last results stay on screen while new ones load. Nothing runs while
/// the screen is hidden: data changes only mark it stale. When it goes away its results wait in `AnalyticsCache`
/// for a few minutes, so coming back shows them at once and only refreshes the last days.
@MainActor
@Observable
final class AnalyticsModel {
    struct Request: Equatable {
        var deviceKind: DeviceKind?
        var period: BriefPeriod
        var kinds: AnalyticsKindFilter
        var barSize: AnalyticsBarSize
        var categories: [CategoryDescriptor]
        var schedules: [FocusSchedule]

        var trends: AnalyticsLoader.Trends {
            AnalyticsLoader.Trends(deviceKind: deviceKind, schedules: schedules, categories: categories)
        }

        func query(now: Date) -> AnalyticsQuery {
            AnalyticsQuery(period: period, barSize: barSize, deviceKind: deviceKind, kinds: kinds, goals: FocusGoalStore.saved, now: now)
        }

        var periodKey: PeriodKey { PeriodKey(period: period, kinds: kinds, barSize: barSize, deviceKind: deviceKind, categories: categories) }
    }

    struct PeriodKey: Equatable {
        var period: BriefPeriod
        var kinds: AnalyticsKindFilter
        var barSize: AnalyticsBarSize
        var deviceKind: DeviceKind?
        var categories: [CategoryDescriptor]
    }

    struct TrendCardsSnapshot {
        let library: MetricLibrary
        let lens: TrendsLens
        let allCount: Int
        let passingCount: Int
        let items: [DailyMetric.ID: BriefKPIs.Item]
        let groups: [(id: String, title: String, metrics: [DailyMetric])]
    }

    private struct TrendCardsKey: Equatable {
        let libraryRevision: Int
        let todayRevision: Int
        let period: BriefPeriod
        let deviceKind: DeviceKind?
        let filter: MetricFilter
    }

    /// The daily metrics from the start, only their last days, or the period.
    private enum Part { case trends, recent, period }

    private(set) var library: MetricLibrary?
    private(set) var insights: AnalyticsInsights?
    /// Today so far, when the period is today; for the device it was worked out for.
    private(set) var today: (deviceKind: DeviceKind?, kpis: BriefKPIs)?
    /// A load the person asked for is running (not a quiet refresh after new data).
    private(set) var isLoadingTrends = false
    private(set) var isLoadingPeriod = false

    @ObservationIgnored private var request: Request?
    @ObservationIgnored private var loadedTrends: AnalyticsLoader.Trends?
    @ObservationIgnored private var loadedPeriod: PeriodKey?
    @ObservationIgnored private var loadedDay: Date?
    @ObservationIgnored private var loader: AnalyticsLoader?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var quiet: [Part: Task<Void, Never>] = [:]
    @ObservationIgnored private var isVisible = true
    @ObservationIgnored private var isPaused = false
    @ObservationIgnored private var isStale = false
    @ObservationIgnored private var watch = 0
    @ObservationIgnored private var trendsStamp: Date?
    @ObservationIgnored private var periodStamp: Date?
    @ObservationIgnored private var libraryRevision = 0
    @ObservationIgnored private var todayRevision = 0
    @ObservationIgnored private var cachedTrendCards: (key: TrendCardsKey, value: TrendCardsSnapshot)?

    /// Whether the currently loaded breakdown insights belong to a different period, device or kind filter.
    func isInsightsMismatch(period: BriefPeriod, deviceKind: DeviceKind?, kinds: AnalyticsKindFilter) -> Bool {
        guard let loadedPeriod else { return true }
        return loadedPeriod.period != period || loadedPeriod.deviceKind != deviceKind || loadedPeriod.kinds != kinds
    }

    /// Memoized trend cards and groups for the current library/today/period/device/filter so `body` skips recomputing them.
    func trendCards(period: BriefPeriod, deviceKind: DeviceKind?, filter: MetricFilter) -> TrendCardsSnapshot? {
        guard let library else { return nil }
        let key = TrendCardsKey(
            libraryRevision: libraryRevision,
            todayRevision: todayRevision,
            period: period,
            deviceKind: deviceKind,
            filter: filter
        )
        if let cached = cachedTrendCards, cached.key == key {
            return cached.value
        }
        let matchingToday = today.flatMap { $0.deviceKind == deviceKind ? $0.kpis : nil }
        let lens = TrendsLens(period: period, library: library, today: matchingToday)
        guard !lens.isWaiting else { return nil }
        let cards = library.shownForPeriod(lens)
        let passing = cards.filter { filter.includes($0.item) }
        let items = Dictionary(uniqueKeysWithValues: passing.map { ($0.item.metric.id, $0.item) })
        let groups = library.groups(of: passing.map(\.item.metric))
        let snapshot = TrendCardsSnapshot(
            library: library,
            lens: lens,
            allCount: cards.count,
            passingCount: passing.count,
            items: items,
            groups: groups
        )
        cachedTrendCards = (key, snapshot)
        return snapshot
    }

    /// Called when the screen appears and whenever a filter, the period or the categories change.
    func show(_ request: Request) {
        let wasPaused = isPaused
        if wasPaused {
            isPaused = false
            isVisible = true
            watchStore(watch)
        }
        guard wasPaused || request != self.request else { return }
        let firstShow = self.request == nil
        self.request = request
        var refresh: Set<Part> = []
        if firstShow {
            watchStore(watch)
            refresh = restore(for: request)
        } else if wasPaused {
            refresh = changedPartsWhilePaused(for: request)
        }
        var parts: Set<Part> = []
        if request.trends != loadedTrends { parts.insert(.trends) }
        if request.periodKey != loadedPeriod { parts.insert(.period) }
        guard !parts.isEmpty || !refresh.isEmpty else { return }
        // What was kept is on screen already: bring it up to date without spinners, once the page has drawn.
        if parts.isEmpty {
            for part in refresh { schedule(part, after: .seconds(1)) }
            return
        }
        load(parts.union(refresh), quietly: false)
    }

    /// While kept alive and hidden in `PageStack`, checks which loaded parts went stale or rolled onto a new day.
    private func changedPartsWhilePaused(for request: Request) -> Set<Part> {
        var refresh: Set<Part> = []
        let now = Date()
        let newDay = loadedDay.map { !Calendar.current.isDate($0, inSameDayAs: now) } ?? false
        if newDay {
            if loadedTrends != nil { refresh.insert(.trends) }
            if loadedPeriod != nil { refresh.insert(.period) }
            isStale = false
            return refresh
        }
        let log = SumStore.shared.changeLog
        if let trendsStamp {
            if log.changed(since: trendsStamp, overlapping: Self.olderDays()) {
                refresh.insert(.trends)
            } else if isStale || log.changed(since: trendsStamp, overlapping: Self.recentDays()) {
                refresh.insert(.recent)
            }
        }
        if let periodStamp, isStale || log.changed(since: periodStamp, overlapping: request.period.interval(now: now)) {
            refresh.insert(.period)
        } else if isStale, loadedPeriod != nil {
            refresh.insert(.period)
        }
        isStale = false
        return refresh
    }

    /// Takes back what the screen showed last time, when it still fits: the same device, schedules and
    /// categories, and the same day. Returns the parts to refresh quietly: only those whose days changed since.
    private func restore(for request: Request) -> Set<Part> {
        guard let kept = AnalyticsCache.take(), Calendar.current.isDate(kept.day, inSameDayAs: Date()) else { return [] }
        let log = SumStore.shared.changeLog
        var refresh: Set<Part> = []
        if kept.trends == request.trends {
            library = kept.library
            libraryRevision += 1
            cachedTrendCards = nil
            loadedTrends = kept.trends
            loadedDay = kept.day
            trendsStamp = kept.trendsStamp
            if log.changed(since: kept.trendsStamp, overlapping: Self.olderDays()) {
                refresh.insert(.trends)
            } else if log.changed(since: kept.trendsStamp, overlapping: Self.recentDays()) {
                refresh.insert(.recent)
            }
        }
        if kept.period == request.periodKey, let insights = kept.insights, let stamp = kept.periodStamp {
            self.insights = insights
            today = kept.today
            todayRevision += 1
            cachedTrendCards = nil
            loadedPeriod = kept.period
            periodStamp = stamp
            if log.changed(since: stamp, overlapping: request.period.interval(now: Date())) { refresh.insert(.period) }
        }
        return refresh
    }

    /// Everything before them.
    private static func olderDays() -> DateInterval {
        DateInterval(start: .distantPast, end: recentDays().start.addingTimeInterval(-1))
    }

    /// The days a refresh of the daily metrics re-reads.
    private static func recentDays() -> DateInterval {
        let now = Date()
        let start = Calendar.current.date(byAdding: .day, value: -3, to: Calendar.current.startOfDay(for: now)) ?? now
        return DateInterval(start: start, end: now.addingTimeInterval(86_400))
    }

    /// The window was shown, hidden, minimised or covered.
    func setVisible(_ visible: Bool) {
        guard !isPaused, visible != isVisible else { return }
        isVisible = visible
        guard visible, request != nil else { return }
        let newDay = loadedDay.map { !Calendar.current.isDate($0, inSameDayAs: Date()) } ?? false
        if newDay {
            load([.trends, .period], quietly: true)
        } else if isStale {
            load([.recent, .period], quietly: true)
        }
    }

    /// The page was hidden while kept alive in `PageStack`: cancel pending work and stop watching the store,
    /// but keep `library`, `insights` and `today` in memory so returning to Analytics is instant.
    func pause() {
        task?.cancel()
        task = nil
        quiet.values.forEach { $0.cancel() }
        quiet = [:]
        watch += 1
        if !pending.isEmpty || isLoadingTrends || isLoadingPeriod {
            isStale = true
        }
        pending = []
        isLoadingTrends = false
        isLoadingPeriod = false
        isVisible = false
        isPaused = true
    }

    /// The screen went away: stop watching, keep the results for a few minutes, and let go of the rest.
    func stop() {
        if let library, let loadedTrends, let loadedDay, let trendsStamp {
            AnalyticsCache.keep(AnalyticsCache.Kept(
                library: library, trends: loadedTrends, insights: insights, period: loadedPeriod,
                today: today, day: loadedDay, trendsStamp: trendsStamp, periodStamp: periodStamp
            ))
        }
        task?.cancel()
        task = nil
        quiet.values.forEach { $0.cancel() }
        quiet = [:]
        watch += 1
        request = nil
        loadedTrends = nil
        loadedPeriod = nil
        trendsStamp = nil
        periodStamp = nil
        pending = []
        loader = nil
        library = nil
        insights = nil
        today = nil
        cachedTrendCards = nil
        isLoadingTrends = false
        isLoadingPeriod = false
        isStale = false
        isPaused = false
    }

    @ObservationIgnored private var pending: Set<Part> = []

    private func load(_ parts: Set<Part>, quietly: Bool) {
        guard let request else { return }
        // A load that was cut short still owes its parts. Only a library for these settings can be refreshed.
        pending.formUnion(parts)
        if pending.contains(.recent), pending.contains(.trends) || library == nil || loadedTrends != request.trends {
            pending.remove(.recent)
            pending.insert(.trends)
        }
        let parts = pending
        task?.cancel()
        isStale = false
        for part in parts { quiet[part]?.cancel(); quiet[part] = nil }
        if !quietly {
            if parts.contains(.trends) { isLoadingTrends = true }
            if parts.contains(.period) { isLoadingPeriod = true }
        }
        let now = Date()
        let trends = parts.contains(.trends) || parts.contains(.recent) ? request.trends : nil
        let base = parts.contains(.recent) ? library : nil
        let query = parts.contains(.period) ? request.query(now: now) : nil
        // The cards read today by this time of day; it loads and refreshes with the period.
        let todayWanted: AnalyticsLoader.Trends? = if query != nil, case .todaySoFar = BriefKPIs.basis(for: request.period, now: now).basis { request.trends } else { nil }
        let periodKey = request.periodKey
        let blocked = trends != nil || todayWanted != nil ? BlockedAttemptsStore.shared.combined : nil
        let stamp = SumStore.shared.lastMutationAt
        task = Task { [weak self] in
            if !quietly {
                // Short settle debounce so scrubbing past Analytics cancels before touching SQLite.
                try? await Task.sleep(for: .milliseconds(70))
                guard !Task.isCancelled else { return }
            }
            guard let loader = await self?.makeLoader(), !Task.isCancelled else { return }
            let result: AnalyticsLoader.Loaded
            do {
                result = try await loader.load(trends: trends, refreshing: base, period: query, today: todayWanted, categories: request.categories, blocked: blocked)
            } catch {
                guard let self, !Task.isCancelled else { return }
                // Nothing to show for it: stop the spinners and keep what is on screen.
                self.pending = []
                self.isLoadingTrends = false
                self.isLoadingPeriod = false
                return
            }
            guard let self, !Task.isCancelled else { return }
            // Results arrive at once: animating them re-rendered every card and chart for half a second.
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if trends != nil, let library = result.library {
                    self.library = library
                    self.libraryRevision += 1
                    self.cachedTrendCards = nil
                    self.loadedTrends = trends
                    self.trendsStamp = stamp
                    self.pending.subtract([.trends, .recent])
                    self.isLoadingTrends = false
                }
                if query != nil, let insights = result.insights {
                    self.insights = insights
                    self.today = result.today.map { (todayWanted?.deviceKind, $0) }
                    self.todayRevision += 1
                    self.cachedTrendCards = nil
                    self.loadedPeriod = periodKey
                    self.periodStamp = stamp
                    self.pending.remove(.period)
                    self.isLoadingPeriod = false
                }
            }
            if trends != nil { self.loadedDay = now }
        }
    }

    private func makeLoader() async -> AnalyticsLoader {
        if let loader { return loader }
        let made = await AnalyticsLoader.make()
        if request != nil { loader = made }
        return made
    }

    /// After new data, refreshes what it can change, at most once per wait. The daily metrics re-read only
    /// their last days, once a minute. A period that includes now waits about two seconds per day it covers
    /// (a week: 14 s, a month: a minute, longer: up to 10 minutes), as reading it costs about that much more;
    /// a finished period hardly changes, so it waits 10 minutes.
    private func refreshQuietly() {
        guard let request else { return }
        let period = request.period
        let now = Date()
        let days = period.interval(now: now).duration / 86_400
        let periodWait: Duration = period.isRunning(now: now) ? .seconds(max(2, min(600, days * 2))) : .seconds(600)
        // Only what the change touched: activity today leaves last month's breakdown alone.
        let log = SumStore.shared.changeLog
        if periodStamp.map({ log.changed(since: $0, overlapping: period.interval(now: now)) }) ?? true {
            schedule(.period, after: periodWait)
        }
        if let trendsStamp, log.changed(since: trendsStamp, overlapping: Self.olderDays()) {
            // Days a refresh wouldn't reach: relabelled by a rule, or just arrived from another device.
            schedule(.trends, after: .seconds(5))
        } else if trendsStamp.map({ log.changed(since: $0, overlapping: Self.recentDays()) }) ?? true {
            schedule(.recent, after: .seconds(60))
        }
    }

    private func schedule(_ part: Part, after wait: Duration) {
        guard quiet[part] == nil else { return }
        quiet[part] = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard let self, !Task.isCancelled else { return }
            self.quiet[part] = nil
            self.load([part], quietly: true)
        }
    }

    /// Refreshes after session changes while the screen can be seen; only marks it stale while hidden.
    private func watchStore(_ id: Int) {
        withObservationTracking {
            _ = SumStore.shared.lastMutationAt
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.watch == id, self.request != nil else { return }
                self.watchStore(id)
                if self.isVisible {
                    self.refreshQuietly()
                } else {
                    self.isStale = true
                }
            }
        }
    }
}
