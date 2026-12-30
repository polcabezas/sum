import Foundation

// The focus score: how much focused work a day held, less what leisure and distraction cost it.
//
//     score = focus points − leisure cost − distraction cost, kept between 0 and 100
//
//     focus points      min(1, focus ÷ goal) × (60 + 40 × deep share)
//     leisure cost      3.5 × (leisure hours − cancelled hours)²
//     cancelled hours   half of each hour of deep work beyond the goal, up to the leisure there was
//     distraction cost  15 × hours + 5 × hours², with 2 minutes added per interruption
//
// This is the only place the formula lives. `FocusAttention` decides what counts as each kind of time. The numbers
// are judgement calls, chosen so days score the way they feel; nothing here comes from research.

/// One day's time as the score sees it: each minute once, whatever the number of devices in use.
public struct FocusDay: Sendable, Hashable {
    /// Work and Learning, the entry's own time away from screens, and short Neutral time that served them.
    public var focus: TimeInterval = 0
    /// The part of `focus` inside stretches long enough to be deep work.
    public var deep: TimeInterval = 0
    /// Entertainment and social time otherwise.
    public var leisure: TimeInterval = 0
    /// Entertainment and social time on any device during an entry, or while working on a Mac.
    public var distraction: TimeInterval = 0
    /// How many separate times a distraction began.
    public var interruptions = 0
    /// The longest unbroken stretch of focus.
    public var longest: TimeInterval = 0
    /// Anything at all was tracked.
    public var isTracked = false

    public init(focus: TimeInterval = 0, deep: TimeInterval = 0, leisure: TimeInterval = 0, distraction: TimeInterval = 0, interruptions: Int = 0) {
        self.focus = focus
        self.deep = deep
        self.leisure = leisure
        self.distraction = distraction
        self.interruptions = interruptions
    }

    public var deepShare: Double { focus > 0 ? min(1, deep / focus) : 0 }

    static func + (a: FocusDay, b: FocusDay) -> FocusDay {
        var sum = FocusDay(focus: a.focus + b.focus, deep: a.deep + b.deep, leisure: a.leisure + b.leisure,
                           distraction: a.distraction + b.distraction, interruptions: a.interruptions + b.interruptions)
        sum.longest = max(a.longest, b.longest)
        sum.isTracked = a.isTracked || b.isTracked
        return sum
    }
}

/// A day's score and the parts it is made of.
public struct FocusScore: Sendable, Hashable {
    /// Points for focus alone, and the share of them that depends on depth.
    public static let basePoints = 60.0
    public static let depthPoints = 40.0
    /// Points an hour of leisure costs; it grows with the square of the hours.
    public static let leisureWeight = 3.5
    /// Hours of leisure each hour of deep work beyond the goal cancels.
    public static let cancelRate = 0.5
    /// Points an hour of distraction costs, and how fast that grows.
    public static let distractionWeight = 15.0
    public static let distractionGrowth = 5.0
    /// Time each interruption adds to the distraction, for the effort of refocusing.
    public static let refocusTime: TimeInterval = 2 * 60

    public let goal: TimeInterval
    public let focusPoints: Double
    public let cancelledLeisure: TimeInterval
    public let leisureCost: Double
    public let distractionCost: Double

    public init(_ day: FocusDay, goal: TimeInterval = FocusGoals.defaultGoal) {
        let goal = max(FocusGoals.hoursRange.lowerBound * 3600, goal)
        self.goal = goal
        focusPoints = min(1, day.focus / goal) * (Self.basePoints + Self.depthPoints * day.deepShare)
        cancelledLeisure = min(day.leisure, max(0, day.deep - goal) * Self.cancelRate)
        let leisure = (day.leisure - cancelledLeisure) / 3600
        leisureCost = Self.leisureWeight * leisure * leisure
        let distraction = (day.distraction + Double(day.interruptions) * Self.refocusTime) / 3600
        distractionCost = Self.distractionWeight * distraction + Self.distractionGrowth * distraction * distraction
    }

    /// 0 to 100.
    public var value: Int {
        Int(min(100, max(0, focusPoints - leisureCost - distractionCost)).rounded())
    }
}

