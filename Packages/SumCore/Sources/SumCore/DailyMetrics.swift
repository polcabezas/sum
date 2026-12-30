import Foundation

// Daily metrics with a personal normal range, in the manner of health apps: every day gets a value per metric,
// each day's range is the middle half (25th–75th percentile) of the 30 days before it, and a value reads as
// below, in or above that range. Built in one pass over the history, oldest record first.

// MARK: - Definitions

/// Which way is better for a metric.
public enum MetricDirection: String, Sendable, Hashable {
    case higherIsBetter, lowerIsBetter, neutral
}

/// Good (green), bad (orange) or neither (grey).
public enum MetricTone: String, Sendable, Hashable {
    case good, bad, neutral
}

/// How a metric's values read.
public enum MetricUnit: Sendable, Hashable {
    case duration
    case score
    /// A share, stored as 0...1.
    case percent
    case perHour
    /// Seconds after midnight.
    case timeOfDay
    /// A count of something, named in the plural ("sessions").
    case count(String)

    /// "3h 20m", "72", "41%", "8.4/hr", "08:42", "12 sessions".
    public func format(_ value: Double, calendar: Calendar = .current) -> String {
        let suffix = suffix
        let number = number(value, calendar: calendar)
        switch self {
        case .count: return "\(number) \(suffix ?? "")"
        default: return number + (suffix ?? "")
        }
    }

    /// The number alone, for setting large with a smaller unit after it.
    public func number(_ value: Double, calendar: Calendar = .current) -> String {
        switch self {
        case .duration: return DurationFormatting.compact(value)
        case .score: return "\(Int(value.rounded()))"
        case .percent: return "\(Int((value * 100).rounded()))"
        case .perHour: return String(format: "%.1f", value)
        case .timeOfDay:
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
            style.calendar = calendar
            style.timeZone = calendar.timeZone
            if let locale = calendar.locale { style.locale = locale }
            let midnight = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
            return midnight.addingTimeInterval(max(0, min(86_399, value))).formatted(style)
        case .count:
            return abs(value - value.rounded()) < 0.05 ? "\(Int(value.rounded()))" : String(format: "%.1f", value)
        }
    }

    /// "%", "/hr", "sessions", or nil when the number says it all.
    public var suffix: String? {
        switch self {
        case .percent: return "%"
        case .perHour: return "/hr"
        case .count(let noun): return noun
        case .duration, .score, .timeOfDay: return nil
        }
    }

    /// A change, signed: "+12m", "−3", "+4 pts", "+0.8/hr".
    public func formatChange(_ delta: Double) -> String {
        let sign = delta > 0 ? "+" : (delta < 0 ? "−" : "")
        let size = abs(delta)
        switch self {
        case .duration, .timeOfDay: return sign + DurationFormatting.compact(size)
        case .score: return sign + "\(Int(size.rounded()))"
        case .percent: return sign + "\(Int((size * 100).rounded())) pts"
        case .perHour: return sign + String(format: "%.1f/hr", size)
        case .count: return sign + (abs(size - size.rounded()) < 0.05 ? "\(Int(size.rounded()))" : String(format: "%.1f", size))
        }
    }

    /// Changes smaller than this read as no change.
    public var flatThreshold: Double {
        switch self {
        case .duration, .timeOfDay: return 60
        case .score: return 0.5
        case .percent: return 0.005
        case .perHour: return 0.05
        case .count: return 0.1
        }
    }
}

/// A fixed band a value falls in whatever the person's normal is, such as a focus score under 45 being poor.
public struct MetricZone: Sendable, Hashable, Identifiable {
    public var id: String { name }
    public var name: String
    /// Where the zone starts (inclusive); the first zone has no lower bound.
    public var lowerBound: Double
    public var tone: MetricTone

    public init(_ name: String, from lowerBound: Double, tone: MetricTone) {
        self.name = name
        self.lowerBound = lowerBound
        self.tone = tone
    }
}

/// Which devices' records define a metric, and whether it compares devices (then it only shows for all devices).
public struct MetricDevices: Sendable, Hashable {
    public var kinds: Set<DeviceKind>
    public var crossDevice: Bool

    public init(kinds: Set<DeviceKind>, crossDevice: Bool = false) {
        self.kinds = kinds
        self.crossDevice = crossDevice
    }

    /// Defined the same on every device.
    public static let shared = MetricDevices(kinds: Set(DeviceKind.allCases))
    public static func only(_ kind: DeviceKind) -> MetricDevices { MetricDevices(kinds: [kind]) }
    public static func across(_ kinds: Set<DeviceKind>) -> MetricDevices { MetricDevices(kinds: kinds, crossDevice: true) }

    /// The device this metric belongs to, if it belongs to one.
    public var single: DeviceKind? { kinds.count == 1 && !crossDevice ? kinds.first : nil }

    /// All devices show everything; one device shows the shared metrics and its own.
    public func isShown(for filter: DeviceKind?) -> Bool {
        guard let filter else { return true }
        return !crossDevice && kinds.contains(filter)
    }
}

/// One metric: what it is called, how it reads, which way is better, and how a day's value comes from its tally.
/// Adding a metric is one entry in `DailyMetric.all` (and a field in `DayTally` if it needs new raw data).
public struct DailyMetric: Sendable, Identifiable, Hashable {
    public enum ID: String, CaseIterable, Sendable, Hashable, Codable {
        case focusScore, focusTime, focusShare, offTask, screenTime, focusTimer, dayStart, dayEnd
        case deepWork, longestFocus, contextSwitches, scheduleAdherence, blockedAttempts
        case phoneSessions, firstPhoneUse, lateNightPhone, phoneEntertainment
        case iPadLearning, iPadEvening
        case phoneDuringFocus, iPhoneShare, iPadShare
    }

    public let id: ID
    public let name: String
    public let symbol: String
    /// One plain line on what it measures.
    public let summary: String
    public let unit: MetricUnit
    public let direction: MetricDirection
    public let devices: MetricDevices
    /// Fixed zones, poorest first, for metrics where some values are simply better.
    public let zones: [MetricZone]
    private let compute: @Sendable (DayTally) -> Double?

    public init(
        _ id: ID,
        name: String,
        symbol: String,
        summary: String,
        unit: MetricUnit,
        direction: MetricDirection,
        devices: MetricDevices = .shared,
        zones: [MetricZone] = [],
        value: @escaping @Sendable (DayTally) -> Double?
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.summary = summary
        self.unit = unit
        self.direction = direction
        self.devices = devices
        self.zones = zones
        self.compute = value
    }

