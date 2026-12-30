import Foundation

// Everything the Analytics screen shows, built in one pass over the records of a period and the one before it.
// Records are handed over one at a time, oldest first, as `SumStore.forEachSession` reads them; only running
// totals are kept, so memory stays flat over years of history. With no filters the numbers match the Overview's.
// Time counts each focus entry only where its device has no other record (`FocusEntryCoverage`); focus sessions
// keep the whole entries.

// MARK: - Choices

/// How long one bar (or point) of a time chart is.
public enum AnalyticsTimeUnit: String, CaseIterable, Sendable, Hashable, Identifiable {
    case hour, day, week, month, year

    public var id: String { rawValue }

    public var component: Calendar.Component {
        switch self {
        case .hour: return .hour
        case .day: return .day
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        }
    }

    public var title: String {
        switch self {
        case .hour: return "Hour"
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        case .year: return "Year"
        }
    }

    /// Hours for a day or two, then days, weeks and months.
    public static func automatic(for interval: DateInterval) -> AnalyticsTimeUnit {
        let days = interval.duration / 86_400
        switch days {
        case ...2.1: return .hour
        case ...45.1: return .day
        case ...400: return .week
        case ...(366 * 30): return .month
        default: return .year
        }
    }

    /// How many bars this unit cuts the range into, partial ones at either end included.
    public func barCount(in interval: DateInterval, calendar: Calendar = .current) -> Int {
        guard interval.duration > 0 else { return 0 }
        let first = calendar.dateInterval(of: component, for: interval.start)?.start ?? interval.start
        let last = interval.end.addingTimeInterval(-1)
        let between = calendar.dateComponents([component], from: first, to: last).value(for: component) ?? 0
        return max(0, between) + 1
    }
}

/// The bar length picked for the time charts: Auto, or a day, week, month or year whatever the period.
public enum AnalyticsBarSize: String, CaseIterable, Sendable, Hashable, Identifiable {
    case auto, day, week, month, year

    public var id: String { rawValue }

    /// More bars than this are too thin to read.
    public static let barLimit = 400

    public var unit: AnalyticsTimeUnit? {
        switch self {
        case .auto: return nil
        case .day: return .day
        case .week: return .week
        case .month: return .month
        case .year: return .year
        }
    }

    public var title: String { unit?.title ?? "Auto" }

    /// Auto always fits; a fixed size needs between 2 and `barLimit` bars.
    public func isAvailable(for interval: DateInterval, calendar: Calendar = .current) -> Bool {
        guard let unit else { return true }
        return (2...Self.barLimit).contains(unit.barCount(in: interval, calendar: calendar))
    }

    /// The unit to chart with: this size when it fits the range, otherwise Auto's.
    public func resolvedUnit(for interval: DateInterval, calendar: Calendar = .current) -> AnalyticsTimeUnit {
        if let unit, isAvailable(for: interval, calendar: calendar) { return unit }
        return .automatic(for: interval)
    }
}

/// Which kinds of time count: all of it, focus (Work and Learning), distractions (Leisure and Distraction),
/// or everything but Neutral.
public enum AnalyticsKindFilter: String, CaseIterable, Sendable, Hashable, Identifiable {
    case all, focus, distractions, withoutNeutral

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "All kinds"
        case .focus: return "Focus"
        case .distractions: return "Distractions"
        case .withoutNeutral: return "Without neutral"
        }
    }

    public var detail: String {
        switch self {
        case .all: return "Every kind of time"
        case .focus: return "Work and Learning"
        case .distractions: return "Leisure and Distraction"
        case .withoutNeutral: return "Everything but Neutral"
        }
    }

    public func includes(_ kind: CategoryKind) -> Bool {
        switch self {
        case .all: return true
        case .focus: return kind == .work || kind == .learning
        case .distractions: return kind == .leisure || kind == .distraction
        case .withoutNeutral: return kind != .neutral
        }
    }

    public var kinds: [CategoryKind] { CategoryKind.allCases.filter(includes) }
}

/// What to build: the period, the one it is compared with, the bar length and the filters.
public struct AnalyticsQuery: Sendable, Hashable {
    public var interval: DateInterval
    public var comparison: DateInterval
    public var unit: AnalyticsTimeUnit
    public var deviceKind: DeviceKind?
    public var kinds: AnalyticsKindFilter
    public var includeSampleData: Bool
    public var goals: FocusGoals
    /// The moment the query was made: days after it have not happened yet.
    public var now: Date

    public init(
        interval: DateInterval,
        comparison: DateInterval,
        unit: AnalyticsTimeUnit,
        deviceKind: DeviceKind? = nil,
        kinds: AnalyticsKindFilter = .all,
        includeSampleData: Bool = true,
        goals: FocusGoals = .standard,
        now: Date = .now
    ) {
        self.interval = interval
        self.comparison = comparison
        self.unit = unit
        self.deviceKind = deviceKind
        self.kinds = kinds
        self.includeSampleData = includeSampleData
        self.goals = goals
        self.now = now
    }

    /// A period compared like the Overview compares it: with the previous one, cut at the same point while it runs.
    public init(
        period: BriefPeriod,
        barSize: AnalyticsBarSize = .auto,
        deviceKind: DeviceKind? = nil,
        kinds: AnalyticsKindFilter = .all,
        includeSampleData: Bool = true,
        goals: FocusGoals = .standard,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        let interval = period.interval(now: now, calendar: calendar)
        self.init(
            interval: interval,
            comparison: period.comparisonInterval(now: now, calendar: calendar),
            unit: barSize.resolvedUnit(for: interval, calendar: calendar),
            deviceKind: deviceKind,
            kinds: kinds,
            includeSampleData: includeSampleData,
            goals: goals,
            now: now
        )
    }

