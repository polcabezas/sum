import Foundation

/// The Overview's headline numbers. Each is one of Analytics' daily metrics, measured the same way, set against
/// the person's normal range for it: the 25th–75th percentile of the 30 days before (`MetricBaseline`).
///
/// - Today: the value so far against the same metric on each of the 30 days before *by the same time of day*, so
///   a morning is never judged against whole days. A day with activity but none of it yet by that time counts as
///   nothing for amounts (0 minutes, 0 attempts) and is left out for rates and shares.
/// - A past day: the whole day against the 30 days before it, as Analytics shows it.
/// - Longer periods: the daily average of the period's whole days (today's partial day left out) against the
///   average of those days' normal ranges, as Analytics' weekly and monthly points do. A running period whose
///   only day so far is today reads as today.
public struct BriefKPIs: Sendable, Hashable {
    /// What the values are and what they are compared with.
    public enum Basis: Sendable, Hashable {
        /// Today so far, at this moment, against earlier days by the same time of day.
        case todaySoFar(asOf: Date)
        /// One whole day.
        case day(Date)
        /// The daily average over this many whole days.
        case dailyAverage(days: Int)
    }

    public struct Item: Sendable, Hashable, Identifiable {
        public var id: DailyMetric.ID { metric.id }
        public var metric: DailyMetric
        /// nil when there is nothing to measure (no activity, or none on the device the metric is about).
        public var value: Double?
        /// The normal range the value is compared with; nil while there is too little history.
        public var range: ClosedRange<Double>?
        public var status: MetricStatus
        /// Days with a value in the 30 days the range comes from (for the last day, in a daily average).
        public var history: Int

        public var tone: MetricTone { status.tone(for: metric.direction) }

        public init(metric: DailyMetric, value: Double?, range: ClosedRange<Double>?, status: MetricStatus, history: Int) {
            self.metric = metric
            self.value = value
            self.range = range
            self.status = status
            self.history = history
        }
    }

    public var basis: Basis
    public var items: [Item]

    public subscript(metric: DailyMetric.ID) -> Item? { items.first { $0.metric.id == metric } }

    /// The cards the Overview shows, in order.
    public static let overview: [DailyMetric.ID] = [.focusTime, .deepWork, .offTask, .contextSwitches, .blockedAttempts]

    // MARK: - Periods

    /// What a period's numbers measure, and the days they come from: today so far when the period is today (or a
    /// running one with no whole day yet), one whole day, or the daily average of the period's whole days: with
    /// `goals`, only the active ones are counted, unless none is.
    public static func basis(for period: BriefPeriod, goals: FocusGoals? = nil, now: Date = .now, calendar: Calendar = .current) -> (basis: Basis, measured: DateInterval) {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)
        let range = period.interval(now: now, calendar: calendar)
        let firstDay = calendar.startOfDay(for: min(range.start, today))
        let singleDay = calendar.date(byAdding: .day, value: 1, to: firstDay).map { range.end <= $0 } ?? true