    /// The day's value, or nil when there is nothing to measure that day, or it's from before tracking was complete.
    public func value(on day: DayTally) -> Double? { day.score?.isEarly == true ? nil : compute(day) }

    public func zone(for value: Double) -> MetricZone? {
        zones.last { value >= $0.lowerBound } ?? zones.first
    }

    public static func == (lhs: DailyMetric, rhs: DailyMetric) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    public static func named(_ id: ID) -> DailyMetric {
        all.first { $0.id == id }!
    }

    /// Every metric, in the order they are shown.
    public static let all: [DailyMetric] = [
        // Shared: defined the same on every device.
        DailyMetric(.focusScore, name: "Focus score", symbol: "gauge.with.dots.needle.67percent",
                    summary: "Focus towards your goal and its depth, less leisure and distraction, out of 100.",
                    unit: .score, direction: .higherIsBetter,
                    zones: [MetricZone("Poor", from: -.infinity, tone: .bad), MetricZone("Normal", from: 45, tone: .neutral), MetricZone("Optimal", from: 70, tone: .good)]) {
            // An inactive day without any focus has none.
            guard $0.hasActivity else { return nil }
            return $0.score.map { $0.score.map { Double($0.value) } } ?? Double($0.measures.focusScore)
        },
        DailyMetric(.focusTime, name: "Focus time", symbol: "scope",
                    summary: "Work and Learning time, each minute once.", unit: .duration, direction: .higherIsBetter) {
            $0.hasActivity ? $0.attention.focus : nil
        },
        DailyMetric(.focusShare, name: "Focus share", symbol: "chart.pie",
                    summary: "Focus time as a share of active time.", unit: .percent, direction: .higherIsBetter,
                    zones: [MetricZone("Low", from: -.infinity, tone: .bad), MetricZone("Normal", from: 0.35, tone: .neutral), MetricZone("High", from: 0.55, tone: .good)]) {
            $0.hasActivity && $0.measures.wallClock > 0 ? min(1, $0.attention.focus / $0.measures.wallClock) : nil
        },
        DailyMetric(.offTask, name: "Off-task time", symbol: "cup.and.saucer",
                    summary: "Leisure and Distraction time.", unit: .duration, direction: .lowerIsBetter) {
            $0.hasActivity ? $0.attention.leisure + $0.attention.distraction : nil
        },
        DailyMetric(.screenTime, name: "Screen time", symbol: "clock",
                    summary: "Every tracked minute, each device counted.", unit: .duration, direction: .neutral) {
            $0.hasActivity ? $0.measures.tracked : nil
        },
        DailyMetric(.focusTimer, name: "Focus timer", symbol: "timer",
                    summary: "Time with a focus session running.", unit: .duration, direction: .higherIsBetter) {
            $0.hasActivity ? $0.focusTimer : nil
        },
        DailyMetric(.dayStart, name: "Day start", symbol: "sunrise",
                    summary: "When the first activity began.", unit: .timeOfDay, direction: .neutral) {
            $0.offset(of: $0.firstActivity)
        },
        DailyMetric(.dayEnd, name: "Day end", symbol: "moon",
                    summary: "When the last activity ended.", unit: .timeOfDay, direction: .neutral) {
            $0.offset(of: $0.lastActivity)
        },

        // Mac
        DailyMetric(.deepWork, name: "Deep work", symbol: "brain.head.profile",
                    summary: "Focus in unbroken stretches long enough to count as deep work.",
                    unit: .duration, direction: .higherIsBetter) {
            $0.hasActivity ? $0.attention.deep : nil
        },
        DailyMetric(.longestFocus, name: "Longest focus stretch", symbol: "arrow.left.and.right",
                    summary: "The longest unbroken stretch of focus.",
                    unit: .duration, direction: .higherIsBetter) {
            $0.hasActivity ? $0.attention.longest : nil
        },
        DailyMetric(.contextSwitches, name: "Context switches", symbol: "arrow.left.arrow.right",
                    summary: "Changes of app or site on the Mac, per active hour.",
                    unit: .perHour, direction: .lowerIsBetter, devices: .only(.mac)) {
            $0.macWallClock > 0 ? Double($0.macSwitches) / max(0.25, $0.macWallClock / 3600) : nil
        },
        DailyMetric(.scheduleAdherence, name: "Schedule adherence", symbol: "calendar.badge.checkmark",
                    summary: "The share of scheduled focus time spent on Work or Learning on the Mac.",
                    unit: .percent, direction: .higherIsBetter, devices: .only(.mac),
                    zones: [MetricZone("Low", from: -.infinity, tone: .bad), MetricZone("Normal", from: 0.5, tone: .neutral), MetricZone("High", from: 0.8, tone: .good)]) {
            $0.scheduled > 0 && $0.mac > 0 ? min(1, $0.scheduledFocus / $0.scheduled) : nil
        },
        DailyMetric(.blockedAttempts, name: "Blocked attempts", symbol: "hand.raised",
                    summary: "Apps and sites the Blocker stopped during a block on the Mac.",
                    unit: .count("attempts"), direction: .lowerIsBetter, devices: .only(.mac)) {
            // Only days a block ran, from the day counting began.
            guard let count = $0.blockedAttempts, count > 0 || $0.macBlock else { return nil }
            return count
        },

        // iPhone
        DailyMetric(.phoneSessions, name: "Phone sessions", symbol: "iphone.gen3",
                    summary: "Times you picked up the iPhone after at least 5 minutes without it.",
                    unit: .count("sessions"), direction: .lowerIsBetter, devices: .only(.iPhone)) {
            $0.iPhone > 0 ? Double($0.phoneSessions) : nil
        },
        DailyMetric(.firstPhoneUse, name: "First phone use", symbol: "alarm",
                    summary: "When you first used the iPhone.", unit: .timeOfDay, direction: .higherIsBetter, devices: .only(.iPhone)) {
            $0.offset(of: $0.firstPhoneUse)
        },
        DailyMetric(.lateNightPhone, name: "Late-night phone", symbol: "moon.zzz",
                    summary: "iPhone time after 23:00, and before 05:00 the next morning.",
                    unit: .duration, direction: .lowerIsBetter, devices: .only(.iPhone)) {
            $0.iPhone > 0 || $0.lateNightPhone > 0 ? $0.lateNightPhone : nil
        },
        DailyMetric(.phoneEntertainment, name: "Social & entertainment", symbol: "play.rectangle",
                    summary: "Leisure and Distraction time on the iPhone.", unit: .duration, direction: .lowerIsBetter, devices: .only(.iPhone)) {
            $0.iPhone > 0 ? $0.phoneOffTask : nil
        },

        // iPad
        DailyMetric(.iPadLearning, name: "Learning", symbol: "book",
                    summary: "Learning time on the iPad.", unit: .duration, direction: .higherIsBetter, devices: .only(.iPad)) {
            $0.iPad > 0 ? $0.iPadLearning : nil
        },
        DailyMetric(.iPadEvening, name: "Evening use", symbol: "sunset",
                    summary: "iPad time after 21:00.", unit: .duration, direction: .neutral, devices: .only(.iPad)) {
            $0.iPad > 0 ? $0.iPadEvening : nil
        },

        // Across devices
        DailyMetric(.phoneDuringFocus, name: "Phone during focus", symbol: "iphone.and.arrow.forward",
                    summary: "iPhone or iPad time while the Mac was in focus.",
                    unit: .duration, direction: .lowerIsBetter, devices: .across([.mac, .iPhone, .iPad])) {
            $0.macFocusCoverage > 0 ? $0.mobileDuringFocus : nil
        },
        DailyMetric(.iPhoneShare, name: "iPhone share", symbol: "iphone",
                    summary: "The iPhone's share of screen time.", unit: .percent, direction: .neutral, devices: .across([.iPhone])) {
            $0.hasActivity && $0.iPhone > 0 ? $0.iPhone / $0.measures.tracked : nil
        },
        DailyMetric(.iPadShare, name: "iPad share", symbol: "ipad",
                    summary: "The iPad's share of screen time.", unit: .percent, direction: .neutral, devices: .across([.iPad])) {
            $0.hasActivity && $0.iPad > 0 ? $0.iPad / $0.measures.tracked : nil
        },
    ]
}

