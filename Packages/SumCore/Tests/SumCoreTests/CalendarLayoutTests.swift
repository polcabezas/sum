import Foundation
import Testing
@testable import SumCore

struct CalendarLayoutTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Madrid")!
        c.firstWeekday = 2
        return c
    }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 14) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test func weekStartsOnTheFirstWeekday() {
        let days = CalendarLayout.week(containing: at(16, 34, day: 17), calendar: calendar)
        #expect(days.count == 7)
        #expect(days.first == at(0, day: 14))
        #expect(days.last == at(0, day: 20))
    }

    @Test func isoWeekNumber() {
        #expect(CalendarLayout.weekNumber(of: at(12, day: 14)) == 51)
        // 1 January 2027 is a Friday: still week 53 of 2026.
        #expect(CalendarLayout.weekNumber(of: calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12))!) == 53)
    }

    @Test func monthGridIsSixFullWeeks() {
        let grid = CalendarLayout.monthGrid(for: at(12, day: 14), calendar: calendar)
        #expect(grid.count == 6)
        #expect(grid.allSatisfy { $0.count == 7 })
        // December 2026 starts on a Tuesday: the grid opens on Monday 30 November.
        #expect(calendar.component(.day, from: grid[0][0]) == 30)
        #expect(calendar.component(.day, from: grid[0][1]) == 1)
    }

    @Test func overlappingEventsShareTheWidth() {
        let slots = CalendarLayout.slots(for: [
            (id: "a", interval: DateInterval(start: at(9), end: at(11))),
            (id: "b", interval: DateInterval(start: at(10), end: at(12))),
            (id: "c", interval: DateInterval(start: at(11), end: at(13))),
            (id: "d", interval: DateInterval(start: at(14), end: at(15))),
        ])
        #expect(slots["a"] == .init(column: 0, columns: 2))
        #expect(slots["b"] == .init(column: 1, columns: 2))
        // c starts as a ends: it reuses a's column, in the same cluster as b.
        #expect(slots["c"] == .init(column: 0, columns: 2))
        #expect(slots["d"] == .init(column: 0, columns: 1))
    }

    @Test func clipsToADay() {
        let overnight = DateInterval(start: at(22), end: at(2, day: 15))
        #expect(CalendarLayout.clip(overnight, to: at(0), calendar: calendar) == DateInterval(start: at(22), end: at(0, day: 15)))
        #expect(CalendarLayout.clip(overnight, to: at(0, day: 15), calendar: calendar) == DateInterval(start: at(0, day: 15), end: at(2, day: 15)))
        #expect(CalendarLayout.clip(overnight, to: at(0, day: 16), calendar: calendar) == nil)
    }

    @Test func labels() {
        #expect(CalendarLayout.spanLabel(90 * 60) == "1h 30min")
        #expect(CalendarLayout.spanLabel(45 * 60) == "45min")
        #expect(CalendarLayout.spanLabel(2 * 3600) == "2h")
        let madrid = TimeZone(identifier: "Europe/Madrid")!
        #expect(CalendarLayout.gmtLabel(madrid, at: at(12)) == "GMT+1")
        #expect(CalendarLayout.gmtLabel(TimeZone(identifier: "Asia/Kolkata")!, at: at(12)) == "GMT+5:30")
        #expect(CalendarLayout.gmtLabel(TimeZone(identifier: "UTC")!, at: at(12)) == "GMT")
    }
}