        // Whole days: those over before today began.
        let wholeEnd = min(range.end, today)
        if range.end > today && (singleDay || wholeEnd <= firstDay) {
            return (.todaySoFar(asOf: now), DateInterval(start: today, end: tomorrow))
        }
        if singleDay {
            return (.day(firstDay), DateInterval(start: firstDay, end: max(firstDay, wholeEnd)))
        }
        let count = calendar.dateComponents([.day], from: firstDay, to: wholeEnd).day ?? 0
        let active = goals.map { goals in
            (0..<count).count { offset in
                calendar.date(byAdding: .day, value: offset, to: firstDay).map {
                    goals.isActive($0, calendar: calendar) && !goals.isEarly($0, calendar: calendar)
                } ?? false
            }
        } ?? 0
        return (.dailyAverage(days: max(1, active > 0 ? active : count)), DateInterval(start: firstDay, end: max(firstDay, wholeEnd)))
    }

    /// The days an average takes: the active ones with a value, or every day with one when none of them is active.
    static func averaged(_ days: some Sequence<Int>, values: [Double?], active: [Bool]) -> [Int] {
        let present = days.filter { values[$0] != nil }
        let counted = present.filter { active[$0] }
        return counted.isEmpty ? present : counted
    }

    /// The last measured day against its range, or the average of the measured days against the average of
    /// their ranges.
    public static func item(_ metric: DailyMetric, values: [Double?], baseline: MetricBaseline, active: [Bool], measured: [Int], average: Bool) -> Item {
        guard let last = measured.last else {
            return Item(metric: metric, value: nil, range: nil, status: .noData, history: 0)
        }
        guard average else {
            return Item(metric: metric, value: values[last], range: baseline.range(at: last),
                        status: baseline.status(of: values[last], at: last), history: baseline.history[last])
        }
        let days = averaged(measured, values: values, active: active)
        let present = days.compactMap { values[$0] }
        let value = present.isEmpty ? nil : present.reduce(0, +) / Double(present.count)
        let lows = days.compactMap { baseline.low[$0] }
        let highs = days.compactMap { baseline.high[$0] }
        var range: ClosedRange<Double>?
        if !lows.isEmpty, !highs.isEmpty {
            let low = lows.reduce(0, +) / Double(lows.count)
            range = low...max(low, highs.reduce(0, +) / Double(highs.count))
        }
        let status: MetricStatus
        if let value, let range {
            status = value < range.lowerBound ? .below : (value > range.upperBound ? .above : .normal)
        } else {
            status = baseline.status(of: value, at: last)
        }
        return Item(metric: metric, value: value, range: range, status: status, history: baseline.history[last])
    }

    // MARK: - Building

    /// Collects records in start order (as `SumStore.forEachSession` hands them over) and works the numbers out
    /// at the end. It keeps per-day sums only, plus today's comparison clips of the 30 days before.
    public struct Builder {
        /// What to read: the 30 days before the first day measured, through the end of the last.
        public let readInterval: DateInterval
        private let metrics: [DailyMetric]
        private let basis: Basis
        /// The days measured: the last day for today and a single day, the period's whole days for an average.
        private let measured: DateInterval
        private var full: DailyMetricsBuilder
        /// Today only: each day cut at the time of day it is now.
        private var cut: DailyMetricsBuilder?
        private let cutWindows: [DateInterval]
        private let days: DayBoundaries
        private var clips: [ActivityRecord] = []
        private let includeSampleData: Bool
        private let deviceKinds: Set<DeviceKind>
        private let window: Int

        public init(
            period: BriefPeriod,
            metrics: [DailyMetric.ID] = BriefKPIs.overview,
            deviceKinds: Set<DeviceKind> = [],
            categories: [CategoryDescriptor],
            includeSampleData: Bool = true,
            goals: FocusGoals = .standard,
            blocked: BlockedAttemptsLog? = nil,
            schedules: [FocusSchedule] = [],
            window: Int = MetricBaseline.defaultWindow,
            now: Date = .now,
            calendar: Calendar = .current
        ) {
            self.metrics = metrics.map(DailyMetric.named)
            self.includeSampleData = includeSampleData
            self.deviceKinds = deviceKinds
            self.window = max(1, window)
            (basis, measured) = BriefKPIs.basis(for: period, goals: goals, now: now, calendar: calendar)

            let start = calendar.date(byAdding: .day, value: -max(1, window), to: measured.start) ?? measured.start
            readInterval = DateInterval(start: start, end: max(start, measured.end))
            full = DailyMetricsBuilder(days: readInterval, deviceKinds: deviceKinds, schedules: schedules, categories: categories,
                                       includeSampleData: includeSampleData, goals: goals, blocked: blocked, now: now, calendar: calendar)
            days = DayBoundaries(covering: readInterval, calendar: calendar)

            if case .todaySoFar = basis {
                let time = calendar.dateComponents([.hour, .minute, .second], from: now)
                cutWindows = days.starts.dropLast().map { day in
                    let same = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day) ?? day
                    let end = calendar.date(byAdding: .day, value: 1, to: day) ?? day
                    return DateInterval(start: day, end: min(max(day, same), end))
                }
                let clock = Double((time.hour ?? 0) * 3600 + (time.minute ?? 0) * 60 + (time.second ?? 0))
                cut = DailyMetricsBuilder(days: readInterval, deviceKinds: deviceKinds, categories: categories,
                                          includeSampleData: includeSampleData, goals: goals, blocked: blocked, blockedBefore: clock,
                                          now: now, calendar: calendar)
            } else {
                cutWindows = []
            }
        }

        public mutating func add(_ record: ActivityRecord) {
            full.add(record)
            guard cut != nil, record.endDate > readInterval.start, record.startDate < readInterval.end,
                  includeSampleData || !record.isSampleData else { return }
            // The part of it in each day's window, up to the time of day it is now.
            var touched: [Int] = []
            days.forEachSlice(from: record.startDate, to: record.endDate) { day, _ in touched.append(day) }
            for day in touched where cutWindows.indices.contains(day) {
                if let clip = record.clamped(to: cutWindows[day]) { clips.append(clip) }
            }
        }

        public mutating func finish() -> BriefKPIs {
            let wholeDays = full.finish()
            var cutDays: DailyMetrics?
            if var cut {
                // Clips of a record that ran past midnight can land after later records: put them in order.
                clips.sort { ($0.startDate, $0.id) < ($1.startDate, $1.id) }
                for clip in clips { cut.add(clip) }
                clips = []
                cutDays = cut.finish()
            }
            let measuredDays = wholeDays.days.indices.filter { measured.start <= wholeDays.days[$0].start && wholeDays.days[$0].start < measured.end }
            let active = wholeDays.days.map(\.counts)
            let items = metrics.map { metric -> Item in
                let fullValues = wholeDays.days.map { metric.value(on: $0) }
                guard let cutDays else {
                    return item(metric, values: fullValues, active: active, measured: measuredDays, average: isAverage)
                }
                // By this time of day: a day with activity but none yet by now has done nothing so far, for amounts.
                let additive = metric.unit.isAdditive
                var values = cutDays.days.indices.map { index -> Double? in
                    metric.value(on: cutDays.days[index]) ?? (additive && fullValues[index] != nil ? 0 : nil)
                }
                if let last = values.indices.last { values[last] = metric.value(on: cutDays.days[last]) }
                return item(metric, values: values, active: active, measured: measuredDays, average: false)
            }
            return BriefKPIs(basis: basis, items: items)
        }

        private var isAverage: Bool {
            if case .dailyAverage = basis { return true }
            return false
        }

        private func item(_ metric: DailyMetric, values: [Double?], active: [Bool], measured: [Int], average: Bool) -> Item {
            let counted = zip(values, active).map { $1 ? $0 : nil }
            return BriefKPIs.item(metric, values: values, baseline: MetricBaseline(values: counted, window: window), active: active, measured: measured, average: average)
        }
    }
}

extension MetricUnit {
    /// Amounts that are simply nothing on a day without any: time and counts, not rates, shares or times of day.
    var isAdditive: Bool {
        switch self {
        case .duration, .count: return true
        case .score, .percent, .perHour, .timeOfDay: return false
        }
    }
}