/// One day with its goal: what it scored and whether it counts towards averages.
public struct FocusDayScore: Sendable, Hashable {
    public var start: Date
    public var day: FocusDay
    /// An active day. Inactive ones (weekends, unless changed) show a score when there was work, but never count
    /// towards an average.
    public var isWorkday: Bool
    /// nil on a day with nothing tracked, on a day off without any focus, and before tracking was complete.
    public var score: FocusScore?
    /// The day is whole: over by now, and all of it inside the period measured.
    public var isWhole: Bool
    /// From before tracking was complete (`FocusGoals.scoresFrom`).
    public var isEarly: Bool

    public init(start: Date, end: Date, day: FocusDay, goals: FocusGoals, within interval: DateInterval, now: Date, calendar: Calendar) {
        self.start = start
        self.day = day
        let goal = goals.goal(on: start, calendar: calendar)
        isWorkday = goal.isWorkday
        isEarly = goals.isEarly(start, calendar: calendar)
        score = !isEarly && day.isTracked && (goal.isWorkday || day.focus > 0) ? FocusScore(day, goal: goal.seconds) : nil
        isWhole = end <= now && interval.start <= start && end <= interval.end
    }
}

extension Sequence where Element == FocusDayScore {
    /// A period's score: the average of its working days that are over. With none of those yet, the working day
    /// under way; with only days off, theirs. nil when no day has one.
    public var periodScore: Double? {
        var whole: (sum: Int, count: Int) = (0, 0), partial = (0, 0), off = (0, 0)
        for day in self {
            guard let value = day.score?.value else { continue }
            if !day.isWorkday {
                off = (off.0 + value, off.1 + 1)
            } else if day.isWhole {
                whole = (whole.sum + value, whole.count + 1)
            } else {
                partial = (partial.0 + value, partial.1 + 1)
            }
        }
        for (sum, count) in [whole, partial, off] where count > 0 { return Double(sum) / Double(count) }
        return nil
    }
}

// MARK: - Goal

/// The daily focus goal and the days it is for, with its history: a day keeps the goal it had, so changing the goal
/// never rewrites past scores. Shared between devices, newest edit wins.
public struct FocusGoals: Codable, Sendable, Hashable {
    public struct Goal: Codable, Sendable, Hashable {
        /// The first day it holds, as "yyyy-MM-dd"; empty for the one there from the start.
        public var from: String
        public var hours: Double
        /// `Calendar` weekdays: 1 is Sunday.
        public var weekdays: Set<Int>

        public init(from: String, hours: Double, weekdays: Set<Int>) {
            self.from = from
            self.hours = hours
            self.weekdays = weekdays
        }
    }

    public static let defaultHours = 4.0
    public static let defaultGoal: TimeInterval = defaultHours * 3600
    public static let hoursRange = 0.5...12.0
    public static let standard = FocusGoals()

    /// Oldest first; never empty.
    public private(set) var history: [Goal]
    public var updatedAt: Date?
    /// The first day tracked completely, as "yyyy-MM-dd". Older days were filled in later from what the devices
    /// remembered, or have gaps: they can be looked at, but have no score and stay out of averages, ranges and
    /// comparisons. Each device works it out from its sessions, so it's neither saved nor shared with the goal.
    public var scoresFrom: String?

    /// Live tracking began on 12 December 2026, but both Macs missed stretches of its first three days.
    public static let firstCompleteDay = "2026-12-15"

    /// Where scores start when a Mac first tracked live on `day`.
    public static func scoresFrom(firstLiveDay day: String) -> String { max(day, firstCompleteDay) }

    /// Days switched by hand, as "yyyy-MM-dd": they keep what was chosen whatever the weekdays say, then or later.
    public private(set) var days: [String: DayChoice] = [:]

    public struct DayChoice: Codable, Sendable, Hashable {
        public var isActive: Bool
        public var updatedAt: Date
    }

    private enum CodingKeys: String, CodingKey { case history, updatedAt, days }

    public func isEarly(_ day: Date, calendar: Calendar = .current) -> Bool {
        guard let scoresFrom else { return false }
        return BlockedAttemptsLog.dayKey(day, calendar: calendar) < scoresFrom
    }