// MARK: - Days

/// Everything measured on one day (with the device filter applied), from which each metric takes its value.
public struct DayTally: Sendable, Hashable {
    public var start: Date
    /// Time by kind, wall clock, switches and the focus score's time, over every device in the filter.
    public var measures = AnalyticsInsights.Measures()
    /// The day with its goal and score, over every device in the filter.
    public var score: FocusDayScore?
    /// The time as the score counts it: each minute once.
    public var attention: FocusDay { measures.attention }
    public var mac: TimeInterval = 0
    public var iPhone: TimeInterval = 0
    public var iPad: TimeInterval = 0
    public var firstActivity: Date?
    public var lastActivity: Date?
    /// Time with a focus session running (work-block records, overlaps once).
    public var focusTimer: TimeInterval = 0

    // Mac
    public var macWallClock: TimeInterval = 0
    public var macSwitches = 0
    /// Scheduled focus time starting this day, and the Mac Work or Learning time inside it.
    public var scheduled: TimeInterval = 0
    public var scheduledFocus: TimeInterval = 0
    /// Mac time in focus (a focus session, or Work or Learning).
    public var macFocusCoverage: TimeInterval = 0
    /// A work block ran on the Mac.
    public var macBlock = false
    /// What the Blocker stopped on the Mac (see `BlockedAttemptsLog`); nil before counting began.
    public var blockedAttempts: Double?

    // iPhone
    public var phoneSessions = 0
    public var firstPhoneUse: Date?
    public var lateNightPhone: TimeInterval = 0
    public var phoneOffTask: TimeInterval = 0

    // iPad
    public var iPadLearning: TimeInterval = 0
    public var iPadEvening: TimeInterval = 0

    // Across devices
    /// iPhone or iPad time while the Mac was in focus.
    public var mobileDuringFocus: TimeInterval = 0

    public init(start: Date) {
        self.start = start
    }

    public var hasActivity: Bool { measures.tracked > 0 }
    /// An active day: its values count towards averages and normal ranges. Inactive days are only shown.
    /// Days before tracking was complete have no values at all, so whether they're active changes no number.
    public var counts: Bool { score?.isWorkday ?? true }

    public func time(on kind: DeviceKind) -> TimeInterval {
        switch kind {
        case .mac: return mac
        case .iPhone: return iPhone
        case .iPad: return iPad
        }
    }

    /// Seconds after this day's midnight.
    public func offset(of date: Date?) -> Double? {
        date.map { max(0, $0.timeIntervalSince(start)) }
    }
}

/// Every day's tally from the first day with activity through today.
public struct DailyMetrics: Sendable {
    public let days: [DayTally]
    /// The device filter the tallies were made with; nil for all devices.
    public let deviceKind: DeviceKind?
    public let now: Date

    public init(days: [DayTally], deviceKind: DeviceKind?, now: Date) {
        self.days = days
        self.deviceKind = deviceKind
        self.now = now
    }

    /// The last day that is over (yesterday, or the last day of a history that stops earlier).
    public var lastFullDay: Int? {
        guard var index = days.lastIndex(where: { $0.start <= now }) else { return nil }
        let end = index + 1 < days.count ? days[index + 1].start : days[index].start.addingTimeInterval(86_400)
        if end > now { index -= 1 }
        return index >= 0 ? index : nil
    }

    /// One series per metric shown for this device filter, each with its moving normal range.
    public func allSeries(window: Int = MetricBaseline.defaultWindow, minimumHistory: Int = MetricBaseline.defaultMinimumHistory) -> [MetricSeries] {
        DailyMetric.all
            .filter { $0.devices.isShown(for: deviceKind) }
            .map { series($0, window: window, minimumHistory: minimumHistory) }
    }

    public func series(_ metric: DailyMetric, window: Int = MetricBaseline.defaultWindow, minimumHistory: Int = MetricBaseline.defaultMinimumHistory) -> MetricSeries {
        MetricSeries(metric: metric, days: days.map(\.start), values: days.map { metric.value(on: $0) }, active: days.map(\.counts), window: window, minimumHistory: minimumHistory)
    }
}

// MARK: - Normal range

/// Where a value sits against the person's normal.
public enum MetricStatus: Sendable, Hashable {
    case noData
    /// Not enough history yet: this many more days with a value are needed.
    case building(daysLeft: Int)
    case below, normal, above

