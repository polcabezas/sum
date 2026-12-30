import Foundation

// MARK: - Bucket sizes

extension TimeGranularity: Comparable {
    /// Finest first.
    public static let allSizes: [TimeGranularity] = [.hourly, .daily, .weekly, .monthly, .yearly]

    public static func < (lhs: TimeGranularity, rhs: TimeGranularity) -> Bool {
        lhs.rank < rhs.rank
    }

    private var rank: Int {
        switch self {
        case .hourly: return 0
        case .daily: return 1
        case .weekly: return 2
        case .monthly: return 3
        case .yearly: return 4
        }
    }

    public var calendarUnit: Calendar.Component {
        switch self {
        case .hourly: return .hour
        case .daily: return .day
        case .weekly: return .weekOfYear
        case .monthly: return .month
        case .yearly: return .year
        }
    }

    /// The start of each bucket that covers `interval`, aligned to the calendar (a whole week, month or year
    /// even when the interval starts inside it), then the end of the last one. At most `limit` buckets.
    public func boundaries(covering interval: DateInterval, calendar: Calendar = .current, limit: Int = 2_000) -> [Date] {
        let unit = calendarUnit
        var cursor = calendar.dateInterval(of: unit, for: interval.start)?.start ?? interval.start
        var result = [cursor]
        while cursor < interval.end, result.count <= limit,
              let next = calendar.date(byAdding: unit, value: 1, to: cursor), next > cursor {
            result.append(next)
            cursor = next
        }
        return result
    }

    /// How many buckets cover `interval`, worked out without walking them.
    public func bucketCount(in interval: DateInterval, calendar: Calendar = .current) -> Int {
        guard interval.end > interval.start else { return 0 }
        let unit = calendarUnit
        let start = calendar.dateInterval(of: unit, for: interval.start)?.start ?? interval.start
        let whole = calendar.dateComponents([unit], from: start, to: interval.end).value(for: unit) ?? 0
        let reached = calendar.date(byAdding: unit, value: whole, to: start) ?? interval.end
        return max(1, whole + (reached < interval.end ? 1 : 0))
    }

    /// A bucket's name in a tooltip: "09:00 – 10:00", "Monday 3 Mar", "Week of 3 Mar", "March 2025", "2025".
    /// Days and weeks of another year carry it. `withDay` adds the day to an hour.
    public func title(start: Date, end: Date, withDay: Bool = false, now: Date = .now, calendar: Calendar = .current) -> String {
        let sameYear = calendar.isDate(start, equalTo: now, toGranularity: .year)
        func format(_ date: Date, _ template: String) -> String {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.locale = calendar.locale ?? .current
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate(template)
            return formatter.string(from: date)
        }
        switch self {
        case .hourly:
            let hours = "\(format(start, "jmm")) – \(format(end, "jmm"))"
            return withDay ? "\(format(start, sameYear ? "EEEdMMM" : "EEEdMMMy")), \(hours)" : hours
        case .daily:
            return format(start, sameYear ? "EEEEdMMM" : "EEEEdMMMy")
        case .weekly:
            return "Week of \(format(start, sameYear ? "dMMM" : "dMMMy"))"
        case .monthly:
            return format(start, "MMMMy")
        case .yearly:
            return format(start, "y")
        }
    }
}

// MARK: - Chart options

/// The size of each bar on a chart over time, whatever the period.
public enum ChartBarSize: String, CaseIterable, Sendable, Identifiable {
    case auto, hour, day, week, month, year

    /// More bars than this would be too thin to read or point at.
    public static let maxBars = 400

    public var id: Self { self }

    public init(_ granularity: TimeGranularity) {
        switch granularity {
        case .hourly: self = .hour
        case .daily: self = .day
        case .weekly: self = .week
        case .monthly: self = .month
        case .yearly: self = .year
        }
    }

    /// Nil for Auto.
    public var granularity: TimeGranularity? {
        switch self {
        case .auto: return nil
        case .hour: return .hourly
        case .day: return .daily
        case .week: return .weekly
        case .month: return .monthly
        case .year: return .yearly
        }
    }

    public var title: String {
        switch self {
        case .auto: return "Auto"
        case .hour: return "Hour"
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        case .year: return "Year"
        }
    }

    /// Whether this size draws few enough bars over `interval`. Auto always does.
    public func fits(_ interval: DateInterval, calendar: Calendar = .current) -> Bool {
        guard let granularity else { return true }
        return granularity.bucketCount(in: interval, calendar: calendar) <= Self.maxBars
    }