    /// Where the days that count begin; nil when all do.
    public func countedFrom(calendar: Calendar = .current) -> Date? {
        guard let parts = scoresFrom?.split(separator: "-").compactMap({ Int($0) }), parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    public init() {
        history = [Goal(from: "", hours: Self.defaultHours, weekdays: [2, 3, 4, 5, 6])]
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let saved = try values.decode([Goal].self, forKey: .history).sorted { $0.from < $1.from }
        history = saved.isEmpty ? Self.standard.history : saved
        updatedAt = try values.decodeIfPresent(Date.self, forKey: .updatedAt)
        days = try values.decodeIfPresent([String: DayChoice].self, forKey: .days) ?? [:]
    }

    public var current: Goal { history[history.count - 1] }

    /// Sets the goal from today on.
    public mutating func set(hours: Double, weekdays: Set<Int>, on date: Date = .now, calendar: Calendar = .current) {
        let hours = min(Self.hoursRange.upperBound, max(Self.hoursRange.lowerBound, hours))
        let goal = Goal(from: BlockedAttemptsLog.dayKey(date, calendar: calendar), hours: hours, weekdays: weekdays)
        history.removeAll { $0.from >= goal.from }
        if history.isEmpty || current.hours != hours || current.weekdays != weekdays { history.append(goal) }
        updatedAt = max(date.wholeSecond, (updatedAt ?? .distantPast).addingTimeInterval(1))
    }

    /// Applies `hours` from `scope` onward (optionally backpropagating over past days) while preserving each
    /// period's weekday schedule.
    public mutating func applyHours(
        _ rawHours: Double,
        scope: GoalBackfillScope,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        let hours = min(Self.hoursRange.upperBound, max(Self.hoursRange.lowerBound, rawHours))
        switch scope {
        case .todayOnly:
            set(hours: hours, weekdays: current.weekdays, on: now, calendar: calendar)
            return
        case .allData:
            history = history.map { Goal(from: $0.from, hours: hours, weekdays: $0.weekdays) }
        default:
            let fromDate = scope.startDate(now: now, calendar: calendar) ?? calendar.startOfDay(for: now)
            let fromKey = BlockedAttemptsLog.dayKey(fromDate, calendar: calendar)
            let activeBefore = history.last { $0.from <= fromKey } ?? history[0]
            var next: [Goal] = []
            for item in history where item.from < fromKey {
                next.append(item)
            }
            if !history.contains(where: { $0.from == fromKey }) {
                next.append(Goal(from: fromKey, hours: hours, weekdays: activeBefore.weekdays))
            }
            for item in history where item.from >= fromKey {
                next.append(Goal(from: item.from, hours: hours, weekdays: item.weekdays))
            }
            history = next
        }
        // Collapse consecutive entries with identical hours and weekdays.
        var compacted: [Goal] = []
        for item in history.sorted(by: { $0.from < $1.from }) {
            if let last = compacted.last, last.hours == item.hours && last.weekdays == item.weekdays { continue }
            compacted.append(item)
        }
        history = compacted.isEmpty ? [Goal(from: "", hours: hours, weekdays: current.weekdays)] : compacted
        updatedAt = max(now.wholeSecond, (updatedAt ?? .distantPast).addingTimeInterval(1))
    }

    /// Returns a copy with `hours` applied across `scope` without mutating `self` (used for live impact preview).
    public func applyingHours(_ hours: Double, scope: GoalBackfillScope, now: Date = .now, calendar: Calendar = .current) -> FocusGoals {
        var copy = self
        copy.applyHours(hours, scope: scope, now: now, calendar: calendar)
        return copy
    }

    /// Whether `day` counts: as chosen for that day, else by its weekday.
    public func isActive(_ day: Date, calendar: Calendar = .current) -> Bool { goal(on: day, calendar: calendar).isWorkday }

    /// Switches one day on or off.
    public mutating func setActive(_ isActive: Bool, on day: Date, now: Date = .now, calendar: Calendar = .current) {
        let key = BlockedAttemptsLog.dayKey(day, calendar: calendar)
        // Always later than the last, so two quick clicks end the same everywhere.
        let last = days[key]?.updatedAt.addingTimeInterval(1) ?? .distantPast
        days[key] = DayChoice(isActive: isActive, updatedAt: max(now.wholeSecond, last))
    }

    /// Takes in what another device has: its goal when it's newer, and each day's newest choice.
    public func merged(with other: FocusGoals) -> FocusGoals {
        var result = self
        if other.updatedAt != nil, isOlder(than: other) {
            result.history = other.history
            result.updatedAt = other.updatedAt
        }
        result.days.merge(other.days) { mine, theirs in
            let a = mine.updatedAt.wholeSecond, b = theirs.updatedAt.wholeSecond
            return a == b ? (mine.isActive ? mine : theirs) : (a > b ? mine : theirs)
        }
        return result
    }

    /// Edited before `other`; in the same second, the same one everywhere.
    public func isOlder(than other: FocusGoals) -> Bool {
        let mine = updatedAt?.wholeSecond ?? .distantPast, theirs = other.updatedAt?.wholeSecond ?? .distantPast
        guard mine == theirs else { return mine < theirs }
        return orderKey < other.orderKey
    }

    private var orderKey: String {
        history.map { "\($0.from) \($0.hours) \($0.weekdays.sorted())" }.joined(separator: "|")
    }

    public func goal(on day: Date, calendar: Calendar = .current) -> (seconds: TimeInterval, isWorkday: Bool) {
        let key = history.count == 1 && days.isEmpty ? "" : BlockedAttemptsLog.dayKey(day, calendar: calendar)
        let goal = history.last { $0.from <= key } ?? history[0]
        return (goal.hours * 3600, days[key]?.isActive ?? goal.weekdays.contains(calendar.component(.weekday, from: day)))
    }

    /// A goal from the person's typical working day, once there are about three weeks to go by: the median focus of
    /// the last 21 days' working days, to the half hour. nil while there is too little history, when the goal is
    /// newer than that, or when it is already about right.
    public func suggestion(from days: [DayTally], now: Date = .now, calendar: Calendar = .current) -> Double? {
        let today = calendar.startOfDay(for: now)
        guard let since = calendar.date(byAdding: .day, value: -21, to: today),
              let first = days.first(where: { $0.hasActivity && $0.score?.isEarly != true })?.start, first <= since,
              current.from <= BlockedAttemptsLog.dayKey(since, calendar: calendar) else { return nil }
        let focus = days
            .filter { $0.start >= since && $0.start < today && $0.hasActivity && goal(on: $0.start, calendar: calendar).isWorkday }
            .map(\.attention.focus)
            .sorted()
        guard focus.count >= 10 else { return nil }
        let middle = focus.count / 2
        let median = focus.count % 2 == 1 ? focus[middle] : (focus[middle - 1] + focus[middle]) / 2
        let hours = min(Self.hoursRange.upperBound, max(1, (median / 1800).rounded() / 2))
        return abs(hours - current.hours) >= 0.5 ? hours : nil
    }
}

// MARK: - Goal Backpropagation Scope & Impact Preview

/// How far back a new daily focus goal should be applied to historical focus scores.
public enum GoalBackfillScope: Sendable, Hashable, Identifiable {
    case todayOnly
    case days7
    case days14
    case days30
    case months3
    case months6
    case year1
    case allData
    case custom(Date)