    /// "Below normal", "Normal range", "Above normal", "Building your range · 5 more days".
    public var title: String {
        switch self {
        case .noData: return "No data"
        case .building(let left): return "Building your range · \(left) more \(left == 1 ? "day" : "days")"
        case .below: return "Below normal"
        case .normal: return "Normal range"
        case .above: return "Above normal"
        }
    }

    public func tone(for direction: MetricDirection) -> MetricTone {
        switch (self, direction) {
        case (.below, .higherIsBetter), (.above, .lowerIsBetter): return .bad
        case (.above, .higherIsBetter), (.below, .lowerIsBetter): return .good
        default: return .neutral
        }
    }
}

/// Each day's normal range: the 25th to 75th percentile of the values in the `window` days before it.
public struct MetricBaseline: Sendable, Hashable {
    public static let defaultWindow = 30
    public static let defaultMinimumHistory = 14

    /// Nil while there is too little history.
    public let low: [Double?]
    public let high: [Double?]
    /// How many days with a value the window before each day had.
    public let history: [Int]
    public let minimumHistory: Int

    public init(values: [Double?], window: Int = defaultWindow, minimumHistory: Int = defaultMinimumHistory) {
        let window = max(1, window)
        var low: [Double?] = []
        var high: [Double?] = []
        var history: [Int] = []
        low.reserveCapacity(values.count)
        high.reserveCapacity(values.count)
        history.reserveCapacity(values.count)
        var recent: [Double] = []
        recent.reserveCapacity(window)
        for index in values.indices {
            recent.removeAll(keepingCapacity: true)
            for past in max(0, index - window)..<index {
                if let value = values[past] { recent.append(value) }
            }
            history.append(recent.count)
            if recent.count >= minimumHistory, !recent.isEmpty {
                recent.sort()
                low.append(Self.percentile(recent, 0.25))
                high.append(Self.percentile(recent, 0.75))
            } else {
                low.append(nil)
                high.append(nil)
            }
        }
        self.low = low
        self.high = high
        self.history = history
        self.minimumHistory = minimumHistory
    }

    /// Linear interpolation between the closest ranks of sorted values (as spreadsheets do).
    public static func percentile(_ sorted: [Double], _ fraction: Double) -> Double {
        guard let first = sorted.first else { return 0 }
        guard sorted.count > 1 else { return first }
        let position = max(0, min(1, fraction)) * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(sorted.count - 1, lower + 1)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }

    public func range(at index: Int) -> ClosedRange<Double>? {
        guard low.indices.contains(index), let low = low[index], let high = high[index] else { return nil }
        return low...max(low, high)
    }

    public func status(of value: Double?, at index: Int) -> MetricStatus {
        guard let value else { return .noData }
        guard let range = range(at: index) else {
            let have = history.indices.contains(index) ? history[index] : 0
            return .building(daysLeft: max(1, minimumHistory - have))
        }
        if value < range.lowerBound { return .below }
        if value > range.upperBound { return .above }
        return .normal
    }
}

/// One point on a metric's chart: a day, or the average of a week or month of days.
public struct MetricPoint: Sendable, Hashable, Identifiable {
    public var id: Date { start }
    /// The whole calendar day, week or month it stands for.
    public var start: Date
    public var end: Date
    /// The days of it inside the window.
    public var interval: DateInterval
    public var value: Double?
    /// The normal range, averaged over its days.
    public var low: Double?
    public var high: Double?
    /// Days its value comes from.
    public var days: Int
    public var status: MetricStatus
    /// How many of its days are active and inactive, with a value or not.
    public var activeDays = 0
    public var inactiveDays = 0
    /// Only today's value so far: it still changes, and isn't judged against whole days.
    public var isSoFar = false
}

/// How a 7-day average moved over a span of days.
public struct MetricChange: Sendable, Hashable, Identifiable {
    public var id: Int { days }
    public var days: Int
    /// The latest average minus the one `days` earlier; nil when either is missing.
    public var delta: Double?
    /// The 7-day averages across the span, oldest first.
    public var averages: [Double?]
    public var tone: MetricTone
}

/// A metric's value every day, with its moving normal range and 7-day rolling average, worked out once.
public struct MetricSeries: Sendable {
    public static let rollingWindow = 7

    public let metric: DailyMetric
    /// The start of each day.
    public let days: [Date]
    public let values: [Double?]
    /// Which days count. The others keep their value, but stay out of averages, normal ranges and trends.
    public let active: [Bool]
    public let baseline: MetricBaseline
    public let rolling: [Double?]

    public init(metric: DailyMetric, days: [Date], values: [Double?], active: [Bool]? = nil, window: Int = MetricBaseline.defaultWindow, minimumHistory: Int = MetricBaseline.defaultMinimumHistory) {
        self.metric = metric
        self.days = days
        self.values = values
        let active = active ?? values.map { _ in true }
        self.active = active
        let counted = zip(values, active).map { $1 ? $0 : nil }
        self.baseline = MetricBaseline(values: counted, window: window, minimumHistory: minimumHistory)
        self.rolling = Self.movingAverage(counted, window: Self.rollingWindow)
    }

    /// The days an average over `days` takes: the active ones with a value, or all with one when none of them is
    /// active (a weekend on its own).
    public func averaged(_ days: some Sequence<Int>) -> [Int] {
        BriefKPIs.averaged(days, values: values, active: active)
    }

    public func status(at index: Int) -> MetricStatus {
        guard values.indices.contains(index) else { return .noData }
        return baseline.status(of: values[index], at: index)
    }

    public func tone(at index: Int) -> MetricTone {
        status(at: index).tone(for: metric.direction)
    }

    /// The latest day at or before `index` with a value.
    public func lastValue(atOrBefore index: Int) -> Int? {
        guard !values.isEmpty else { return nil }
        var position = min(index, values.count - 1)
        while position >= 0 {
            if values[position] != nil { return position }
            position -= 1
        }
        return nil
    }

    public func hasValues(in range: Range<Int>) -> Bool {
        let clamped = range.clamped(to: values.indices)
        return values[clamped].contains { $0 != nil }
    }

    /// The day indices inside `interval`.
    public func indices(in interval: DateInterval) -> Range<Int> {
        let first = days.firstIndex { $0 >= interval.start } ?? days.count
        let end = days[first...].firstIndex { $0 >= interval.end } ?? days.count
        return first..<end
    }

