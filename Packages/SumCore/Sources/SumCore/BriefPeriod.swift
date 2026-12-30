import Foundation

/// The period a brief covers: a day, week, month or year, a run of days ending today, or a custom range.
/// Periods count back from the present, so "Today" stays today after midnight.
public struct BriefPeriod: Sendable, Hashable {
    public enum Span: Sendable, Hashable {
        case day, week, month, year
        /// A run of whole days ending today.
        case days(Int)
        /// Whole days picked by hand: start of the first day to the start of the day after the last.
        case range(DateInterval)
    }

    public var span: Span
    /// 0 is the period running now (or the range as picked), -1 the one before it, and so on.
    public var offset: Int

    public init(span: Span, offset: Int = 0) {
        self.span = span
        self.offset = offset
    }

    public static let today = BriefPeriod(span: .day)
    public static let yesterday = BriefPeriod(span: .day, offset: -1)
    public static let thisWeek = BriefPeriod(span: .week)
    public static let lastWeek = BriefPeriod(span: .week, offset: -1)
    public static let thisMonth = BriefPeriod(span: .month)
    public static let lastMonth = BriefPeriod(span: .month, offset: -1)
    public static let thisYear = BriefPeriod(span: .year)
    public static let lastYear = BriefPeriod(span: .year, offset: -1)
    public static func last(_ days: Int) -> BriefPeriod { BriefPeriod(span: .days(max(1, days))) }

    /// The periods offered in the picker, in order.
    public static let presets: [BriefPeriod] = [
        .today, .yesterday, .thisWeek, .lastWeek, .thisMonth, .lastMonth, .last(7), .last(30), .last(90), .thisYear, .lastYear
    ]

    /// Whole days from `from` to `to`, both included. One day becomes a day, and a run ending today becomes "Last N days".
    public static func custom(from: Date, to: Date, now: Date = .now, calendar: Calendar = .current) -> BriefPeriod {
        let today = calendar.startOfDay(for: now)
        let last = min(today, calendar.startOfDay(for: max(from, to)))
        let first = min(last, calendar.startOfDay(for: min(from, to)))
        let days = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
        if days == 1 {
            return BriefPeriod(span: .day, offset: calendar.dateComponents([.day], from: today, to: first).day ?? 0)
        }
        if last == today { return .last(days) }
        let end = calendar.date(byAdding: .day, value: 1, to: last) ?? last
        return BriefPeriod(span: .range(DateInterval(start: first, end: end)))
    }

    /// The previous (negative) or next (positive) period of the same kind and length.
    public func stepped(_ count: Int) -> BriefPeriod {
        BriefPeriod(span: span, offset: offset + count)
    }

    // MARK: - Dates

    public func interval(now: Date = .now, calendar: Calendar = .current) -> DateInterval {
        switch span {
        case .days(let count):
            let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            let end = shift(endOfToday, by: offset, calendar: calendar)
            let start = calendar.date(byAdding: .day, value: -max(1, count), to: end) ?? end
            return DateInterval(start: start, end: end)
        case .range(let range):
            return DateInterval(start: shift(range.start, by: offset, calendar: calendar), end: shift(range.end, by: offset, calendar: calendar))
        case .day, .week, .month, .year:
            let anchor = shift(now, by: offset, calendar: calendar)
            return calendar.dateInterval(of: unit ?? .day, for: anchor) ?? DateInterval(start: anchor, duration: 0)
        }
    }

    /// True while `now` falls inside the period.
    public func isRunning(now: Date = .now, calendar: Calendar = .current) -> Bool {
        let range = interval(now: now, calendar: calendar)
        return range.start <= now && now < range.end
    }

    /// The next period can be shown only once it has started.
    public func canStepForward(now: Date = .now, calendar: Calendar = .current) -> Bool {
        stepped(1).interval(now: now, calendar: calendar).start <= now
    }

