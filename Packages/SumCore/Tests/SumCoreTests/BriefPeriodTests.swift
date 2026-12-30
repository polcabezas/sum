import Foundation
import Testing
@testable import SumCore

@Suite("Brief periods")
struct BriefPeriodTests {
    /// UTC, weeks from Monday, British date order.
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.locale = Locale(identifier: "en_GB")
        cal.firstWeekday = 2
        return cal
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// Monday 14 December 2026, 14:00.
    private var now: Date { date(2026, 12, 14, 14) }

    private func interval(_ period: BriefPeriod) -> DateInterval {
        period.interval(now: now, calendar: calendar)
    }

    private func title(_ period: BriefPeriod) -> String {
        period.title(now: now, calendar: calendar)
    }

    @Test("Presets cover the expected dates")
    func presetIntervals() {
        #expect(interval(.today) == DateInterval(start: date(2026, 12, 14), end: date(2026, 12, 15)))
        #expect(interval(.yesterday) == DateInterval(start: date(2026, 12, 13), end: date(2026, 12, 14)))
        #expect(interval(.thisWeek) == DateInterval(start: date(2026, 12, 14), end: date(2026, 12, 21)))
        #expect(interval(.lastWeek) == DateInterval(start: date(2026, 12, 7), end: date(2026, 12, 14)))
        #expect(interval(.thisMonth) == DateInterval(start: date(2026, 12, 1), end: date(2027, 1, 1)))
        #expect(interval(.lastMonth) == DateInterval(start: date(2026, 11, 1), end: date(2026, 12, 1)))
        #expect(interval(.last(7)) == DateInterval(start: date(2026, 12, 8), end: date(2026, 12, 15)))
        #expect(interval(.last(30)) == DateInterval(start: date(2026, 11, 15), end: date(2026, 12, 15)))
        #expect(interval(.thisYear) == DateInterval(start: date(2026, 1, 1), end: date(2027, 1, 1)))
        #expect(interval(.lastYear) == DateInterval(start: date(2025, 1, 1), end: date(2026, 1, 1)))
    }