    public var id: String {
        switch self {
        case .todayOnly: return "todayOnly"
        case .days7: return "days7"
        case .days14: return "days14"
        case .days30: return "days30"
        case .months3: return "months3"
        case .months6: return "months6"
        case .year1: return "year1"
        case .allData: return "allData"
        case .custom: return "custom"
        }
    }

    public var title: String {
        switch self {
        case .todayOnly: return "Today only"
        case .days7: return "7 days"
        case .days14: return "14 days"
        case .days30: return "30 days"
        case .months3: return "3 months"
        case .months6: return "6 months"
        case .year1: return "1 year"
        case .allData: return "All data"
        case .custom: return "Custom date"
        }
    }

    /// Predefined backfill ranges (excluding `.todayOnly` and `.custom`).
    public static let presets: [GoalBackfillScope] = [.days7, .days14, .days30, .months3, .months6, .year1, .allData]

    /// First calendar day affected (inclusive), or `nil` for `.allData`.
    public func startDate(now: Date = .now, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .todayOnly: return today
        case .days7: return calendar.date(byAdding: .day, value: -6, to: today)
        case .days14: return calendar.date(byAdding: .day, value: -13, to: today)
        case .days30: return calendar.date(byAdding: .day, value: -29, to: today)
        case .months3: return calendar.date(byAdding: .month, value: -3, to: today)
        case .months6: return calendar.date(byAdding: .month, value: -6, to: today)
        case .year1: return calendar.date(byAdding: .year, value: -1, to: today)
        case .allData: return nil
        case .custom(let date): return min(today, calendar.startOfDay(for: date))
        }
    }
}

