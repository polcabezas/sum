import Foundation
import Testing
@testable import SumCore

@Suite struct StoreChangeLogTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }

    private func day(_ d: Int, _ h: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))!
    }

    private func dayInterval(_ d: Int) -> DateInterval { DateInterval(start: day(d), end: day(d + 1)) }

    @Test func todaysWritesLeaveYesterdayAlone() {
        var log = StoreChangeLog(calendar: calendar)
        let loaded = day(14, 9)
        log.record(DateInterval(start: day(14, 10), end: day(14, 11)), at: day(14, 11))
        #expect(log.changed(since: loaded, overlapping: dayInterval(14)))
        #expect(!log.changed(since: loaded, overlapping: dayInterval(13)))
        #expect(log.changedDays(since: loaded, in: DateInterval(start: day(8), end: day(15))) == [day(14)])
    }

    @Test func onlyChangesAfterTheStampCount() {
        var log = StoreChangeLog(calendar: calendar)
        log.record(dayInterval(10), at: day(14, 8))
        #expect(!log.changed(since: day(14, 9), overlapping: dayInterval(10)))
        #expect(log.changed(since: day(14, 7), overlapping: dayInterval(10)))
    }

    @Test func aSessionAcrossMidnightTouchesBothDays() {
        var log = StoreChangeLog(calendar: calendar)
        log.record(DateInterval(start: day(12, 23), end: day(13, 1)), at: day(14, 12))
        #expect(log.changed(since: day(14, 11), overlapping: dayInterval(12)))
        #expect(log.changed(since: day(14, 11), overlapping: dayInterval(13)))
        #expect(!log.changed(since: day(14, 11), overlapping: dayInterval(11)))
    }

    @Test func anUnknownChangeTouchesEveryDay() {
        var log = StoreChangeLog(calendar: calendar)
        log.record(nil, at: day(14, 12))
        #expect(log.changed(since: day(14, 11), overlapping: dayInterval(1)))
        #expect(log.changedDays(since: day(14, 11), in: dayInterval(1)) == nil)
        #expect(!log.changed(since: day(14, 13), overlapping: dayInterval(1)))
    }

    @Test func forgettingIsConservative() {
        var log = StoreChangeLog(limit: 4, calendar: calendar)
        for d in 1...6 { log.record(dayInterval(d), at: day(14, d)) }
        // Days changed early were forgotten: a stamp from before then can't be trusted.
        #expect(log.changed(since: day(14, 0), overlapping: dayInterval(1)))
        // A recent stamp still tells days apart.
        #expect(!log.changed(since: day(14, 7), overlapping: dayInterval(6)))
    }
}