    /// The mean of the daily values in a range.
    public func average(in range: Range<Int>) -> Double? {
        let present = averaged(range.clamped(to: values.indices)).compactMap { values[$0] }
        return present.isEmpty ? nil : present.reduce(0, +) / Double(present.count)
    }

    /// Each fixed zone's share of the days with a value in `range`.
    public func zoneShares(in range: Range<Int>) -> [(zone: MetricZone, days: Int, share: Double)] {
        guard !metric.zones.isEmpty else { return [] }
        let present = averaged(range.clamped(to: values.indices)).compactMap { values[$0] }
        return metric.zones.map { zone in
            let count = present.filter { metric.zone(for: $0) == zone }.count
            return (zone, count, present.isEmpty ? 0 : Double(count) / Double(present.count))
        }
    }

    /// The 7-day rolling average's change over each span, ending at `index`.
    public func changes(endingAt index: Int, spans: [Int] = [3, 7, 14, 30, 90]) -> [MetricChange] {
        spans.map { span in
            let from = index - span
            let start = max(0, from)
            let averages = index >= 0 && index < rolling.count ? Array(rolling[start...index]) : []
            var delta: Double?
            if from >= 0, index < rolling.count, let now = rolling[index], let then = rolling[from] {
                delta = now - then
            }
            var tone = MetricTone.neutral
            if let delta, abs(delta) >= metric.unit.flatThreshold {
                switch metric.direction {
                case .higherIsBetter: tone = delta > 0 ? .good : .bad
                case .lowerIsBetter: tone = delta < 0 ? .good : .bad
                case .neutral: tone = .neutral
                }
            }
            return MetricChange(days: span, delta: delta, averages: averages, tone: tone)
        }
    }

    /// Points across `interval`: one per day, or the average of each week or month (partial ones at the ends).
    /// `today` is the day not over yet: its point is marked as so far, and a week or month averages it only when it
    /// has no other day with a value. A metric that needs the whole day has no value for it at all.
    public func points(in interval: DateInterval, unit: AnalyticsTimeUnit, today: Int? = nil, calendar: Calendar = .current) -> [MetricPoint] {
        let range = indices(in: interval)
        guard !range.isEmpty else { return [] }
        var values = values
        if let today, metric.needsWholeDay, values.indices.contains(today) { values[today] = nil }
        if unit == .day || unit == .hour {
            return range.map { index in
                let start = days[index]
                let end = index + 1 < days.count ? days[index + 1] : calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
                return MetricPoint(
                    start: start, end: end, interval: DateInterval(start: start, end: end),
                    value: values[index], low: baseline.low[index], high: baseline.high[index],
                    days: values[index] == nil ? 0 : 1, status: values[index] == nil ? .noData : status(at: index),
                    activeDays: active[index] ? 1 : 0, inactiveDays: active[index] ? 0 : 1, isSoFar: index == today
                )
            }
        }
        var points: [MetricPoint] = []
        var index = range.lowerBound
        while index < range.upperBound {
            guard let bucket = calendar.dateInterval(of: unit.component, for: days[index]) else { break }
            var members: [Int] = []
            while index < range.upperBound && days[index] < bucket.end {
                members.append(index)
                index += 1
            }
            guard let first = members.first, let last = members.last else { break }
            let withValue = members.filter { values[$0] != nil }
            let whole = withValue.filter { $0 != today }
            let present = BriefKPIs.averaged(whole.isEmpty ? withValue : whole, values: values, active: active)
            let activeDays = members.count { active[$0] }
            let value = present.isEmpty ? nil : present.reduce(0) { $0 + values[$1]! } / Double(present.count)
            let lows = members.compactMap { baseline.low[$0] }
            let highs = members.compactMap { baseline.high[$0] }
            let low = lows.isEmpty ? nil : lows.reduce(0, +) / Double(lows.count)
            let high = highs.isEmpty ? nil : highs.reduce(0, +) / Double(highs.count)
            let status: MetricStatus
            if let value, let low, let high {
                status = value < low ? .below : (value > high ? .above : .normal)
            } else if value != nil {
                status = baseline.status(of: value, at: last)
            } else {
                status = .noData
            }
            let lastEnd = last + 1 < days.count ? days[last + 1] : calendar.date(byAdding: .day, value: 1, to: days[last]) ?? days[last]
            points.append(MetricPoint(
                start: bucket.start, end: bucket.end,
                interval: DateInterval(start: days[first], end: min(bucket.end, lastEnd)),
                value: value, low: low, high: high, days: present.count, status: status,
                activeDays: activeDays, inactiveDays: members.count - activeDays,
                isSoFar: whole.isEmpty && !withValue.isEmpty
            ))
        }
        return points
    }

    /// The trailing average of up to `window` values ending at each position, skipping gaps; nil where the window is empty.
    public static func movingAverage(_ values: [Double?], window: Int) -> [Double?] {
        let size = max(1, window)
        var result: [Double?] = []
        result.reserveCapacity(values.count)
        var sum = 0.0
        var count = 0
        for (index, value) in values.enumerated() {
            if let value { sum += value; count += 1 }
            if index >= size, let dropped = values[index - size] { sum -= dropped; count -= 1 }
            result.append(count > 0 ? sum / Double(count) : nil)
        }
        return result
    }
}

// MARK: - Windows