    /// Everything to read: the comparison period through the end of this one.
    public var fetchInterval: DateInterval {
        DateInterval(start: min(interval.start, comparison.start), end: max(interval.end, comparison.end))
    }
}

// MARK: - Insights

public struct AnalyticsInsights: Sendable {
    /// Time by kind and the measures built on it, for a whole period, one bar or one day.
    public struct Measures: Sendable, Hashable {
        public var work: TimeInterval = 0
        public var learning: TimeInterval = 0
        public var leisure: TimeInterval = 0
        public var distraction: TimeInterval = 0
        public var neutral: TimeInterval = 0
        /// Time with at least one device in use: overlaps count once.
        public var wallClock: TimeInterval = 0
        /// Focus in stretches long enough to be deep work (`AnalyticsEngine.deepWorkMinimumDuration`).
        public var deepWork: TimeInterval = 0
        /// The time as the focus score counts it, each minute once over all devices. Filled for periods and days.
        public var attention = FocusDay()
        /// The day's score, or a period's average (`periodScore`); nil when there is none.
        public var score: Double?
        /// Changes of app or site within 10 minutes on one device.
        public var switches: Int = 0

        public init() {}

        public func duration(_ kind: CategoryKind) -> TimeInterval {
            switch kind {
            case .work: return work
            case .learning: return learning
            case .leisure: return leisure
            case .distraction: return distraction
            case .neutral: return neutral
            }
        }

        mutating func add(_ kind: CategoryKind, _ seconds: TimeInterval) {
            switch kind {
            case .work: work += seconds
            case .learning: learning += seconds
            case .leisure: leisure += seconds
            case .distraction: distraction += seconds
            case .neutral: neutral += seconds
            }
        }

        /// Every device's time added up, as the Overview counts it.
        public var tracked: TimeInterval { work + learning + leisure + distraction + neutral }
        /// Work and Learning screen time, each device counted.
        public var focus: TimeInterval { work + learning }

        public var switchesPerHour: Double {
            wallClock > 0 ? Double(switches) / max(0.25, wallClock / 3600) : 0
        }

        /// The Overview's focus score, 0 to 100; 0 when there is none.
        public var focusScore: Int { score.map { Int($0.rounded()) } ?? 0 }
    }

    /// One bar of a time chart.
    public struct Bucket: Sendable, Hashable, Identifiable {
        public var id: Date { start }
        /// The whole calendar unit the bar stands for: where it sits on the axis.
        public var start: Date
        public var end: Date
        /// The part of the unit inside the period: the first and last bars can be partial.
        public var interval: DateInterval
        public var measures: Measures
        public var byDevice: [DeviceKind: TimeInterval]
        /// Time per category ID, only categories with time.
        public var byCategory: [String: TimeInterval]

        public var isPartial: Bool { interval.start > start || interval.end < end }
    }

    public struct Day: Sendable, Hashable, Identifiable {
        public var id: Date { start }
        public var start: Date
        public var measures: Measures
    }

    public struct App: Sendable, Hashable, Identifiable {
        /// "web:github.com" or "app:xcode": one row per app, and per site opened in a browser.
        public var id: String
        public var name: String
        public var bundleID: String
        public var domain: String?
        public var isWebsite: Bool
        /// The category it spent most of its time in.
        public var category: CategoryDescriptor
        public var duration: TimeInterval
        public var share: Double
        public var sessions: Int
        public var previousDuration: TimeInterval
        public var byDevice: [DeviceKind: TimeInterval]

        public var averageSession: TimeInterval { sessions > 0 ? duration / Double(sessions) : 0 }
        /// 0.12 is 12% more than in the period before; nil when it had no time then.
        public var change: Double? { previousDuration > 0 ? (duration - previousDuration) / previousDuration : nil }
        public var deviceKinds: [DeviceKind] { DeviceKind.allCases.filter { (byDevice[$0] ?? 0) > 0 } }
    }

    public struct Category: Sendable, Hashable, Identifiable {
        public var id: String { category.id }
        public var category: CategoryDescriptor
        public var duration: TimeInterval
        public var share: Double
        public var sessions: Int
        public var previousDuration: TimeInterval
        public var byDevice: [DeviceKind: TimeInterval]

        public var change: Double? { previousDuration > 0 ? (duration - previousDuration) / previousDuration : nil }
    }

    public struct Device: Sendable, Hashable, Identifiable {
        public var id: DeviceKind { kind }
        public var kind: DeviceKind
        public var duration: TimeInterval
        public var share: Double
        public var focus: TimeInterval
        public var previousDuration: TimeInterval
        /// The devices of this kind with time, busiest first: "MacBook Pro", "Mac mini".
        public var names: [String]

        public var change: Double? { previousDuration > 0 ? (duration - previousDuration) / previousDuration : nil }
    }

    /// One hour of one weekday, added up over the period.
    public struct HeatCell: Sendable, Hashable, Identifiable {
        public var id: Int { (weekday - 1) * 24 + hour }
        /// Foundation's weekday: 1 is Sunday, 7 Saturday.
        public var weekday: Int
        public var hour: Int
        public var total: TimeInterval
        public var focus: TimeInterval
        public var distraction: TimeInterval
    }

    /// Focus sessions: runs of work-block time (focus timer on), less than 2 minutes apart. Breaks are not sessions.
    public struct FocusSessions: Sendable, Hashable {
        public var count = 0
        public var total: TimeInterval = 0
        public var longest: DateInterval?
        /// Index `weekday - 1`, Sunday first.
        public var countByWeekday = [Int](repeating: 0, count: 7)
        public var totalByWeekday = [TimeInterval](repeating: 0, count: 7)