    /// The bars to draw: `automatic` for Auto, this size when it fits, else the next larger one that does.
    public func resolved(automatic: TimeGranularity, interval: DateInterval, calendar: Calendar = .current) -> TimeGranularity {
        guard let granularity else { return automatic }
        return TimeGranularity.allSizes.first { $0 >= granularity && $0.bucketCount(in: interval, calendar: calendar) <= Self.maxBars } ?? .yearly
    }
}

/// What the bars of a chart are split into.
public enum ChartGrouping: String, CaseIterable, Sendable, Identifiable {
    case kind, category, device, app

    public var id: Self { self }

    public var title: String {
        switch self {
        case .kind: return "Kind"
        case .category: return "Category"
        case .device: return "Device"
        case .app: return "App"
        }
    }
}

/// Which kinds of time a chart shows.
public enum KindFilter: String, CaseIterable, Sendable, Identifiable {
    case all, focus, distractions, withoutNeutral

    public var id: Self { self }

    public var title: String {
        switch self {
        case .all: return "All"
        case .focus: return "Focus"
        case .distractions: return "Distractions"
        case .withoutNeutral: return "Without neutral"
        }
    }

    /// The kinds it keeps, in words.
    public var detail: String {
        switch self {
        case .all: return "Every kind"
        case .focus: return "Work and learning"
        case .distractions: return "Leisure and distraction"
        case .withoutNeutral: return "All but neutral"
        }
    }

    public var kinds: Set<CategoryKind> {
        switch self {
        case .all: return Set(CategoryKind.allCases)
        case .focus: return [.work, .learning]
        case .distractions: return [.leisure, .distraction]
        case .withoutNeutral: return [.work, .learning, .leisure, .distraction]
        }
    }

    public func includes(_ kind: CategoryKind) -> Bool {
        self == .all || kinds.contains(kind)
    }
}

// MARK: - Time table

/// A period's time in fine slots (hours when hour bars fit the period, else days), each labelled with its
/// category, device and app or site. A chart rebuckets and regroups it without going back to the records,
/// and it stays small: one entry per slot and label that has time, not one per session.
public struct TimeTable: Sendable {
    public struct App: Sendable, Hashable, Identifiable {
        /// "web:github.com" or "app:xcode", as the top apps and sites name it.
        public var id: String
        public var name: String
        public var bundleID: String
        public var domain: String?
        public var isWebsite: Bool { id.hasPrefix("web:") }
    }

    struct Cell: Sendable {
        var slot: Int32
        var category: Int16
        var device: Int8
        var app: Int32
        var seconds: Double
    }

    private struct Key: Hashable {
        var slot: Int32
        var category: Int16
        var device: Int8
        var app: Int32
    }

    public let interval: DateInterval
    /// The finest bars the table can draw.
    public let resolution: TimeGranularity
    /// Slot starts, then the end of the last slot.
    let slots: [Date]
    public let categories: [CategoryDescriptor]
    public let apps: [App]
    /// In slot order.
    let cells: [Cell]

    public var isEmpty: Bool { cells.isEmpty }

    /// From records already clamped to `interval` and filtered to the devices shown.
    public init(records: [ActivityRecord], interval: DateInterval, categories: [CategoryDescriptor], calendar: Calendar = .current) {
        self.interval = interval
        resolution = TimeGranularity.hourly.bucketCount(in: interval, calendar: calendar) <= ChartBarSize.maxBars ? .hourly : .daily
        let slots = resolution.boundaries(covering: interval, calendar: calendar, limit: 20_000)
        self.slots = slots

        var categories = categories
        var categoryIndex: [String: Int16] = [:]
        for (i, category) in categories.enumerated() where categoryIndex[category.id] == nil {
            categoryIndex[category.id] = Int16(i)
        }
        let uncategorized: Int16
        if let index = categoryIndex[DefaultCatalog.uncategorizedID] {
            uncategorized = index
        } else {
            uncategorized = Int16(categories.count)
            categories.append(CategoryDescriptor(
                id: DefaultCatalog.uncategorizedID, name: "Uncategorized", symbol: "questionmark.circle",
                colorHex: "#808080", kind: .neutral, sortOrder: 99, isSystem: true
            ))
        }
        self.categories = categories

        var apps: [App] = []
        var lastSeen: [Date] = []
        var appIndex: [String: Int32] = [:]
        var sums: [Key: Double] = [:]
        let finder = SlotFinder(starts: slots)
        for r in records {
            let key = AnalyticsEngine.appAndSiteKey(r)
            let app: Int32
            if let index = appIndex[key] {
                app = index
                // Named like the top apps: a site by its domain, an app by its latest name.
                if !apps[Int(index)].isWebsite, r.endDate > lastSeen[Int(index)] {
                    apps[Int(index)].name = r.appName
                    apps[Int(index)].bundleID = r.bundleID
                    lastSeen[Int(index)] = r.endDate
                }
            } else {
                app = Int32(apps.count)
                appIndex[key] = app
                let isWebsite = key.hasPrefix("web:")
                apps.append(App(id: key, name: isWebsite ? String(key.dropFirst(4)) : r.appName, bundleID: r.bundleID, domain: isWebsite ? String(key.dropFirst(4)) : r.domain))
                lastSeen.append(r.endDate)
            }
            let category = categoryIndex[r.categoryID] ?? uncategorized
            let device = Int8(r.deviceKind.sortOrder)
            finder.forEachSlice(from: r.startDate, to: r.endDate) { slot, seconds in
                sums[Key(slot: Int32(slot), category: category, device: device, app: app), default: 0] += seconds
            }
        }
        self.apps = apps
        cells = sums
            .map { Cell(slot: $0.key.slot, category: $0.key.category, device: $0.key.device, app: $0.key.app, seconds: $0.value) }
            .sorted { $0.slot < $1.slot }
    }

