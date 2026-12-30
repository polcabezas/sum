import Foundation

/// When each day's sessions last changed, so what was worked out for some days can be kept until one of them
/// changes. Today changes all the time; past days hardly ever (a sync, an edit, rules applied again).
///
/// A change with no known range (rules applied again, sample data) counts for every day. The log stays small:
/// past `limit` days it forgets the oldest, and a stamp from before what it forgot counts as changed.
public struct StoreChangeLog: Sendable, Equatable {
    public let limit: Int
    private var byDay: [Date: Date] = [:]
    /// Every day changed at this time, or the log forgot what changed before it.
    private var everythingAt: Date = .distantPast
    private let calendar: Calendar

    public init(limit: Int = 400, calendar: Calendar = .current) {
        self.limit = max(1, limit)
        self.calendar = calendar
    }

    /// Notes that sessions in `range` changed at `time`; nil when which ones isn't known.
    public mutating func record(_ range: DateInterval?, at time: Date) {
        // A span of months is as good as everything, and walking it day by day would cost more.
        guard let range, range.duration <= 62 * 86_400 else {
            everythingAt = max(everythingAt, time)
            byDay.removeAll()
            return
        }
        var day = calendar.startOfDay(for: range.start)
        while day <= range.end {
            byDay[day] = time
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        guard byDay.count > limit else { return }
        // Forget the half changed longest ago: anything loaded before then is treated as changed.
        let cut = byDay.values.sorted()[byDay.count / 2]
        everythingAt = max(everythingAt, cut)
        byDay = byDay.filter { $0.value > cut }
    }

    /// Notes changes to the sessions of several ranges at once (one save that touched them all).
    public mutating func record(_ ranges: [DateInterval], at time: Date) {
        for range in ranges { record(range, at: time) }
    }

    /// Whether any session overlapping `interval` may have changed after `stamp`.
    public func changed(since stamp: Date, overlapping interval: DateInterval) -> Bool {
        if everythingAt > stamp { return true }
        for (day, at) in byDay where at > stamp {
            let end = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            if day < interval.end && end > interval.start { return true }
        }
        return false
    }

    /// The days in `interval` that may have changed after `stamp`, or nil when every one may have.
    public func changedDays(since stamp: Date, in interval: DateInterval) -> Set<Date>? {
        if everythingAt > stamp { return nil }
        var days: Set<Date> = []
        for (day, at) in byDay where at > stamp {
            let end = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            if day < interval.end && end > interval.start { days.insert(day) }
        }
        return days
    }
}