    /// What this period is compared against: the previous period, cut at the same elapsed point
    /// while this one is still running (today until 14:00 against yesterday until 14:00).
    public func comparisonInterval(now: Date = .now, calendar: Calendar = .current) -> DateInterval {
        let previous = stepped(-1).interval(now: now, calendar: calendar)
        guard now < interval(now: now, calendar: calendar).end else { return previous }
        let samePoint = shift(now, by: -1, calendar: calendar)
        return DateInterval(start: previous.start, end: min(previous.end, max(previous.start, samePoint)))
    }

    /// Everything a brief needs to read: the comparison period through the end of this one.
    public func fetchInterval(now: Date = .now, calendar: Calendar = .current) -> DateInterval {
        let current = interval(now: now, calendar: calendar)
        let previous = comparisonInterval(now: now, calendar: calendar)
        return DateInterval(start: min(previous.start, current.start), end: max(previous.end, current.end))
    }

    // MARK: - Words

    /// "Today", "Last week", "Last 30 days", or the dates: "Sat 12 Dec", "8–14 Dec", "October".
    public func title(now: Date = .now, calendar: Calendar = .current) -> String {
        let range = interval(now: now, calendar: calendar)
        let sameYear = calendar.component(.year, from: range.start) == calendar.component(.year, from: now)
            && calendar.component(.year, from: range.end.addingTimeInterval(-1)) == calendar.component(.year, from: now)
        switch (span, offset) {
        case (.day, 0): return "Today"
        case (.day, -1): return "Yesterday"
        case (.week, 0): return "This week"
        case (.week, -1): return "Last week"
        case (.month, 0): return "This month"
        case (.month, -1): return "Last month"
        case (.year, 0): return "This year"
        case (.year, -1): return "Last year"
        case (.days(let count), 0): return "Last \(count) days"
        case (.day, _): return Self.format(range.start, sameYear ? "EEEdMMM" : "EEEdMMMy", calendar)
        case (.month, _): return Self.format(range.start, sameYear ? "MMMM" : "MMMMy", calendar)
        case (.year, _): return Self.format(range.start, "y", calendar)
        default:
            let formatter = DateIntervalFormatter()
            formatter.calendar = calendar
            formatter.locale = calendar.locale ?? .current
            formatter.timeZone = calendar.timeZone
            formatter.dateTemplate = sameYear ? "dMMM" : "dMMMy"
            let lastDay = range.end.addingTimeInterval(-1)
            // "1–7 Dec" within a month, "30 Nov – 6 Dec" across months.
            let sameMonth = calendar.isDate(range.start, equalTo: lastDay, toGranularity: .month)
            return formatter.string(from: range.start, to: lastDay)
                .replacingOccurrences(of: "\u{2009}", with: sameMonth ? "" : " ")
        }
    }

    /// Completes "vs 54 …": "yesterday by this time", "the week before", "last month by this point", "the 30 days before".
    public func comparisonPhrase(now: Date = .now, calendar: Calendar = .current) -> String {
        let running = isRunning(now: now, calendar: calendar)
        switch span {
        case .day: return running ? "yesterday by this time" : "the day before"
        case .week: return running ? "last week by this point" : "the week before"
        case .month: return running ? "last month by this point" : "the month before"
        case .year: return running ? "last year by this point" : "the year before"
        case .days, .range: return "the \(dayCount(calendar)) days before"
        }
    }

    // MARK: - Helpers

    private var unit: Calendar.Component? {
        switch span {
        case .day: return .day
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        case .days, .range: return nil
        }
    }

    private func dayCount(_ calendar: Calendar) -> Int {
        switch span {
        case .days(let count): return max(1, count)
        case .range(let range): return max(1, calendar.dateComponents([.day], from: range.start, to: range.end).day ?? 1)
        case .day, .week, .month, .year: return 1
        }
    }

    /// Moves a date by `count` whole periods of this kind.
    private func shift(_ date: Date, by count: Int, calendar: Calendar) -> Date {
        guard count != 0 else { return date }
        if let unit { return calendar.date(byAdding: unit, value: count, to: date) ?? date }
        return calendar.date(byAdding: .day, value: count * dayCount(calendar), to: date) ?? date
    }

    private static func format(_ date: Date, _ template: String, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = calendar.locale ?? .current
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
