import Foundation

/// A repeating focus block, as in the Focus app: on the chosen weekdays from `startMinute` to `endMinute`
/// (minutes after midnight; an end at or before the start runs past midnight). While one runs, sum. blocks
/// exactly as in a session you start yourself, and it can only end early through Emergency Exit.
public struct FocusSchedule: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Calendar weekdays: 1 is Sunday, 7 is Saturday.
    public var weekdays: Set<Int>
    public var startMinute: Int
    public var endMinute: Int
    public var enabled: Bool

    /// Weekdays 09:00–17:00 unless told otherwise.
    public init(id: UUID = UUID(), weekdays: Set<Int> = [2, 3, 4, 5, 6], startMinute: Int = 540, endMinute: Int = 1020, enabled: Bool = true) {
        self.id = id
        self.weekdays = weekdays
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.enabled = enabled
    }

    /// Minutes from start to end, past midnight if need be.
    public var lengthMinutes: Int {
        endMinute > startMinute ? endMinute - startMinute : 1440 - startMinute + endMinute
    }

    /// The block that starts on `day`'s date, if the schedule is on and runs that weekday.
    public func occurrence(startingOn day: Date, calendar: Calendar = .current) -> DateInterval? {
        let midnight = calendar.startOfDay(for: day)
        guard enabled, !weekdays.isEmpty,
              weekdays.contains(calendar.component(.weekday, from: midnight)),
              let start = calendar.date(byAdding: .minute, value: startMinute, to: midnight),
              let end = calendar.date(byAdding: .minute, value: lengthMinutes, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }
}

public enum FocusScheduling {
    /// The scheduled block running at `now`, or nil. Blocks that overlap or touch join into one,
    /// so 09:00–12:00 and 12:00–17:00 read as one block until 17:00.
    public static func activeBlock(_ schedules: [FocusSchedule], at now: Date, calendar: Calendar = .current) -> DateInterval? {
        let blocks = occurrences(schedules, around: now, days: -1...2, calendar: calendar)
        guard var block = blocks.filter({ $0.start <= now && now < $0.end }).min(by: { $0.start < $1.start }) else { return nil }
        // Join everything that starts before the joined block ends.
        var grew = true
        while grew {
            grew = false
            for next in blocks where next.start <= block.end && next.end > block.end {
                block = DateInterval(start: block.start, end: next.end)
                grew = true
            }
        }
        return block
    }

    /// When the next scheduled block starts after `now`, looking a week ahead.
    public static func nextStart(_ schedules: [FocusSchedule], after now: Date, calendar: Calendar = .current) -> Date? {
        occurrences(schedules, around: now, days: 0...8, calendar: calendar)
            .map(\.start)
            .filter { $0 > now }
            .min()
    }

    private static func occurrences(_ schedules: [FocusSchedule], around now: Date, days: ClosedRange<Int>, calendar: Calendar) -> [DateInterval] {
        let today = calendar.startOfDay(for: now)
        return days.flatMap { offset -> [DateInterval] in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return [] }
            return schedules.compactMap { $0.occurrence(startingOn: day, calendar: calendar) }
        }
    }
}