        public init() {}

        public var average: TimeInterval { count > 0 ? total / Double(count) : 0 }
    }

    /// The longest deep-work stretch, and the app it was mostly in.
    public struct Block: Sendable, Hashable {
        public var interval: DateInterval
        public var appName: String
    }

    /// A run of days in a row that each reach a goal.
    public struct Streak: Sendable, Hashable {
        public var days = 0
        /// The first and last day of the run.
        public var first: Date?
        public var last: Date?

        public init(days: Int = 0, first: Date? = nil, last: Date? = nil) {
            self.days = days
            self.first = first
            self.last = last
        }
    }

    public var query: AnalyticsQuery
    public var current: Measures
    public var previous: Measures
    public var buckets: [Bucket]
    public var days: [Day]
    /// Every app and site with time, busiest first.
    public var apps: [App]
    public var categories: [Category]
    public var devices: [Device]
    /// 7 × 24 cells, Sunday first.
    public var heatmap: [HeatCell]
    /// How many of each weekday the period has had so far (index `weekday - 1`), to turn totals into averages.
    public var weekdayCounts: [Int]
    public var sessions: FocusSessions
    public var previousSessions: FocusSessions
    public var deepWorkBlocks: Int
    public var longestBlock: Block?

    /// Nothing tracked in the period and no focus sessions.
    public var isEmpty: Bool { current.tracked == 0 && sessions.count == 0 }

    /// The days that have begun, up to the end of the period.
    public var daysSoFar: ArraySlice<Day> {
        let cutoff = min(query.now, query.interval.end)
        let count = days.firstIndex { $0.start >= cutoff } ?? days.count
        return days.prefix(count)
    }

    /// The day with the most focus time.
    public var bestDay: Day? {
        daysSoFar.filter { $0.measures.attention.focus > 0 }.max { $0.measures.attention.focus < $1.measures.attention.focus }
    }

    /// Days in a row with at least `minimumDeepWork` of deep work: the run reaching the end of the period
    /// (today does not break it before it is over) and the longest one.
    public func streaks(minimumDeepWork: TimeInterval) -> (current: Streak, longest: Streak) {
        let days = Array(daysSoFar)
        let reached = days.map { $0.measures.deepWork >= max(1, minimumDeepWork) }

        var longest = Streak()
        var run = Streak()
        for (day, met) in zip(days, reached) {
            if met {
                run = Streak(days: run.days + 1, first: run.first ?? day.start, last: day.start)
                if run.days > longest.days { longest = run }
            } else {
                run = Streak()
            }
        }

        var current = Streak()
        var index = days.count - 1
        // A day still under way counts once it reaches the goal, and never breaks the run before it ends.
        if index >= 0, !reached[index], query.now < query.interval.end, days[index].start <= query.now {
            index -= 1
        }
        while index >= 0, reached[index] {
            current = Streak(days: current.days + 1, first: days[index].start, last: current.last ?? days[index].start)
            index -= 1
        }
        return (current, longest)
    }

    /// Builds insights from records in any order (sorted here). The app streams them through a `Builder` instead.
    public static func compute(
        records: [ActivityRecord],
        categories: [CategoryDescriptor],
        query: AnalyticsQuery,
        calendar: Calendar = .current
    ) -> AnalyticsInsights {
        var builder = Builder(query: query, categories: categories, calendar: calendar)
        for record in records.sorted(by: { ($0.startDate, $0.id) < ($1.startDate, $1.id) }) {
            builder.add(record)
        }
        return builder.finish()
    }
}

// MARK: - Builder

extension AnalyticsInsights {
    /// Takes records oldest first (by start), one at a time, and keeps only running totals.
    public struct Builder {
        private let query: AnalyticsQuery
        private let fetch: DateInterval
        private var lookup: AnalyticsLookup
        private var current: AnalyticsAccumulator
        private var previous: AnalyticsAccumulator
        private var coverage = FocusEntryCoverage.Stream()
        private var currentAttention: FocusAttention
        private var previousAttention: FocusAttention
        private let calendar: Calendar
        /// Days from before tracking was complete are no comparison.
        private let countedFrom: Date

        public init(query: AnalyticsQuery, categories: [CategoryDescriptor], calendar: Calendar = .current) {
            self.query = query
            fetch = query.fetchInterval
            lookup = AnalyticsLookup(categories: categories, kinds: query.kinds)
            currentAttention = FocusAttention(interval: query.interval, categories: categories, calendar: calendar)
            previousAttention = FocusAttention(interval: query.comparison, categories: categories, calendar: calendar)
            self.calendar = calendar
            countedFrom = query.goals.countedFrom(calendar: calendar) ?? .distantPast
            current = AnalyticsAccumulator(interval: query.interval, unit: query.unit, detailed: true, now: query.now, categoryCount: lookup.categories.count, calendar: calendar)
            previous = AnalyticsAccumulator(interval: query.comparison, unit: query.unit, detailed: false, now: query.now, categoryCount: lookup.categories.count, calendar: calendar)
        }

