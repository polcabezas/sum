import Foundation
import Testing
import SumCore

@Suite("Active and inactive days")
struct ActiveDaysTests {
    private static let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.firstWeekday = 2
        return cal
    }()
    private var calendar: Calendar { Self.calendar }
    /// Monday 14 December 2026.
    private let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14))!
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: monday)! }

    private func work(_ offset: Int, hours: Double) -> ActivityRecord {
        let start = day(offset).addingTimeInterval(9 * 3600.0)
        return ActivityRecord(deviceID: "mac", deviceName: "Mac", deviceKind: .mac, bundleID: "a", appName: "A", categoryID: DefaultCatalog.engineeringID,
                              startDate: start, endDate: start.addingTimeInterval(hours * 3600), source: .macAutomatic)
    }

    private func metrics(_ records: [ActivityRecord], goals: FocusGoals, days: Int = 7) -> DailyMetrics {
        var builder = DailyMetricsBuilder(days: DateInterval(start: monday, end: day(days)), categories: DefaultCatalog.categories, goals: goals, now: day(days + 1), calendar: calendar)
        records.forEach { builder.add($0) }
        return builder.finish()
    }

    @Test("A day switched by hand stands over its weekday, then and after the weekdays change")
    func overrides() {
        var goals = FocusGoals()
        goals.setActive(true, on: day(5), now: day(5), calendar: calendar)
        goals.setActive(false, on: monday, now: day(5), calendar: calendar)
        #expect(goals.isActive(day(5), calendar: calendar))
        #expect(!goals.isActive(monday, calendar: calendar))
        #expect(goals.isActive(day(1), calendar: calendar))
        #expect(!goals.isActive(day(6), calendar: calendar))
        goals.set(hours: 4, weekdays: [1], on: monday, calendar: calendar)
        #expect(goals.isActive(day(5), calendar: calendar))
        #expect(!goals.isActive(monday, calendar: calendar))
    }

    @Test("Each day's newest choice wins on every device, and a newer goal doesn't undo them")
    func merging() throws {
        var mac = FocusGoals(), phone = FocusGoals()
        mac.setActive(true, on: day(5), now: day(5), calendar: calendar)
        phone.setActive(true, on: day(6), now: day(6), calendar: calendar)
        phone.setActive(false, on: day(5), now: day(6), calendar: calendar)
        phone.set(hours: 6, weekdays: [2, 3], on: day(6), calendar: calendar)
        let a = mac.merged(with: phone), b = phone.merged(with: mac)
        #expect(a == b)
        #expect(!a.isActive(day(5), calendar: calendar))
        #expect(a.isActive(day(6), calendar: calendar))
        // Two clicks in the same second: the last one is later.
        var quick = mac
        quick.setActive(false, on: day(5), now: day(5), calendar: calendar)
        #expect(!mac.merged(with: quick).isActive(day(5), calendar: calendar))
        #expect(!quick.merged(with: mac).isActive(day(5), calendar: calendar))
        // Through the hub and back, and from a version without days.
        #expect(try JSONDecoder().decode(FocusGoals.self, from: JSONEncoder().encode(a)).days == a.days)
        #expect(try JSONDecoder().decode(FocusGoals.self, from: Data(#"{"history":[]}"#.utf8)).days.isEmpty)
    }

    @Test("Inactive days keep their values but stay out of averages, trends and ranges")
    func averages() throws {
        let records = [work(0, hours: 4), work(1, hours: 2), work(5, hours: 8)]
        var goals = FocusGoals()
        let plain = metrics(records, goals: goals).series(DailyMetric.named(.focusTime))
        #expect(plain.values[5] == 8 * 3600.0)
        #expect(plain.active == [true, true, true, true, true, false, false])
        #expect(plain.average(in: 0..<7) == 3 * 3600.0)
        #expect(plain.rolling[5] == 3 * 3600.0)
        // A weekend on its own still has an average.
        #expect(plain.average(in: 5..<7) == 8 * 3600.0)

        let score = metrics(records, goals: goals).series(DailyMetric.named(.focusScore))
        #expect(score.values[5] == 100)
        #expect(score.values[6] == nil)

        goals.setActive(true, on: day(5), calendar: calendar)
        goals.setActive(false, on: day(1), calendar: calendar)
        let switched = metrics(records, goals: goals).series(DailyMetric.named(.focusTime))
        #expect(switched.values[1] == 2 * 3600.0)
        #expect(switched.average(in: 0..<7) == 6 * 3600.0)
    }

    @Test("A week's point says how many of its days are active, and averages those")
    func weeks() throws {
        let series = metrics([work(0, hours: 4), work(5, hours: 8)], goals: .standard).series(DailyMetric.named(.focusTime))
        let week = try #require(series.points(in: DateInterval(start: monday, end: day(7)), unit: .week, calendar: calendar).first)
        #expect(week.value == 4 * 3600.0)
        #expect(week.activeDays == 5 && week.inactiveDays == 2)
    }

    @Test("The period's average counts its active days")
    func basis() {
        #expect(BriefKPIs.basis(for: .lastWeek, goals: .standard, now: day(8), calendar: calendar).basis == .dailyAverage(days: 5))
        #expect(BriefKPIs.basis(for: .lastWeek, now: day(8), calendar: calendar).basis == .dailyAverage(days: 7))
    }
}
