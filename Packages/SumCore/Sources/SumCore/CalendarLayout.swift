import Foundation

/// The calendar's geometry, worked out once per change of what it shows (never per frame): the days of a week,
/// a month's grid with week numbers, and side-by-side columns for events that overlap.
public enum CalendarLayout {
    /// The seven days of the week holding `date`, from the calendar's first weekday.
    public static func week(containing date: Date, calendar: Calendar = .current) -> [Date] {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    /// The ISO 8601 week number of `date` ("Week 51"), as Notion Calendar and most of Europe count.
    public static func weekNumber(of date: Date) -> Int {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = .current
        return iso.component(.weekOfYear, from: date)
    }

    /// A month as rows of seven days (from the first weekday), padded with the neighbouring months' days: always
    /// six rows, so the mini month never changes height.
    public static func monthGrid(for month: Date, calendar: Calendar = .current) -> [[Date]] {
        guard let first = calendar.dateInterval(of: .month, for: month)?.start else { return [] }
        let weekStart = week(containing: first, calendar: calendar).first ?? first
        return (0..<6).map { row in
            (0..<7).compactMap { calendar.date(byAdding: .day, value: row * 7 + $0, to: weekStart) }
        }
    }

    /// The part of `interval` that falls on `day`, or nil.
    public static func clip(_ interval: DateInterval, to day: Date, calendar: Calendar = .current) -> DateInterval? {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        let from = max(interval.start, start)
        let to = min(interval.end, end)
        return to > from ? DateInterval(start: from, end: to) : nil
    }

    /// Minutes from `day`'s midnight to `date` (may pass 1440 for the next day's midnight).
    public static func minutes(of date: Date, from day: Date, calendar: Calendar = .current) -> Double {
        date.timeIntervalSince(calendar.startOfDay(for: day)) / 60
    }

    /// Where an event sits among those it overlaps: its column and how many columns its cluster has.
    public struct Slot: Sendable, Hashable {
        public var column: Int
        public var columns: Int

        public init(column: Int, columns: Int) {
            self.column = column
            self.columns = columns
        }
    }

    /// Side by side columns for one day's events, as Google and Notion Calendar lay them out: events that overlap
    /// (directly or through others) form a cluster, each takes the first column free at its start, and the whole
    /// cluster shares the width.
    public static func slots<ID: Hashable>(for items: [(id: ID, interval: DateInterval)]) -> [ID: Slot] {
        let sorted = items.sorted {
            $0.interval.start != $1.interval.start ? $0.interval.start < $1.interval.start : $0.interval.duration > $1.interval.duration
        }
        var result: [ID: Slot] = [:]
        var cluster: [(id: ID, column: Int)] = []
        var columnEnds: [Date] = []
        var clusterEnd = Date.distantPast

        func close() {
            for member in cluster { result[member.id] = Slot(column: member.column, columns: columnEnds.count) }
            cluster = []
            columnEnds = []
        }

        for item in sorted {
            if item.interval.start >= clusterEnd { close() }
            if let free = columnEnds.firstIndex(where: { $0 <= item.interval.start }) {
                columnEnds[free] = item.interval.end
                cluster.append((item.id, free))
            } else {
                columnEnds.append(item.interval.end)
                cluster.append((item.id, columnEnds.count - 1))
            }
            clusterEnd = max(clusterEnd, item.interval.end)
        }
        close()
        return result
    }

    /// "1h 30min", "45min", "2h", as Notion shows a span.
    public static func spanLabel(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int((seconds / 60).rounded()))
        let h = minutes / 60
        let m = minutes % 60
        if h == 0 { return "\(m)min" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)min"
    }

    /// "GMT+1", "GMT-5:30", "GMT" for the time zone's offset at `date`.
    public static func gmtLabel(_ zone: TimeZone, at date: Date) -> String {
        let seconds = zone.secondsFromGMT(for: date)
        guard seconds != 0 else { return "GMT" }
        let sign = seconds > 0 ? "+" : "-"
        let h = abs(seconds) / 3600
        let m = (abs(seconds) % 3600) / 60
        return m == 0 ? "GMT\(sign)\(h)" : String(format: "GMT%@%d:%02d", sign, h, m)
    }
}