        public mutating func add(_ raw: ActivityRecord) {
            if !query.includeSampleData && raw.isSampleData { return }
            let clampToNow = fetch.start <= query.now && query.now < fetch.end
            let effectiveEnd = clampToNow ? min(fetch.end, query.now) : fetch.end
            guard raw.endDate > fetch.start, raw.startDate < effectiveEnd else { return }
            var record = raw
            if clampToNow && record.endDate > effectiveEnd { record.endDate = effectiveEnd }
            guard record.endDate > record.startDate else { return }

            let counts = query.deviceKind.map { record.deviceKind == $0 } ?? true
            if FocusEntry.isEntry(record) {
                currentAttention.addEntryContext(from: record.startDate, to: record.endDate)
                if record.startDate >= countedFrom { previousAttention.addEntryContext(from: record.startDate, to: record.endDate) }
            }
            // Focus sessions are spans of the timer: whole entries and work blocks, in start order.
            if counts && record.isWorkBlock {
                current.addWorkBlock(from: record.startDate, to: record.endDate)
                if record.startDate >= countedFrom { previous.addWorkBlock(from: record.startDate, to: record.endDate) }
            }
            // Time: entries only where no device has anything else (and surviving silence limits), still in start order.
            if coverage.add(record, counts: counts) { emit(record, counts: counts) }
            while let held = coverage.nextItem() { emit(held.record, counts: held.counts) }
        }

        private mutating func emit(_ record: ActivityRecord, counts: Bool) {
            currentAttention.add(record, counts: counts)
            if record.startDate >= countedFrom { previousAttention.add(record, counts: counts) }
            if counts { count(record) }
        }

        private mutating func count(_ record: ActivityRecord) {
            let info = lookup.info(for: record)
            current.add(info)
            if record.startDate >= countedFrom { previous.add(info) }
        }

        public mutating func finish() -> AnalyticsInsights {
            coverage.finish()
            while let held = coverage.nextItem() { emit(held.record, counts: held.counts) }
            current.flush()
            previous.flush()
            currentAttention.finish()
            previousAttention.finish()
            current.take(currentAttention, goals: query.goals, calendar: calendar)
            previous.take(previousAttention, goals: query.goals, calendar: calendar)
            let categories = lookup.categories
            let before = previous

            let apps = current.apps.map { key, tally in
                App(
                    id: key,
                    name: tally.name,
                    bundleID: tally.bundleID,
                    domain: tally.domain,
                    isWebsite: tally.isWebsite,
                    category: categories[tally.primaryCategory],
                    duration: tally.duration,
                    share: current.totals.tracked > 0 ? tally.duration / current.totals.tracked : 0,
                    sessions: tally.sessions,
                    previousDuration: before.apps[key]?.duration ?? 0,
                    byDevice: Self.devices(tally.devices)
                )
            }
            .sorted { $0.duration != $1.duration ? $0.duration > $1.duration : $0.id < $1.id }

            let byCategory = categories.indices.compactMap { index -> Category? in
                let duration = current.categoryDurations[index]
                guard duration > 0 else { return nil }
                return Category(
                    category: categories[index],
                    duration: duration,
                    share: current.totals.tracked > 0 ? duration / current.totals.tracked : 0,
                    sessions: current.categorySessions[index],
                    previousDuration: before.categoryDurations[index],
                    byDevice: Self.devices(current.categoryDevices[index])
                )
            }
            .sorted { $0.duration != $1.duration ? $0.duration > $1.duration : $0.category.sortOrder < $1.category.sortOrder }

            let devices = DeviceKind.allCases.compactMap { kind -> Device? in
                let slot = kind.sortOrder
                let duration = current.deviceDurations[slot]
                let earlier = before.deviceDurations[slot]
                guard duration > 0 || earlier > 0 else { return nil }
                let names = current.deviceNames
                    .compactMap { $0 }
                    .filter { $0.kind == slot }
                    .sorted { $0.duration > $1.duration }
                    .map(\.name)
                return Device(
                    kind: kind,
                    duration: duration,
                    share: current.totals.tracked > 0 ? duration / current.totals.tracked : 0,
                    focus: current.deviceFocus[slot],
                    previousDuration: earlier,
                    names: names
                )
            }

            var heatmap: [HeatCell] = []
            heatmap.reserveCapacity(168)
            for weekday in 1...7 {
                for hour in 0..<24 {
                    let cell = ((weekday - 1) * 24 + hour) * 3
                    heatmap.append(HeatCell(weekday: weekday, hour: hour, total: current.heat[cell], focus: current.heat[cell + 1], distraction: current.heat[cell + 2]))
                }
            }

            return AnalyticsInsights(
                query: query,
                current: current.totals,
                previous: before.totals,
                buckets: current.buckets(categories: categories),
                days: current.dayList(),
                apps: apps,
                categories: byCategory,
                devices: devices,
                heatmap: heatmap,
                weekdayCounts: current.weekdayCounts(),
                sessions: current.sessions,
                previousSessions: before.sessions,
                deepWorkBlocks: current.blockCount,
                longestBlock: current.longestBlock
            )
        }

        fileprivate static func devices(_ durations: SIMD3<Double>) -> [DeviceKind: TimeInterval] {
            var result: [DeviceKind: TimeInterval] = [:]
            for kind in DeviceKind.allCases where durations[kind.sortOrder] > 0 {
                result[kind] = durations[kind.sortOrder]
            }
            return result
        }
    }
}

// MARK: - Accumulation

/// Consecutive slots given by their edges, so placing a span costs a binary search, not calendar maths.
struct AnalyticsSlots: Sendable {
    let edges: [Date]
    /// The edges as seconds: comparing them costs no calls into Foundation, and this runs for every record.
    private let seconds: [TimeInterval]

    init(edges: [Date]) {
        self.edges = edges
        seconds = edges.map(\.timeIntervalSinceReferenceDate)
    }

    var count: Int { max(0, edges.count - 1) }