    /// Bars of `requested` size (or the table's finest, if finer), split by `grouping`, keeping only the kinds
    /// `filter` shows. Apps beyond the `topApps` with the most time fold into Other.
    public func series(
        _ requested: TimeGranularity,
        groupedBy grouping: ChartGrouping,
        showing filter: KindFilter = .all,
        topApps: Int = 6,
        calendar: Calendar = .current
    ) -> StackedSeries {
        let granularity = max(requested, resolution)
        let bounds = granularity.boundaries(covering: interval, calendar: calendar)
        let bucketCount = max(0, bounds.count - 1)

        // Each slot lies inside one bucket; both are in order, so one walk places them all.
        var bucketOfSlot = [Int](repeating: 0, count: max(0, slots.count - 1))
        var bucket = 0
        for slot in bucketOfSlot.indices {
            while bucket < bucketCount - 1 && bounds[bucket + 1] <= slots[slot] { bucket += 1 }
            bucketOfSlot[slot] = bucket
        }

        let kindOfCategory = categories.map(\.kind)
        let shown = kindOfCategory.map(filter.includes)
        let kinds = CategoryKind.allCases
        let kindSeries = kindOfCategory.map { kind in kinds.firstIndex(of: kind) ?? 0 }

        let seriesCount: Int
        var seriesOfApp: [Int] = []
        var topAppIndexes: [Int] = []
        switch grouping {
        case .kind: seriesCount = kinds.count
        case .category: seriesCount = categories.count
        case .device: seriesCount = DeviceKind.allCases.count
        case .app:
            var totals = [Double](repeating: 0, count: apps.count)
            for cell in cells where shown[Int(cell.category)] { totals[Int(cell.app)] += cell.seconds }
            topAppIndexes = Array(totals.indices
                .filter { totals[$0] > 0 }
                .sorted { (totals[$0], apps[$1].name) > (totals[$1], apps[$0].name) }
                .prefix(max(0, topApps)))
            seriesOfApp = [Int](repeating: topAppIndexes.count, count: apps.count)
            for (rank, app) in topAppIndexes.enumerated() { seriesOfApp[app] = rank }
            seriesCount = topAppIndexes.count + 1
        }

        var values = [Double](repeating: 0, count: bucketCount * seriesCount)
        var totals = [Double](repeating: 0, count: seriesCount)
        var all = [Double](repeating: 0, count: bucketCount)
        var focus = [Double](repeating: 0, count: bucketCount)
        var leisure = [Double](repeating: 0, count: bucketCount)
        for cell in cells {
            let slot = Int(cell.slot)
            guard slot < bucketOfSlot.count, bucketCount > 0 else { continue }
            let bucket = bucketOfSlot[slot]
            let category = Int(cell.category)
            let kind = kindOfCategory[category]
            all[bucket] += cell.seconds
            if kind.isProductive { focus[bucket] += cell.seconds } else if kind == .leisure { leisure[bucket] += cell.seconds }
            guard shown[category] else { continue }
            let series: Int
            switch grouping {
            case .kind: series = kindSeries[category]
            case .category: series = category
            case .device: series = Int(cell.device)
            case .app: series = seriesOfApp[Int(cell.app)]
            }
            values[bucket * seriesCount + series] += cell.seconds
            totals[series] += cell.seconds
        }

        // Stacked bottom-up in a fixed order, so a series keeps its place and colour as others come and go.
        var order = Array(0..<seriesCount)
        if grouping == .category {
            order.sort {
                let a = categories[$0], b = categories[$1]
                return (a.kind.sortOrder, a.sortOrder, a.name) < (b.kind.sortOrder, b.sortOrder, b.name)
            }
        }
        order = order.filter { totals[$0] > 0 }

        var shades: [String: Int] = [:]
        let series: [StackedSeries.Series] = order.map { index in
            switch grouping {
            case .kind:
                let kind = kinds[index]
                return .init(id: "kind:\(kind.rawValue)", label: kind.displayName, total: totals[index], style: .kind(kind))
            case .category:
                let category = categories[index]
                let hex = category.colorHex.uppercased()
                let shade = shades[hex, default: 0]
                shades[hex] = shade + 1
                return .init(id: "category:\(category.id)", label: category.name, total: totals[index], style: .category(colorHex: category.colorHex, shade: shade))
            case .device:
                let device = DeviceKind.allCases[index]
                return .init(id: "device:\(device.rawValue)", label: device.displayName, total: totals[index], style: .device(device))
            case .app:
                guard index < topAppIndexes.count else {
                    return .init(id: "other", label: "Other", total: totals[index], style: .other)
                }
                let app = apps[topAppIndexes[index]]
                return .init(id: "app:\(app.id)", label: app.name, total: totals[index], style: .app(rank: index), app: app)
            }
        }

        let buckets = (0..<bucketCount).map { b in
            StackedSeries.Bucket(
                start: bounds[b],
                end: bounds[b + 1],
                values: order.map { values[b * seriesCount + $0] },
                total: all[b],
                focus: focus[b],
                leisure: leisure[b]
            )
        }
        return StackedSeries(granularity: granularity, interval: interval, series: series, buckets: buckets)
    }
}