    @Test("Titles name recent periods and date older ones")
    func titles() {
        #expect(BriefPeriod.presets.map(title) == [
            "Today", "Yesterday", "This week", "Last week", "This month", "Last month",
            "Last 7 days", "Last 30 days", "Last 90 days", "This year", "Last year"
        ])
        #expect(title(BriefPeriod.today.stepped(-2)) == "Sat 12 Dec")
        #expect(title(BriefPeriod.thisWeek.stepped(-2)) == "30 Nov – 6 Dec")
        #expect(title(BriefPeriod.last(7).stepped(-1)) == "1–7 Dec")
        #expect(title(BriefPeriod.thisMonth.stepped(-2)) == "October")
        #expect(title(BriefPeriod.thisMonth.stepped(-12)) == "December 2025")
        #expect(title(BriefPeriod.thisYear.stepped(-1)) == "Last year")
        #expect(title(BriefPeriod.thisYear.stepped(-2)) == "2024")
    }

    @Test("Steps move by whole periods and never into the future")
    func stepping() {
        #expect(BriefPeriod.today.stepped(-1) == .yesterday)
        #expect(BriefPeriod.lastWeek.stepped(1) == .thisWeek)
        #expect(interval(BriefPeriod.thisMonth.stepped(-10)) == DateInterval(start: date(2026, 2, 1), end: date(2026, 3, 1)))
        #expect(interval(BriefPeriod.last(30).stepped(-1)) == DateInterval(start: date(2026, 10, 16), end: date(2026, 11, 15)))

        #expect(!BriefPeriod.today.canStepForward(now: now, calendar: calendar))
        #expect(!BriefPeriod.thisWeek.canStepForward(now: now, calendar: calendar))
        #expect(!BriefPeriod.last(7).canStepForward(now: now, calendar: calendar))
        #expect(BriefPeriod.yesterday.canStepForward(now: now, calendar: calendar))
        #expect(BriefPeriod.lastMonth.canStepForward(now: now, calendar: calendar))
    }

    @Test("Running periods compare up to the same point; finished ones with the whole period before")
    func comparison() {
        func compared(_ period: BriefPeriod) -> (DateInterval, String) {
            (period.comparisonInterval(now: now, calendar: calendar), period.comparisonPhrase(now: now, calendar: calendar))
        }

        #expect(compared(.today) == (DateInterval(start: date(2026, 12, 13), end: date(2026, 12, 13, 14)), "yesterday by this time"))
        #expect(compared(.yesterday) == (DateInterval(start: date(2026, 12, 12), end: date(2026, 12, 13)), "the day before"))
        #expect(compared(.thisWeek) == (DateInterval(start: date(2026, 12, 7), end: date(2026, 12, 7, 14)), "last week by this point"))
        #expect(compared(.lastWeek) == (DateInterval(start: date(2026, 11, 30), end: date(2026, 12, 7)), "the week before"))
        #expect(compared(.thisMonth) == (DateInterval(start: date(2026, 11, 1), end: date(2026, 11, 14, 14)), "last month by this point"))
        #expect(compared(.lastMonth) == (DateInterval(start: date(2026, 10, 1), end: date(2026, 11, 1)), "the month before"))
        #expect(compared(.last(30)) == (DateInterval(start: date(2026, 10, 16), end: date(2026, 11, 14, 14)), "the 30 days before"))
        #expect(compared(.thisYear).1 == "last year by this point")

        #expect(BriefPeriod.today.fetchInterval(now: now, calendar: calendar) == DateInterval(start: date(2026, 12, 13), end: date(2026, 12, 15)))
    }

    @Test("Custom ranges become days, runs ending today, or fixed ranges")
    func customRanges() {
        let single = BriefPeriod.custom(from: date(2026, 12, 12, 9), to: date(2026, 12, 12, 18), now: now, calendar: calendar)
        #expect(single == BriefPeriod.today.stepped(-2))

        let endingToday = BriefPeriod.custom(from: date(2026, 12, 8), to: date(2026, 12, 14), now: now, calendar: calendar)
        #expect(endingToday == .last(7))

        let range = BriefPeriod.custom(from: date(2026, 12, 3), to: date(2026, 12, 1), now: now, calendar: calendar)
        #expect(interval(range) == DateInterval(start: date(2026, 12, 1), end: date(2026, 12, 4)))
        #expect(title(range) == "1–3 Dec")
        #expect(title(range.stepped(-1)) == "28–30 Nov")
        #expect(range.comparisonPhrase(now: now, calendar: calendar) == "the 3 days before")
        #expect(range.comparisonInterval(now: now, calendar: calendar) == DateInterval(start: date(2026, 11, 28), end: date(2026, 12, 1)))
        #expect(range.canStepForward(now: now, calendar: calendar))
    }

    @Test("A report compares devices and apps with the period before")
    func report() {
        func record(_ kind: DeviceKind, _ app: String, _ categoryID: String, _ start: Date, minutes: Double) -> ActivityRecord {
            ActivityRecord(
                deviceID: "\(kind.rawValue)-1", deviceName: kind.displayName, deviceKind: kind,
                bundleID: "test.\(app.lowercased())", appName: app, categoryID: categoryID,
                startDate: start, endDate: start.addingTimeInterval(minutes * 60), source: .manual
            )
        }
        let records = [
            record(.mac, "Xcode", DefaultCatalog.engineeringID, date(2026, 12, 14, 9), minutes: 120),
            record(.mac, "Xcode", DefaultCatalog.engineeringID, date(2026, 12, 13, 9), minutes: 60),
            record(.iPhone, "Instagram", DefaultCatalog.distractionID, date(2026, 12, 13, 12), minutes: 30),
            // After 14:00 yesterday, so outside the comparison.
            record(.mac, "Xcode", DefaultCatalog.engineeringID, date(2026, 12, 13, 15), minutes: 60)
        ]

        let report = BriefReport(records: records, categories: DefaultCatalog.categories, period: .today, now: now, calendar: calendar)
        #expect(!report.isEmpty)
        #expect(report.title == "Today")
        #expect(report.comparison == "yesterday by this time")
        #expect(report.metrics.first { $0.title == "Focus time" }?.change == 1.0)
        #expect(report.devices.map(\.kind) == [.mac, .iPhone])
        #expect(report.devices.first?.trend.change == 1.0)
        #expect(report.devices.last?.trend.current == 0)
        #expect(report.apps.map(\.app.appName) == ["Xcode"])
        #expect(report.apps.first?.trend.previous == 3600)
        #expect(report.timeSeries.count == 24)
        #expect(report.markdown.contains("Changes compare with yesterday by this time."))

        let empty = BriefReport(records: records, categories: DefaultCatalog.categories, period: .lastMonth, now: now, calendar: calendar)
        #expect(empty.isEmpty)
    }
}