    /// The slot holding `date`, or nil outside them all.
    func index(of date: Date) -> Int? {
        let time = date.timeIntervalSinceReferenceDate
        guard count > 0, time >= seconds[0], time < seconds[count] else { return nil }
        var low = 0
        var high = count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if seconds[mid] <= time { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// Calls `body` with the slot, start and end of each part of `start..<end` inside the slots.
    func forEachSlice(from start: Date, to end: Date, _ body: (Int, Date, Date) -> Void) {
        guard count > 0, end > start else { return }
        let from = max(start, edges[0])
        guard var slot = index(of: from) else { return }
        var cursor = from
        while slot < count && cursor < end {
            let sliceEnd = min(end, edges[slot + 1])
            if sliceEnd > cursor { body(slot, cursor, sliceEnd) }
            cursor = sliceEnd
            slot += 1
        }
    }
}

/// What the accumulators need to know about a record, worked out once for both periods.
struct AnalyticsRecordInfo {
    var start: Date
    var end: Date
    var kind: CategoryKind
    var category: Int
    var device: Int
    /// The device's place among those met so far: per-device state is kept in arrays by it.
    var deviceSlot: Int
    var deviceName: String
    var appKey: String
    var isWebsite: Bool
    var displayName: String
    var bundleID: String
    var domain: String?
    var appName: String
    /// Lowercased, to compare apps the way context switches are counted, and the domain as stored.
    var switchBundle: String
    var switchName: String
    var switchDomain: String
    /// Passes the kind filter.
    var counts: Bool
    /// A focus entry's uncovered time: no app or site, so no context switch.
    var isEntry: Bool
    /// Counts as a session of its app and category: anything but a later part of a cut entry.
    var startsSession: Bool
}

/// Categories by index and caches for the per-record string work (keys, lowercasing, browser checks).
struct AnalyticsLookup {
    let categories: [CategoryDescriptor]
    private let index: [String: Int]
    private let fallback: Int
    private let kinds: AnalyticsKindFilter
    private var appKeys: [String: String] = [:]
    private var webKeys: [String: String] = [:]
    private var lowered: [String: String] = [:]
    private var browserBundles: [String: Bool] = [:]
    private var browserNames: [String: Bool] = [:]

    init(categories: [CategoryDescriptor], kinds: AnalyticsKindFilter) {
        var list = categories
        if !list.contains(where: { $0.id == DefaultCatalog.uncategorizedID }) {
            list.append(CategoryDescriptor(id: DefaultCatalog.uncategorizedID, name: "Uncategorized", symbol: "questionmark.circle", colorHex: "#808080", kind: .neutral, sortOrder: 99, isSystem: true))
        }
        var index: [String: Int] = [:]
        for (position, category) in list.enumerated() where index[category.id] == nil {
            index[category.id] = position
        }
        self.categories = list
        self.index = index
        self.fallback = index[DefaultCatalog.uncategorizedID] ?? 0
        self.kinds = kinds
    }

    mutating func info(for record: ActivityRecord) -> AnalyticsRecordInfo {
        let category = index[record.categoryID] ?? fallback
        let kind = categories[category].kind
        var key: String?
        var isWebsite = false
        var displayName = record.appName
        if let domain = record.domain, isBrowser(record), let web = webKey(domain) {
            key = web
            isWebsite = true
            displayName = String(web.dropFirst(4))
        }
        return AnalyticsRecordInfo(
            start: record.startDate,
            end: record.endDate,
            kind: kind,
            category: category,
            device: record.deviceKind.sortOrder,
            deviceSlot: deviceSlot(record.deviceID),
            deviceName: record.deviceName,
            appKey: key ?? appKey(record.appName),
            isWebsite: isWebsite,
            displayName: displayName,
            bundleID: record.bundleID,
            domain: isWebsite ? displayName : record.domain,
            appName: record.appName,
            switchBundle: lower(record.bundleID),
            switchName: lower(record.appName),
            switchDomain: record.domain ?? "",
            counts: kinds.includes(kind),
            isEntry: FocusEntry.isEntry(record),
            startsSession: !FocusEntryCoverage.isLaterPart(record)
        )
    }

    /// Device IDs by slot. There are a handful: a look along them beats hashing the ID for every record.
    private var deviceIDs: [String] = []
    private var lastDeviceSlot = 0

    private mutating func deviceSlot(_ id: String) -> Int {
        if lastDeviceSlot < deviceIDs.count, deviceIDs[lastDeviceSlot] == id { return lastDeviceSlot }
        if let slot = deviceIDs.firstIndex(of: id) {
            lastDeviceSlot = slot
        } else {
            deviceIDs.append(id)
            lastDeviceSlot = deviceIDs.count - 1
        }
        return lastDeviceSlot
    }

    private mutating func lower(_ text: String) -> String {
        if let cached = lowered[text] { return cached }
        let value = text.lowercased()
        lowered[text] = value
        return value
    }

    private mutating func appKey(_ name: String) -> String {
        if let cached = appKeys[name] { return cached }
        let value = "app:" + name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        appKeys[name] = value
        return value
    }

    /// "web:github.com", or nil for an empty domain.
    private mutating func webKey(_ domain: String) -> String? {
        if let cached = webKeys[domain] { return cached.isEmpty ? nil : cached }
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let value = trimmed.isEmpty ? "" : "web:" + trimmed
        webKeys[domain] = value
        return value.isEmpty ? nil : value
    }

    // The same browsers the Overview splits into sites (AnalyticsEngine's list).
    private static let browserBundleIDs: Set<String> = [
        "com.officecommun.search",
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.apple.mobilesafari",
        "company.thebrowser.browser",
        "com.google.chrome",
        "com.google.chrome.canary",
        "com.brave.browser",
        "com.microsoft.edgemac",
        "com.kagi.kagimacos",
        "com.vivaldi.vivaldi",
        "com.operasoftware.opera",
        "org.mozilla.firefox"
    ]

    private mutating func isBrowser(_ record: ActivityRecord) -> Bool {
        let bundle: Bool
        if let cached = browserBundles[record.bundleID] {
            bundle = cached
        } else {
            bundle = Self.browserBundleIDs.contains(record.bundleID.lowercased())
            browserBundles[record.bundleID] = bundle
        }
        if bundle { return true }
        if let cached = browserNames[record.appName] { return cached }
        let name = record.appName.lowercased()
        let value = name == "search" || name == "safari" || name == "arc" || name.contains("chrome") || name.contains("brave") || name.contains("firefox") || name == "orion"
        browserNames[record.appName] = value
        return value
    }
}

struct AnalyticsAppTally {
    var name: String
    var nameEnd: Date
    let bundleID: String
    let domain: String?
    let isWebsite: Bool
    var duration: TimeInterval = 0
    var sessions = 0
    var categories: [Int: TimeInterval] = [:]
    var devices = SIMD3<Double>()

    init(_ info: AnalyticsRecordInfo, end: Date) {
        name = info.displayName
        nameEnd = end
        bundleID = info.bundleID
        domain = info.domain
        isWebsite = info.isWebsite
    }

    mutating func record(_ info: AnalyticsRecordInfo, end: Date, duration seconds: TimeInterval, detailed: Bool) {
        duration += seconds
        if info.startsSession { sessions += 1 }
        guard detailed else { return }
        categories[info.category, default: 0] += seconds
        devices[info.device] += seconds
        // Apps keep the name they were last seen with; sites are their domain.
        if !isWebsite, end >= nameEnd {
            name = info.displayName
            nameEnd = end
        }
    }

    var primaryCategory: Int {
        categories.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? 0
    }
}

/// One period's running totals. The comparison period skips what is only shown for the current one.
struct AnalyticsAccumulator {
    /// Records closer than this on one device are one session of focus.
    static let sessionBridge: TimeInterval = 120
    static let switchWindow: TimeInterval = 600

    let interval: DateInterval
    let detailed: Bool
    let now: Date
    let categoryCount: Int

    // Bars
    let bars: AnalyticsSlots
    let barStarts: [Date]
    let barEnds: [Date]
    var barMeasures: [AnalyticsInsights.Measures]
    var barDevices: [SIMD3<Double>]
    var barCategories: [Double]

    // Days
    let days: AnalyticsSlots
    let dayWeekdays: [Int]
    /// 24 hours of 3600 s from midnight, so the hour is plain arithmetic.
    let dayRegular: [Bool]
    var dayMeasures: [AnalyticsInsights.Measures]
    let calendar: Calendar

    var totals = AnalyticsInsights.Measures()

    // Running stretches, closed when a later record starts past them.
    private var union: (start: Date, end: Date)?
    /// The app of each piece of focus, to name the longest stretch. Only the current period's.
    private var focusApps: [(start: Date, end: Date, name: String)] = []
    private var session: (start: Date, end: Date)?
    /// By device slot.
    private var lastOnDevice: [(end: Date, bundle: String, name: String, domain: String)?] = []

    // Breakdowns
    var apps: [String: AnalyticsAppTally] = [:]
    var categoryDurations: [TimeInterval]
    var categorySessions: [Int]
    var categoryDevices: [SIMD3<Double>]
    var deviceDurations = SIMD3<Double>()
    var deviceFocus = SIMD3<Double>()
    /// By device slot: each device's kind, latest name and time.
    var deviceNames: [(kind: Int, name: String, end: Date, duration: TimeInterval)?] = []
    /// 7 × 24 cells of (total, focus, distraction).
    var heat: [TimeInterval]
    var sessions = AnalyticsInsights.FocusSessions()
    var blockCount = 0
    var longestBlock: AnalyticsInsights.Block?

    init(interval: DateInterval, unit: AnalyticsTimeUnit, detailed: Bool, now: Date, categoryCount: Int, calendar: Calendar) {
        self.interval = interval
        self.detailed = detailed
        self.now = now
        self.categoryCount = categoryCount
        self.calendar = calendar

        var starts: [Date] = []
        var ends: [Date] = []
        var edges = [interval.start]
        // Only the current period is charted.
        if detailed && interval.duration > 0 {
            var cursor = calendar.dateInterval(of: unit.component, for: interval.start)?.start ?? interval.start
            while cursor < interval.end && starts.count < 1_000 {
                guard let next = calendar.date(byAdding: unit.component, value: 1, to: cursor), next > cursor else { break }
                starts.append(cursor)
                ends.append(next)
                edges.append(min(next, interval.end))
                cursor = next
            }
        }
        bars = AnalyticsSlots(edges: edges)
        barStarts = starts
        barEnds = ends
        barMeasures = Array(repeating: AnalyticsInsights.Measures(), count: starts.count)
        barDevices = Array(repeating: SIMD3<Double>(), count: detailed ? starts.count : 0)
        barCategories = Array(repeating: 0, count: detailed ? starts.count * categoryCount : 0)

        if detailed && interval.duration > 0 {
            let starts = DayBoundaries(covering: interval, calendar: calendar).starts
            days = AnalyticsSlots(edges: starts)
            dayWeekdays = starts.dropLast().map { calendar.component(.weekday, from: $0) }
            dayRegular = zip(starts, starts.dropFirst()).map { start, end in
                end.timeIntervalSince(start) == 86_400 && calendar.component(.hour, from: start) == 0
            }
        } else {
            days = AnalyticsSlots(edges: [])
            dayWeekdays = []
            dayRegular = []
        }
        dayMeasures = Array(repeating: AnalyticsInsights.Measures(), count: days.count)

        categoryDurations = Array(repeating: 0, count: categoryCount)
        categorySessions = Array(repeating: 0, count: categoryCount)
        categoryDevices = Array(repeating: SIMD3<Double>(), count: detailed ? categoryCount : 0)
        heat = Array(repeating: 0, count: detailed ? 7 * 24 * 3 : 0)
    }

    mutating func add(_ info: AnalyticsRecordInfo) {
        let start = max(info.start, interval.start)
        let end = min(info.end, interval.end)
        // Like the Overview: clipped to the period, and at least a second long.
        guard end > start else { return }
        let duration = end.timeIntervalSince(start)
        guard duration >= 1 else { return }

        guard info.counts else { return }

        totals.add(info.kind, duration)
        let detailed = detailed
        let categoryCount = categoryCount
        bars.forEachSlice(from: start, to: end) { slot, from, to in
            let seconds = to.timeIntervalSince(from)
            barMeasures[slot].add(info.kind, seconds)
            if detailed {
                barDevices[slot][info.device] += seconds
                barCategories[slot * categoryCount + info.category] += seconds
            }
        }
        if detailed {
            let kind = info.kind
            days.forEachSlice(from: start, to: end) { day, from, to in
                dayMeasures[day].add(kind, to.timeIntervalSince(from))
                addHeat(day: day, from: from, to: to, kind: kind)
            }
        }

        extendUnion(start, end)
        if detailed && info.kind.isProductive { focusApps.append((start, end, info.appName)) }
        if !info.isEntry { countSwitch(info, start: start, end: end) }

        apps[info.appKey, default: AnalyticsAppTally(info, end: end)].record(info, end: end, duration: duration, detailed: detailed)
        categoryDurations[info.category] += duration
        if info.startsSession { categorySessions[info.category] += 1 }
        deviceDurations[info.device] += duration
        guard detailed else { return }
        categoryDevices[info.category][info.device] += duration
        if info.kind.isProductive { deviceFocus[info.device] += duration }
        let slot = info.deviceSlot
        if slot >= deviceNames.count { deviceNames += repeatElement(nil, count: slot + 1 - deviceNames.count) }
        if var device = deviceNames[slot] {
            device.duration += duration
            if end >= device.end {
                device.name = info.deviceName
                device.end = end
            }
            deviceNames[slot] = device
        } else {
            deviceNames[slot] = (info.device, info.deviceName, end, duration)
        }
    }

    /// A work-block record, whole: focus sessions are spans of the timer, so they ignore the kind filter and take
    /// entries as they ran, apps under them or not. Handed over in start order, apart from `add`.
    mutating func addWorkBlock(from: Date, to: Date) {
        let start = max(from, interval.start)
        let end = min(to, interval.end)
        guard end > start, end.timeIntervalSince(start) >= 1 else { return }
        extendSession(start, end)
    }

    /// Closes the stretches still open once every record is in.
    mutating func flush() {
        if let union { closeUnion(union) }
        if let session { closeSession(session) }
        union = nil
        session = nil
    }

    // MARK: Heat

    private mutating func addHeat(day: Int, from: Date, to: Date, kind: CategoryKind) {
        let weekday = dayWeekdays[day] - 1
        let focus = kind.isProductive
        let distraction = kind == .distraction
        var cursor = from
        while cursor < to {
            let hour: Int
            let hourEnd: Date
            if dayRegular[day] {
                let midnight = days.edges[day]
                hour = min(23, max(0, Int(cursor.timeIntervalSince(midnight) / 3600)))
                hourEnd = midnight.addingTimeInterval(Double(hour + 1) * 3600)
            } else {
                // A day the clocks change: ask the calendar.
                hour = calendar.component(.hour, from: cursor)
                hourEnd = calendar.dateInterval(of: .hour, for: cursor)?.end ?? to
            }
            let sliceEnd = min(to, max(hourEnd, cursor.addingTimeInterval(1)))
            let seconds = sliceEnd.timeIntervalSince(cursor)
            let cell = (weekday * 24 + hour) * 3
            heat[cell] += seconds
            if focus { heat[cell + 1] += seconds }
            if distraction { heat[cell + 2] += seconds }
            cursor = sliceEnd
        }
    }

    // MARK: Wall clock

    private mutating func extendUnion(_ start: Date, _ end: Date) {
        if let current = union, start <= current.end {
            union = (current.start, max(current.end, end))
        } else {
            if let current = union { closeUnion(current) }
            union = (start, end)
        }
    }

    private mutating func closeUnion(_ span: (start: Date, end: Date)) {
        totals.wallClock += span.end.timeIntervalSince(span.start)
        bars.forEachSlice(from: span.start, to: span.end) { slot, from, to in
            barMeasures[slot].wallClock += to.timeIntervalSince(from)
        }
        days.forEachSlice(from: span.start, to: span.end) { day, from, to in
            dayMeasures[day].wallClock += to.timeIntervalSince(from)
        }
    }

    // MARK: Focus, as the score counts it

    /// The period's attention: each day's, their sum and score, and the deep stretches for the bars and records.
    mutating func take(_ attention: FocusAttention, goals: FocusGoals, calendar: Calendar) {
        let scores = attention.scores(goals: goals, now: now, calendar: calendar)
        totals.attention = attention.days.reduce(FocusDay(), +)
        totals.deepWork = totals.attention.deep
        totals.score = scores.periodScore
        for (index, score) in scores.enumerated() where dayMeasures.indices.contains(index) {
            dayMeasures[index].attention = score.day
            dayMeasures[index].deepWork = score.day.deep
            dayMeasures[index].score = score.score.map { Double($0.value) }
        }
        var longest: FocusStretch?
        for stretch in attention.stretches where stretch.isDeep {
            blockCount += 1
            if stretch.interval.duration > (longest?.interval.duration ?? 0) { longest = stretch }
            for piece in stretch.pieces {
                bars.forEachSlice(from: Date(timeIntervalSinceReferenceDate: piece.from), to: Date(timeIntervalSinceReferenceDate: piece.to)) { slot, from, to in
                    barMeasures[slot].deepWork += to.timeIntervalSince(from)
                }
            }
        }
        if detailed, let interval = longest?.interval {
            var apps: [String: TimeInterval] = [:]
            for piece in focusApps where piece.start < interval.end && piece.end > interval.start {
                apps[piece.name, default: 0] += min(piece.end, interval.end).timeIntervalSince(max(piece.start, interval.start))
            }
            let app = apps.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? "Focus"
            longestBlock = AnalyticsInsights.Block(interval: interval, appName: app)
        }
        focusApps = []
    }

    // MARK: Switches

    private mutating func countSwitch(_ info: AnalyticsRecordInfo, start: Date, end: Date) {
        let device = info.deviceSlot
        if device >= lastOnDevice.count { lastOnDevice += repeatElement(nil, count: device + 1 - lastOnDevice.count) }
        defer { lastOnDevice[device] = (end, info.switchBundle, info.switchName, info.switchDomain) }
        guard let last = lastOnDevice[device], start.timeIntervalSince(last.end) <= Self.switchWindow else { return }
        guard last.bundle != info.switchBundle || last.name != info.switchName || last.domain != info.switchDomain else { return }
        totals.switches += 1
        if let slot = bars.index(of: start) { barMeasures[slot].switches += 1 }
        if let day = days.index(of: start) { dayMeasures[day].switches += 1 }
    }

    // MARK: Focus sessions

    private mutating func extendSession(_ start: Date, _ end: Date) {
        if let current = session, start.timeIntervalSince(current.end) <= Self.sessionBridge {
            session = (current.start, max(current.end, end))
        } else {
            if let current = session { closeSession(current) }
            session = (start, end)
        }
    }

    private mutating func closeSession(_ span: (start: Date, end: Date)) {
        let length = span.end.timeIntervalSince(span.start)
        guard length >= 60 else { return }
        sessions.count += 1
        sessions.total += length
        if length > (sessions.longest?.duration ?? 0) {
            sessions.longest = DateInterval(start: span.start, end: span.end)
        }
        if let day = days.index(of: span.start) {
            let weekday = dayWeekdays[day] - 1
            sessions.countByWeekday[weekday] += 1
            sessions.totalByWeekday[weekday] += length
        }
    }

    // MARK: Results

    func buckets(categories: [CategoryDescriptor]) -> [AnalyticsInsights.Bucket] {
        barStarts.indices.map { slot in
            var byCategory: [String: TimeInterval] = [:]
            if detailed {
                for index in 0..<categoryCount {
                    let seconds = barCategories[slot * categoryCount + index]
                    if seconds > 0 { byCategory[categories[index].id, default: 0] += seconds }
                }
            }
            return AnalyticsInsights.Bucket(
                start: barStarts[slot],
                end: barEnds[slot],
                interval: DateInterval(start: bars.edges[slot], end: bars.edges[slot + 1]),
                measures: barMeasures[slot],
                byDevice: detailed ? AnalyticsInsights.Builder.devices(barDevices[slot]) : [:],
                byCategory: byCategory
            )
        }
    }

    func dayList() -> [AnalyticsInsights.Day] {
        dayMeasures.indices.map { AnalyticsInsights.Day(start: days.edges[$0], measures: dayMeasures[$0]) }
    }

    /// Each weekday's count among the days begun by now.
    func weekdayCounts() -> [Int] {
        var counts = [Int](repeating: 0, count: 7)
        let cutoff = min(now, interval.end)
        for (day, weekday) in dayWeekdays.enumerated() where days.edges[day] < cutoff {
            counts[weekday - 1] += 1
        }
        return counts
    }
}

// MARK: - Remembering a period

public extension BriefPeriod {
    /// A short text that brings the period back with `init?(storageValue:)`, for saving a choice between launches.
    var storageValue: String {
        if case .days(let count) = span { return "days:\(count):\(offset)" }
        if case .range(let range) = span {
            return "range:\(range.start.timeIntervalSinceReferenceDate):\(range.end.timeIntervalSinceReferenceDate):\(offset)"
        }
        for (name, unit) in Self.namedSpans where span == unit {
            return "\(name):\(offset)"
        }
        // Any other kind of period the picker offers is saved by its place in the list.
        if let index = Self.presets.firstIndex(where: { $0.span == span }) {
            return "preset:\(index):\(offset)"
        }
        return "days:30:0"
    }

    init?(storageValue: String) {
        let parts = storageValue.split(separator: ":").map(String.init)
        guard let kind = parts.first, let offset = parts.last.flatMap({ Int($0) }) else { return nil }
        switch (kind, parts.count) {
        case ("days", 3):
            guard let count = Int(parts[1]), count > 0 else { return nil }
            self.init(span: .days(count), offset: offset)
        case ("range", 4):
            guard let start = Double(parts[1]), let end = Double(parts[2]), end > start else { return nil }
            self.init(span: .range(DateInterval(start: Date(timeIntervalSinceReferenceDate: start), end: Date(timeIntervalSinceReferenceDate: end))), offset: offset)
        case ("preset", 3):
            guard let index = Int(parts[1]), Self.presets.indices.contains(index) else { return nil }
            self.init(span: Self.presets[index].span, offset: offset)
        case (_, 2):
            guard let unit = Self.namedSpans.first(where: { $0.0 == kind })?.1 else { return nil }
            self.init(span: unit, offset: offset)
        default:
            return nil
        }
    }

    private static var namedSpans: [(String, Span)] {
        [("day", .day), ("week", .week), ("month", .month), ("year", .year)]
    }
}