/// Places spans of time into slots by binary search, rather than calendar arithmetic per record.
private struct SlotFinder {
    let starts: [Date]

    func forEachSlice(from start: Date, to end: Date, _ body: (Int, TimeInterval) -> Void) {
        guard starts.count > 1, end > start, end > starts[0], start < starts[starts.count - 1] else { return }
        var low = 0
        var high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= start { low = mid } else { high = mid - 1 }
        }
        var slot = low
        var cursor = max(start, starts[0])
        while slot < starts.count - 1 && cursor < end {
            let sliceEnd = min(end, starts[slot + 1])
            if sliceEnd > cursor { body(slot, sliceEnd.timeIntervalSince(cursor)) }
            cursor = sliceEnd
            slot += 1
        }
    }
}

// MARK: - Stacked series

/// Bars over time, each split into series (kinds, categories, devices or apps) stacked bottom-up.
public struct StackedSeries: Sendable, Identifiable {
    /// What colours a series.
    public enum Style: Sendable, Hashable {
        case kind(CategoryKind)
        /// `shade` counts the categories before it with the same colour, so they can be told apart.
        case category(colorHex: String, shade: Int)
        case device(DeviceKind)
        /// 0 for the app with the most time.
        case app(rank: Int)
        case other
    }

    public struct Series: Sendable, Hashable, Identifiable {
        public var id: String
        public var label: String
        /// Time in the whole period.
        public var total: TimeInterval
        public var style: Style
        public var app: TimeTable.App?
    }

    public struct Bucket: Sendable, Hashable, Identifiable {
        public var id: Date { start }
        public var start: Date
        public var end: Date
        /// Seconds of each series, in the order of `series`.
        public var values: [TimeInterval]
        /// Every kind's time in the bucket, shown or not.
        public var total: TimeInterval
        public var focus: TimeInterval
        public var leisure: TimeInterval

        /// Work and learning over the time that could have been focus (leisure is chosen rest, as in the score).
        public var focusShare: Double {
            let scored = total - leisure
            return scored > 0 ? focus / scored : 0
        }
    }

    /// New for every build, so a view can tell a fresh series from the one it drew.
    public let id = UUID()
    public let granularity: TimeGranularity
    public let interval: DateInterval
    public let series: [Series]
    public let buckets: [Bucket]

    public init(granularity: TimeGranularity, interval: DateInterval, series: [Series], buckets: [Bucket]) {
        self.granularity = granularity
        self.interval = interval
        self.series = series
        self.buckets = buckets
    }

    public var isEmpty: Bool { series.isEmpty }
}