/// Live preview of how changing the daily focus goal over a chosen backfill scope changes historical Focus Scores.
public struct FocusGoalImpact: Sendable, Hashable {
    public struct DayDiff: Sendable, Hashable, Identifiable {
        public var id: Date { start }
        public var start: Date
        public var isActive: Bool
        public var focusSeconds: TimeInterval
        public var oldGoalSeconds: TimeInterval
        public var newGoalSeconds: TimeInterval
        public var oldScore: Int
        public var newScore: Int
        public var delta: Int { newScore - oldScore }
    }

    /// Every scored day inside the scope, newest first.
    public var days: [DayDiff]
    public var averageBefore: Double?
    public var averageAfter: Double?
    public var increasedCount: Int
    public var decreasedCount: Int
    public var unchangedCount: Int
    public var largestShift: DayDiff?

    public var averageDelta: Double? {
        guard let before = averageBefore, let after = averageAfter else { return nil }
        return after - before
    }

    public var changedCount: Int { increasedCount + decreasedCount }

    /// Computes score impact over `days` (e.g. `DayTally`s from `DailyMetricsBuilder`) when replacing `before` with `after`
    /// starting at `scope.startDate(now:calendar:)` (or all days for `.allData`).
    public static func compute(
        days: [DayTally],
        before: FocusGoals,
        after: FocusGoals,
        scope: GoalBackfillScope,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> FocusGoalImpact {
        let from = scope.startDate(now: now, calendar: calendar)
        var diffs: [DayDiff] = []
        var up = 0
        var down = 0
        var same = 0
        var biggest: DayDiff?

        for tally in days {
            if let from, tally.start < from { continue }
            guard !before.isEarly(tally.start, calendar: calendar), tally.attention.isTracked else { continue }
            let oldGoal = before.goal(on: tally.start, calendar: calendar)
            let newGoal = after.goal(on: tally.start, calendar: calendar)
            guard oldGoal.isWorkday || tally.attention.focus > 0 else { continue }
            let oldScore = FocusScore(tally.attention, goal: oldGoal.seconds).value
            let newScore = FocusScore(tally.attention, goal: newGoal.seconds).value
            let diff = DayDiff(
                start: tally.start,
                isActive: oldGoal.isWorkday,
                focusSeconds: tally.attention.focus,
                oldGoalSeconds: oldGoal.seconds,
                newGoalSeconds: newGoal.seconds,
                oldScore: oldScore,
                newScore: newScore
            )
            diffs.append(diff)
            if diff.delta > 0 { up += 1 } else if diff.delta < 0 { down += 1 } else { same += 1 }
            if diff.delta != 0, abs(diff.delta) > abs(biggest?.delta ?? 0) { biggest = diff }
        }
        diffs.sort { $0.start > $1.start }
        // Match the app's period average rule: average active days, falling back to all days if none are active.
        let activeDiffs = diffs.filter(\.isActive)
        let averaged = activeDiffs.isEmpty ? diffs : activeDiffs
        let count = averaged.count
        let sumBefore = averaged.reduce(0) { $0 + $1.oldScore }
        let sumAfter = averaged.reduce(0) { $0 + $1.newScore }
        return FocusGoalImpact(
            days: diffs,
            averageBefore: count > 0 ? Double(sumBefore) / Double(count) : nil,
            averageAfter: count > 0 ? Double(sumAfter) / Double(count) : nil,
            increasedCount: up,
            decreasedCount: down,
            unchangedCount: same,
            largestShift: biggest
        )
    }
}