/// The span a metric's chart shows: the last 7 or 30 days, 3, 6 or 12 months, all of it, or picked dates, stepped
/// back and forth by its own length. Today, still changing, is its last day.
public struct MetricWindow: Sendable, Hashable {
    public enum Span: String, CaseIterable, Sendable, Hashable, Identifiable {
        case days7, days30, months3, months6, year, all, custom

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .days7: return "7D"
            case .days30: return "30D"
            case .months3: return "3M"
            case .months6: return "6M"
            case .year: return "1Y"
            case .all: return "All"
            case .custom: return "Custom"
            }
        }
    }

    public var span: Span
    /// 0 ends today; −1 is the window before, and so on.
    public var offset: Int
    /// The days picked for `.custom`: start of the first to the start of the day after the last.
    public var custom: DateInterval?

    public init(span: Span = .days30, offset: Int = 0, custom: DateInterval? = nil) {
        self.span = span
        self.offset = offset
        self.custom = custom
    }

    public static func custom(from: Date, to: Date, calendar: Calendar = .current) -> MetricWindow {
        let first = calendar.startOfDay(for: min(from, to))
        let last = calendar.startOfDay(for: max(from, to))
        let end = calendar.date(byAdding: .day, value: 1, to: last) ?? last
        return MetricWindow(span: .custom, custom: DateInterval(start: first, end: end))
    }

    /// The days shown. `firstDay` is where the history starts (for All), `now` decides which day is today.
    public func interval(firstDay: Date, now: Date, calendar: Calendar = .current) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        let tomorrow = Self.tomorrow(now, calendar)
        func back(_ component: Calendar.Component, _ value: Int) -> DateInterval {
            let end = calendar.date(byAdding: component, value: value * offset, to: tomorrow) ?? tomorrow
            let start = calendar.date(byAdding: component, value: -value, to: end) ?? end
            return DateInterval(start: start, end: end)
        }
        switch span {
        case .days7: return back(.day, 7)
        case .days30: return back(.day, 30)
        case .months3: return back(.month, 3)
        case .months6: return back(.month, 6)
        case .year: return back(.year, 1)
        case .all: return DateInterval(start: min(calendar.startOfDay(for: firstDay), today), end: tomorrow)
        case .custom:
            let range = custom ?? DateInterval(start: calendar.date(byAdding: .day, value: -30, to: tomorrow) ?? today, end: tomorrow)
            let length = max(1, calendar.dateComponents([.day], from: range.start, to: range.end).day ?? 1)
            let start = calendar.date(byAdding: .day, value: length * offset, to: range.start) ?? range.start
            let end = calendar.date(byAdding: .day, value: length * offset, to: range.end) ?? range.end
            return DateInterval(start: start, end: max(start, min(end, tomorrow)))
        }
    }

    /// Where today ends.
    private static func tomorrow(_ now: Date, _ calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
    }

    public func stepped(_ count: Int) -> MetricWindow {
        var copy = self
        copy.offset += count
        return copy
    }

    public func canStepBack(firstDay: Date, now: Date, calendar: Calendar = .current) -> Bool {
        span != .all && interval(firstDay: firstDay, now: now, calendar: calendar).start > calendar.startOfDay(for: firstDay)
    }

    public func canStepForward(now: Date, calendar: Calendar = .current) -> Bool {
        span != .all && interval(firstDay: now, now: now, calendar: calendar).end < Self.tomorrow(now, calendar)
    }

    /// Days up to 3 months, weeks up to a year, months beyond.
    public static func automaticUnit(for interval: DateInterval) -> AnalyticsTimeUnit {
        let days = interval.duration / 86_400
        if days <= 100 { return .day }
        if days <= 400 { return .week }
        return .month
    }

    /// Daily points up to about 3 months; weeks and months while they make 2 to 400 points.
    public static func allows(_ unit: AnalyticsTimeUnit, for interval: DateInterval, calendar: Calendar = .current) -> Bool {
        switch unit {
        case .day: return interval.duration / 86_400 <= 100
        case .week, .month: return (2...AnalyticsBarSize.barLimit).contains(unit.barCount(in: interval, calendar: calendar))
        case .hour, .year: return false
        }
    }
}

// MARK: - Builder

/// Builds every day's tally in one pass over records handed over oldest first (by start), keeping only
/// per-day sums and the stretches still open. Time counts each focus entry only where its device has no other
/// record (`FocusEntryCoverage`); the Focus timer and Mac focus coverage take the whole entries, as the timer ran.
public struct DailyMetricsBuilder {
    private let interval: DateInterval
    private let deviceKind: DeviceKind?
    /// The devices whose records count; empty for all.
    private let devices: Set<DeviceKind>
    private let includeSampleData: Bool
    private let now: Date
    private let calendar: Calendar
    private let kinds: [String: CategoryKind]
    private let fallbackKind: CategoryKind

    private let slots: AnalyticsSlots
    private var tallies: [DayTally]
    /// 23:00 to 05:00 the next morning, and 21:00 to midnight, per day.
    private let nights: [DateInterval]
    private let evenings: [DateInterval]
    /// Scheduled focus blocks, joined where they overlap, with the day each starts on.
    private let schedule: [(interval: DateInterval, day: Int)]

    private var union = DailyRun(tolerance: 0)
    private var attention: FocusAttention
    private let goals: FocusGoals
    private var macUnion = DailyRun(tolerance: 0)
    private var macWork = DailyRun(tolerance: 0)
    private var macCoverage = DailyRun(tolerance: 0)
    private var mobile = DailyRun(tolerance: 0)
    private var workBlocks = DailyRun(tolerance: 0)
    private var coverage = FocusEntryCoverage.Stream()
    private var coverageSpans: [DateInterval] = []
    private var mobileSpans: [DateInterval] = []
    /// By device slot: device IDs are few, so a look along them beats hashing the ID for every record.
    private var lastOnDevice: [(end: Date, bundle: String, name: String, domain: String)?] = []
    private var deviceIDs: [String] = []
    private var lastDeviceSlot = 0
    private var lastPhoneEnd: Date?
    /// Blocked attempts per day key, from `since` on; empty when the filter leaves the Mac out.
    private let blocked: [String: Double]
    private let blockedSince: String?
    /// Today's attempts, all of them, when the other days count only those before a time of day.
    private let blockedToday: (key: String, total: Double)?

    /// Phone activity after this long without any starts a new phone session.
    public static let phoneSessionGap: TimeInterval = 5 * 60

