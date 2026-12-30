import Foundation
import Testing
@testable import SumCore

struct FocusScheduleTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return c
    }

    /// Monday 14 December 2026 at the given time.
    private func monday(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: hour, minute: minute))!
    }

    @Test func runsOnlyInsideItsHoursAndWeekdays() {
        let weekdays = FocusSchedule(weekdays: [2, 3, 4, 5, 6], startMinute: 9 * 60, endMinute: 17 * 60)
        #expect(FocusScheduling.activeBlock([weekdays], at: monday(8, 59), calendar: calendar) == nil)
        #expect(FocusScheduling.activeBlock([weekdays], at: monday(9), calendar: calendar)?.end == monday(17))
        #expect(FocusScheduling.activeBlock([weekdays], at: monday(17), calendar: calendar) == nil)
        let sunday = calendar.date(byAdding: .day, value: -1, to: monday(10))!
        #expect(FocusScheduling.activeBlock([weekdays], at: sunday, calendar: calendar) == nil)
        var off = weekdays
        off.enabled = false
        #expect(FocusScheduling.activeBlock([off], at: monday(10), calendar: calendar) == nil)
    }

    @Test func overnightBlockStartsTheDayBefore() {
        // Sunday 22:00 to Monday 02:00.
        let night = FocusSchedule(weekdays: [1], startMinute: 22 * 60, endMinute: 2 * 60)
        let block = FocusScheduling.activeBlock([night], at: monday(1), calendar: calendar)
        #expect(block?.end == monday(2))
        #expect(block?.duration == TimeInterval(4 * 3600))
    }

    @Test func touchingBlocksJoin() {
        let morning = FocusSchedule(weekdays: [2], startMinute: 9 * 60, endMinute: 12 * 60)
        let afternoon = FocusSchedule(weekdays: [2], startMinute: 12 * 60, endMinute: 17 * 60)
        #expect(FocusScheduling.activeBlock([morning, afternoon], at: monday(10), calendar: calendar)?.end == monday(17))
    }

    @Test func nextStartLooksAhead() {
        let schedule = FocusSchedule(weekdays: [2, 3], startMinute: 9 * 60, endMinute: 17 * 60)
        #expect(FocusScheduling.nextStart([schedule], after: monday(8), calendar: calendar) == monday(9))
        let tuesday = calendar.date(byAdding: .day, value: 1, to: monday(9))!
        #expect(FocusScheduling.nextStart([schedule], after: monday(10), calendar: calendar) == tuesday)
        #expect(FocusScheduling.nextStart([], after: monday(10), calendar: calendar) == nil)
    }
}