    /// `days` runs from the first day to show through the end of today. `deviceKinds` counts only those devices'
    /// records when `deviceKind` is nil (the Overview's device toggles); the metrics shown stay those for all devices.
    /// `blocked` gives the Macs' blocked attempts; with `blockedBefore` (seconds after midnight) each day before
    /// today counts only those before that time of day.
    public init(
        days: DateInterval,
        deviceKind: DeviceKind? = nil,
        deviceKinds: Set<DeviceKind> = [],
        schedules: [FocusSchedule] = [],
        categories: [CategoryDescriptor],
        includeSampleData: Bool = true,
        goals: FocusGoals = .standard,
        blocked: BlockedAttemptsLog? = nil,
        blockedBefore clock: TimeInterval? = nil,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        self.interval = days
        self.deviceKind = deviceKind
        self.devices = deviceKind.map { [$0] } ?? deviceKinds
        if let blocked, let since = blocked.since, devices.isEmpty || devices.contains(.mac) {
            self.blocked = blocked.totals(before: clock)
            blockedSince = since
            let today = BlockedAttemptsLog.dayKey(now, calendar: calendar)
            blockedToday = clock == nil ? nil : (today, blocked.totals()[today] ?? 0)
        } else {
            self.blocked = [:]
            blockedSince = nil
            blockedToday = nil
        }
        self.includeSampleData = includeSampleData
        self.goals = goals
        attention = FocusAttention(interval: days, categories: categories, calendar: calendar)
        self.now = now
        self.calendar = calendar
        var kinds: [String: CategoryKind] = [:]
        for category in categories where kinds[category.id] == nil { kinds[category.id] = category.kind }
        self.kinds = kinds
        self.fallbackKind = kinds[DefaultCatalog.uncategorizedID] ?? .neutral

        let starts = days.duration > 0 ? DayBoundaries(covering: days, calendar: calendar).starts : []
        slots = AnalyticsSlots(edges: starts)
        tallies = starts.dropLast().map { DayTally(start: $0) }
        var nights: [DateInterval] = []
        var evenings: [DateInterval] = []
        for (start, end) in zip(starts, starts.dropFirst()) {
            let at = { (hour: Int, day: Date) in calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day.addingTimeInterval(Double(hour) * 3600) }
            nights.append(DateInterval(start: at(23, start), end: max(at(23, start), at(5, end))))
            evenings.append(DateInterval(start: at(21, start), end: max(at(21, start), end)))
        }
        self.nights = nights
        self.evenings = evenings

        var blocks: [(interval: DateInterval, day: Int)] = []
        let active = schedules.filter { $0.enabled && !$0.weekdays.isEmpty }
        if !active.isEmpty {
            for (day, start) in starts.dropLast().enumerated() {
                for occurrence in active.compactMap({ $0.occurrence(startingOn: start, calendar: calendar) }) {
                    blocks.append((occurrence, day))
                }
            }
            blocks.sort { $0.interval.start < $1.interval.start }
            var joined: [(interval: DateInterval, day: Int)] = []
            for block in blocks {
                if let last = joined.last, block.interval.start <= last.interval.end {
                    joined[joined.count - 1].interval = DateInterval(start: last.interval.start, end: max(last.interval.end, block.interval.end))
                } else {
                    joined.append(block)
                }
            }
            blocks = joined
        }
        schedule = blocks
        for block in blocks { tallies[block.day].scheduled += block.interval.duration }
    }

    public mutating func add(_ raw: ActivityRecord) {
        if !includeSampleData && raw.isSampleData { return }
        let clampToNow = interval.start <= now && now < interval.end
        let effectiveEnd = clampToNow ? min(interval.end, now) : interval.end
        guard raw.endDate > interval.start, raw.startDate < effectiveEnd else { return }
        var record = raw
        if clampToNow && record.endDate > effectiveEnd { record.endDate = effectiveEnd }
        guard record.endDate > record.startDate else { return }

        let isCounted = devices.isEmpty || devices.contains(record.deviceKind)
        if FocusEntry.isEntry(record) {
            attention.addEntryContext(from: record.startDate, to: record.endDate)
        }

        if isCounted {
            // Spans of focus, whole: the timer's entries as they ran, whatever the apps under them did.
            let start = max(record.startDate, interval.start)
            let end = min(record.endDate, effectiveEnd)
            if end.timeIntervalSince(start) >= 1 {
                if record.isWorkBlock, let closed = workBlocks.add(start, end) { closeWorkBlocks(closed) }
                if record.deviceKind == .mac {
                    if record.isWorkBlock { slots.forEachSlice(from: start, to: end) { day, _, _ in tallies[day].macBlock = true } }
                    if record.isWorkBlock || (kinds[record.categoryID] ?? fallbackKind).isProductive,
                       let closed = macCoverage.add(start, end) { closeCoverage(closed) }
                }
            }
        }

        // Time: entries only where no device has anything else (and surviving silence limits), still in start order.
        if coverage.add(record, counts: isCounted) {
            emit(record, counts: isCounted)
        }
        while let held = coverage.nextItem() { emit(held.record, counts: held.counts) }
    }

    private mutating func emit(_ record: ActivityRecord, counts: Bool) {
        attention.add(record, counts: counts)
        attention.stretches.removeAll(keepingCapacity: true)
        if counts { count(record) }
    }

    private mutating func count(_ record: ActivityRecord) {
        let start = max(record.startDate, interval.start)
        let end = min(record.endDate, interval.end)
        guard end > start, end.timeIntervalSince(start) >= 1 else { return }

        let kind = kinds[record.categoryID] ?? fallbackKind
        let device = record.deviceKind

        slots.forEachSlice(from: start, to: end) { day, from, to in
            let seconds = to.timeIntervalSince(from)
            tallies[day].measures.add(kind, seconds)
            if tallies[day].firstActivity.map({ from < $0 }) ?? true { tallies[day].firstActivity = from }
            if tallies[day].lastActivity.map({ to > $0 }) ?? true { tallies[day].lastActivity = to }
            switch device {
            case .mac:
                tallies[day].mac += seconds
            case .iPhone:
                tallies[day].iPhone += seconds
                if tallies[day].firstPhoneUse.map({ from < $0 }) ?? true { tallies[day].firstPhoneUse = from }
                if kind == .leisure || kind == .distraction { tallies[day].phoneOffTask += seconds }
            case .iPad:
                tallies[day].iPad += seconds
                if kind == .learning { tallies[day].iPadLearning += seconds }
            }
        }

        if let closed = union.add(start, end) { closeUnion(closed) }
        // A focus entry's uncovered time is no app or site: it neither switches nor splits a switch.
        if !FocusEntry.isEntry(record) { countSwitch(record, start: start, end: end) }

        switch device {
        case .mac:
            if let closed = macUnion.add(start, end) { closeMacUnion(closed) }
            if kind.isProductive, let closed = macWork.add(start, end) { closeMacWork(closed) }
        case .iPhone, .iPad:
            if let closed = mobile.add(start, end) { mobileSpans.append(closed) }
            if device == .iPhone {
                addWindowed(start, end, windows: nights) { $0.lateNightPhone += $1 }
                if lastPhoneEnd.map({ start.timeIntervalSince($0) >= Self.phoneSessionGap }) ?? true,
                   let day = slots.index(of: start) {
                    tallies[day].phoneSessions += 1
                }
                lastPhoneEnd = max(lastPhoneEnd ?? end, end)
            } else {
                addWindowed(start, end, windows: evenings) { $0.iPadEvening += $1 }
            }
        }
    }

    public mutating func finish() -> DailyMetrics {
        coverage.finish()
        while let held = coverage.nextItem() { emit(held.record, counts: held.counts) }
        if let closed = union.close() { closeUnion(closed) }
        if let closed = workBlocks.close() { closeWorkBlocks(closed) }
        if let closed = macUnion.close() { closeMacUnion(closed) }
        if let closed = macWork.close() { closeMacWork(closed) }
        if let closed = macCoverage.close() { closeCoverage(closed) }
        if let closed = mobile.close() { mobileSpans.append(closed) }

        attention.finish()
        for (index, score) in attention.scores(goals: goals, now: now, calendar: calendar).enumerated() where tallies.indices.contains(index) {
            tallies[index].score = score
            tallies[index].measures.attention = score.day
            tallies[index].measures.deepWork = score.day.deep
            tallies[index].measures.score = score.score.map { Double($0.value) }
        }

        // iPhone and iPad time inside Mac focus: both lists are sorted and non-overlapping.
        var cover = 0
        for span in mobileSpans {
            while cover < coverageSpans.count && coverageSpans[cover].end <= span.start { cover += 1 }
            var index = cover
            while index < coverageSpans.count && coverageSpans[index].start < span.end {
                let from = max(span.start, coverageSpans[index].start)
                let to = min(span.end, coverageSpans[index].end)
                if to > from { spread(from, to) { $0.mobileDuringFocus += $1 } }
                index += 1
            }
        }
        coverageSpans = []
        mobileSpans = []

        if let since = blockedSince {
            for index in tallies.indices {
                let key = BlockedAttemptsLog.dayKey(tallies[index].start, calendar: calendar)
                guard key >= since else { continue }
                tallies[index].blockedAttempts = key == blockedToday?.key ? blockedToday?.total : (blocked[key] ?? 0)
            }
        }
        return DailyMetrics(days: tallies, deviceKind: deviceKind, now: now)
    }

    // MARK: Stretches

    private mutating func spread(_ start: Date, _ end: Date, _ apply: (inout DayTally, TimeInterval) -> Void) {
        slots.forEachSlice(from: start, to: end) { day, from, to in
            apply(&tallies[day], to.timeIntervalSince(from))
        }
    }

    private mutating func closeUnion(_ span: DateInterval) {
        spread(span.start, span.end) { $0.measures.wallClock += $1 }
    }

    private mutating func closeWorkBlocks(_ span: DateInterval) {
        spread(span.start, span.end) { $0.focusTimer += $1 }
    }

    private mutating func closeMacUnion(_ span: DateInterval) {
        spread(span.start, span.end) { $0.macWallClock += $1 }
    }

    private mutating func closeMacWork(_ span: DateInterval) {
        guard !schedule.isEmpty else { return }
        // The first scheduled block that ends after the span starts.
        var low = 0
        var high = schedule.count
        while low < high {
            let mid = (low + high) / 2
            if schedule[mid].interval.end <= span.start { low = mid + 1 } else { high = mid }
        }
        var index = low
        while index < schedule.count && schedule[index].interval.start < span.end {
            let block = schedule[index]
            let overlap = min(span.end, block.interval.end).timeIntervalSince(max(span.start, block.interval.start))
            if overlap > 0 { tallies[block.day].scheduledFocus += overlap }
            index += 1
        }
    }

    private mutating func closeCoverage(_ span: DateInterval) {
        spread(span.start, span.end) { $0.macFocusCoverage += $1 }
        coverageSpans.append(span)
    }

    /// Adds the part of `start..<end` inside each day's window to that day.
    private mutating func addWindowed(_ start: Date, _ end: Date, windows: [DateInterval], _ apply: (inout DayTally, TimeInterval) -> Void) {
        guard !windows.isEmpty else { return }
        // A window can begin the day before the span (05:00 belongs to the night before).
        let first = max(0, (slots.index(of: start) ?? 0) - 1)
        var day = first
        while day < windows.count && windows[day].start < end {
            let overlap = min(end, windows[day].end).timeIntervalSince(max(start, windows[day].start))
            if overlap > 0 { apply(&tallies[day], overlap) }
            day += 1
        }
    }

    private mutating func countSwitch(_ record: ActivityRecord, start: Date, end: Date) {
        let bundle = record.bundleID.lowercased()
        let name = record.appName.lowercased()
        let domain = record.domain ?? ""
        let slot = deviceSlot(record.deviceID)
        defer { lastOnDevice[slot] = (end, bundle, name, domain) }
        guard let last = lastOnDevice[slot], start.timeIntervalSince(last.end) <= AnalyticsAccumulator.switchWindow,
              last.bundle != bundle || last.name != name || last.domain != domain,
              let day = slots.index(of: start) else { return }
        tallies[day].measures.switches += 1
        if record.deviceKind == .mac { tallies[day].macSwitches += 1 }
    }

    private mutating func deviceSlot(_ id: String) -> Int {
        if lastDeviceSlot < deviceIDs.count, deviceIDs[lastDeviceSlot] == id { return lastDeviceSlot }
        if let slot = deviceIDs.firstIndex(of: id) {
            lastDeviceSlot = slot
        } else {
            deviceIDs.append(id)
            lastOnDevice.append(nil)
            lastDeviceSlot = deviceIDs.count - 1
        }
        return lastDeviceSlot
    }
}

/// A stretch of time grown by records in start order; hands back the previous stretch when a record starts past it.
struct DailyRun {
    let tolerance: TimeInterval
    private var start: Date?
    private var end: Date?

    init(tolerance: TimeInterval) {
        self.tolerance = tolerance
    }

    mutating func add(_ from: Date, _ to: Date) -> DateInterval? {
        if start != nil, let end, from.timeIntervalSince(end) <= tolerance {
            self.end = max(end, to)
            return nil
        }
        let closed = close()
        start = from
        end = to
        return closed
    }

    mutating func close() -> DateInterval? {
        defer { start = nil; end = nil }
        guard let start, let end, end > start else { return nil }
        return DateInterval(start: start, end: end)
    }
}
