import Foundation
import Testing
@testable import SumCore

@Suite("Chart series")
struct ChartSeriesTests {
    /// UTC, weeks from Monday, British date order.
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.locale = Locale(identifier: "en_GB")
        cal.firstWeekday = 2
        return cal
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func record(
        _ app: String,
        _ categoryID: String,
        _ start: Date,
        minutes: Double,
        device: DeviceKind = .mac,
        domain: String? = nil,
        bundleID: String? = nil
    ) -> ActivityRecord {
        ActivityRecord(
            deviceID: "\(device.rawValue)-1", deviceName: device.displayName, deviceKind: device,
            bundleID: bundleID ?? "test.\(app.lowercased())", appName: app, domain: domain, categoryID: categoryID,
            startDate: start, endDate: start.addingTimeInterval(minutes * 60), source: .manual
        )
    }

    private func table(_ records: [ActivityRecord], _ interval: DateInterval) -> TimeTable {
        let snapshot = AnalyticsEngine.compute(records: records, categories: DefaultCatalog.categories, filter: AnalyticsFilter(dateInterval: interval), calendar: calendar)
        return TimeTable(records: snapshot.filteredRecords, interval: interval, categories: DefaultCatalog.categories, calendar: calendar)
    }

    // MARK: - Buckets

    @Test("Month and year buckets follow the calendar and split time at their edges")
    func monthAndYearBuckets() {
        let year = DateInterval(start: date(2025, 1, 1), end: date(2026, 1, 1))
        let months = TimeGranularity.monthly.boundaries(covering: year, calendar: calendar)
        #expect(months.count == 13)
        #expect(months[1] == date(2025, 2, 1) && months[2] == date(2025, 3, 1) && months[12] == date(2026, 1, 1))
        #expect(TimeGranularity.yearly.boundaries(covering: year, calendar: calendar) == [date(2025, 1, 1), date(2026, 1, 1)])

        // 22:00 on 31 January to 02:00 on 1 February: two hours in each month.
        let crossing = record("Xcode", DefaultCatalog.engineeringID, date(2025, 1, 31, 22), minutes: 240)
        let late = record("Xcode", DefaultCatalog.engineeringID, date(2025, 12, 31, 23), minutes: 30)
        let series = table([crossing, late], year).series(.monthly, groupedBy: .kind, calendar: calendar)
        #expect(series.granularity == .monthly)
        #expect(series.buckets.count == 12)
        #expect(series.buckets[0].values == [7200])
        #expect(series.buckets[1].values == [7200])
        #expect(series.buckets[11].values == [1800])
        #expect(series.buckets[11].end == date(2026, 1, 1))

        let yearly = table([crossing, late], year).series(.yearly, groupedBy: .kind, calendar: calendar)
        #expect(yearly.buckets.count == 1 && yearly.buckets[0].values == [16_200])
    }

    @Test("Buckets start on the calendar even when the period starts inside one")
    func alignedBuckets() {
        // Wednesday 12 March to Monday 14 April.
        let range = DateInterval(start: date(2025, 3, 12), end: date(2025, 4, 15))
        #expect(TimeGranularity.weekly.boundaries(covering: range, calendar: calendar).first == date(2025, 3, 10))
        #expect(TimeGranularity.monthly.boundaries(covering: range, calendar: calendar) == [date(2025, 3, 1), date(2025, 4, 1), date(2025, 5, 1)])
        #expect(TimeGranularity.monthly.bucketCount(in: range, calendar: calendar) == 2)
        #expect(TimeGranularity.weekly.bucketCount(in: range, calendar: calendar) == TimeGranularity.weekly.boundaries(covering: range, calendar: calendar).count - 1)
        #expect(TimeGranularity.daily.bucketCount(in: range, calendar: calendar) == 34)
        #expect(TimeGranularity.hourly.bucketCount(in: range, calendar: calendar) == 34 * 24)
    }

    @Test("Bar sizes that would draw too many bars give way to the next larger one")
    func barSizes() {
        let fortnight = DateInterval(start: date(2026, 12, 1), end: date(2026, 12, 15))
        let threeWeeks = DateInterval(start: date(2026, 11, 24), end: date(2026, 12, 15))
        let year = DateInterval(start: date(2025, 12, 15), end: date(2026, 12, 15))
        let threeYears = DateInterval(start: date(2023, 12, 15), end: date(2026, 12, 15))

        #expect(ChartBarSize.hour.fits(fortnight, calendar: calendar))
        #expect(!ChartBarSize.hour.fits(threeWeeks, calendar: calendar))
        #expect(ChartBarSize.day.fits(year, calendar: calendar))
        #expect(!ChartBarSize.day.fits(threeYears, calendar: calendar))
        #expect(ChartBarSize.week.fits(threeYears, calendar: calendar))
        #expect(ChartBarSize.year.fits(fortnight, calendar: calendar))
        #expect(ChartBarSize.auto.fits(threeYears, calendar: calendar))

        #expect(ChartBarSize.day.resolved(automatic: .weekly, interval: threeYears, calendar: calendar) == .weekly)
        #expect(ChartBarSize.hour.resolved(automatic: .daily, interval: threeWeeks, calendar: calendar) == .daily)
        #expect(ChartBarSize.month.resolved(automatic: .daily, interval: fortnight, calendar: calendar) == .monthly)
        #expect(ChartBarSize.auto.resolved(automatic: .weekly, interval: threeYears, calendar: calendar) == .weekly)
    }

    @Test("Tooltips name each size of bucket")
    func titles() {
        let now = date(2026, 12, 14, 14)
        func title(_ g: TimeGranularity, _ start: Date, withDay: Bool = false) -> String {
            let end = calendar.date(byAdding: g.calendarUnit, value: 1, to: start)!
            return g.title(start: start, end: end, withDay: withDay, now: now, calendar: calendar)
        }
        #expect(title(.hourly, date(2026, 12, 14, 9)) == "09:00 – 10:00")
        #expect(title(.hourly, date(2026, 12, 14, 9), withDay: true) == "Mon 14 Dec, 09:00 – 10:00")
        #expect(title(.daily, date(2026, 3, 2)) == "Monday 2 Mar")
        #expect(title(.daily, date(2025, 3, 3)) == "Monday, 3 Mar 2025")
        #expect(title(.weekly, date(2026, 3, 2)) == "Week of 2 Mar")
        #expect(title(.weekly, date(2025, 3, 3)) == "Week of 3 Mar 2025")
        #expect(title(.monthly, date(2025, 3, 1)) == "March 2025")
        #expect(title(.yearly, date(2025, 1, 1)) == "2025")
    }

    // MARK: - Grouping

    private var mixedDay: [ActivityRecord] {
        let day = date(2026, 12, 14)
        func at(_ hour: Int) -> Date { day.addingTimeInterval(Double(hour) * 3600) }
        return [
            record("Xcode", DefaultCatalog.engineeringID, at(9), minutes: 120),
            record("Figma", DefaultCatalog.designID, at(11), minutes: 60),
            record("Books", DefaultCatalog.researchID, at(12), minutes: 30),
            record("Finder", DefaultCatalog.utilitiesID, at(13), minutes: 10),
            record("Instagram", DefaultCatalog.distractionID, at(14), minutes: 20, device: .iPhone),
            record("YouTube", DefaultCatalog.entertainmentID, at(20), minutes: 45, device: .iPad),
            record("Safari", DefaultCatalog.engineeringID, at(15), minutes: 15, domain: "github.com", bundleID: "com.apple.safari"),
            record("Notes", DefaultCatalog.writingID, at(16), minutes: 5),
            record("Mail", DefaultCatalog.communicationID, at(17), minutes: 8),
            record("Terminal", DefaultCatalog.engineeringID, at(18), minutes: 12),
        ]
    }

    private var mixedInterval: DateInterval { DateInterval(start: date(2026, 12, 14), end: date(2026, 12, 15)) }

    @Test("Stacking by kind, category, device or app keeps every second")
    func groupings() {
        let table = table(mixedDay, mixedInterval)
        #expect(table.resolution == .hourly)
        let total = mixedDay.reduce(0) { $0 + $1.duration }
        for grouping in ChartGrouping.allCases {
            let series = table.series(.daily, groupedBy: grouping, calendar: calendar)
            #expect(series.buckets.count == 1)
            #expect(abs(series.series.reduce(0) { $0 + $1.total } - total) < 0.001, "\(grouping)")
            #expect(abs((series.buckets.first?.values.reduce(0, +) ?? 0) - total) < 0.001, "\(grouping)")
        }

        let kinds = table.series(.hourly, groupedBy: .kind, calendar: calendar)
        #expect(kinds.series.map(\.label) == ["Work", "Learning", "Leisure", "Distraction", "Neutral"])
        #expect(kinds.buckets.count == 24)

        let devices = table.series(.daily, groupedBy: .device, calendar: calendar)
        #expect(devices.series.map(\.style) == [.device(.mac), .device(.iPhone), .device(.iPad)])

        // Categories stack by kind, and ones sharing a colour get successive shades.
        let categories = table.series(.daily, groupedBy: .category, calendar: calendar)
        #expect(categories.series.first?.id == "category:\(DefaultCatalog.engineeringID)")
        let blues = categories.series.compactMap { s -> Int? in
            if case .category(let hex, let shade) = s.style, hex == "#2E80E0" { return shade }
            return nil
        }
        #expect(blues == [0, 1, 2])

        // Sites stand apart from their browser; past the top apps everything is Other.
        let apps = table.series(.daily, groupedBy: .app, topApps: 3, calendar: calendar)
        #expect(apps.series.map(\.label) == ["Xcode", "Figma", "YouTube", "Other"])
        #expect(apps.series.last?.style == .other)
        let all = table.series(.daily, groupedBy: .app, topApps: 20, calendar: calendar)
        #expect(all.series.contains { $0.id == "app:web:github.com" && $0.label == "github.com" && $0.app?.isWebsite == true })
        #expect(!all.series.contains { $0.style == .other })
    }

    @Test("Kind filters keep only their kinds, and top apps follow the filter")
    func kindFilters() {
        let table = table(mixedDay, mixedInterval)
        let focus = table.series(.daily, groupedBy: .kind, showing: .focus, calendar: calendar)
        #expect(focus.series.map(\.label) == ["Work", "Learning"])
        let focusMinutes: Double = 120 + 60 + 30 + 15 + 5 + 12
        let focusTotal = focus.series.reduce(0) { $0 + $1.total }
        #expect(focusTotal == focusMinutes * 60)
        // The bucket still knows all of its time, for the focus share.
        let everything = mixedDay.reduce(0) { $0 + $1.duration }
        #expect(focus.buckets.first?.total == everything)

        let distractions = table.series(.daily, groupedBy: .app, showing: .distractions, calendar: calendar)
        #expect(distractions.series.map(\.label) == ["YouTube", "Instagram"])

        let calm = table.series(.daily, groupedBy: .category, showing: .withoutNeutral, calendar: calendar)
        #expect(!calm.series.contains { $0.label == "System & Utilities" || $0.label == "Communication" })

        #expect(KindFilter.all.includes(.neutral))
        #expect(KindFilter.focus.kinds == [.work, .learning])
        #expect(KindFilter.distractions.kinds == [.leisure, .distraction])
        #expect(!KindFilter.withoutNeutral.includes(.neutral) && KindFilter.withoutNeutral.includes(.leisure))
    }

    @Test("Hour bars need an hourly table; longer periods fall back to days")
    func resolution() {
        let day = table(mixedDay, mixedInterval)
        let hours = day.series(.hourly, groupedBy: .kind, calendar: calendar)
        #expect(hours.granularity == .hourly)
        #expect(hours.buckets[9].values.first == 3600)

        let long = DateInterval(start: date(2026, 1, 1), end: date(2026, 12, 15))
        let year = table(mixedDay, long)
        #expect(year.resolution == .daily)
        #expect(year.series(.hourly, groupedBy: .kind, calendar: calendar).granularity == .daily)
    }

    @Test("Kind bars match the engine's own time series over three years")
    func matchesEngine() {
        let now = date(2026, 12, 14, 15, 30)
        let records = CategorizationEngine().contextualized(SampleDataGenerator.generate(referenceDate: now, calendar: calendar))
        let range = DateInterval(start: date(2023, 12, 14), end: now)
        let report = BriefReport(records: records, categories: DefaultCatalog.categories, period: .custom(from: range.start, to: now, now: now, calendar: calendar), now: now, calendar: calendar)
        #expect(report.granularity == .weekly)
        let chart = report.chart(bars: .auto, groupedBy: .kind, showing: .all, calendar: calendar)
        #expect(chart.buckets.count == report.timeSeries.count)
        for (bar, bucket) in zip(chart.buckets, report.timeSeries) {
            #expect(bar.start == bucket.startDate)
            for (series, value) in zip(chart.series, bar.values) {
                guard case .kind(let kind) = series.style else { continue }
                #expect(abs(value - (bucket.byCategoryKind[kind] ?? 0)) < 0.01)
            }
        }

        let months = report.chart(bars: .month, groupedBy: .device, showing: .all, calendar: calendar)
        #expect(months.granularity == .monthly)
        #expect(months.buckets.count == 37)
        let charted = months.buckets.reduce(0) { $0 + $1.values.reduce(0, +) }
        #expect(abs(charted - report.chart(bars: .year, groupedBy: .app, showing: .all, calendar: calendar).series.reduce(0) { $0 + $1.total }) < 1)

        // Day bars over three years are too many: they give way to weeks.
        #expect(report.chart(bars: .day, groupedBy: .kind, showing: .all, calendar: calendar).granularity == .weekly)
    }

    @Test("Three years of samples build and regroup quickly")
    func timing() {
        let now = date(2026, 12, 14, 15, 30)
        let records = CategorizationEngine().contextualized(SampleDataGenerator.generate(referenceDate: now, calendar: calendar))
        let range = DateInterval(start: date(2023, 12, 14), end: now)
        let clock = ContinuousClock()

        var table: TimeTable?
        let build = clock.measure {
            let snapshot = AnalyticsEngine.compute(records: records, categories: DefaultCatalog.categories, filter: AnalyticsFilter(dateInterval: range), calendar: calendar)
            table = TimeTable(records: snapshot.filteredRecords, interval: range, categories: DefaultCatalog.categories, calendar: calendar)
        }
        let tableOnly = clock.measure {
            _ = TimeTable(records: records, interval: range, categories: DefaultCatalog.categories, calendar: calendar)
        }
        guard let table else { return }
        var lines = ["\(records.count) records, \(table.cells.count) cells"]
        lines.append("engine + table: \(build)")
        lines.append("table alone: \(tableOnly)")
        for (g, grouping) in [(TimeGranularity.daily, ChartGrouping.kind), (.daily, .app), (.weekly, .app), (.monthly, .category), (.yearly, .device)] {
            let elapsed = clock.measure { _ = table.series(g, groupedBy: grouping, showing: .focus, calendar: calendar) }
            lines.append("\(g) by \(grouping): \(elapsed)")
        }
        print("[timing] " + lines.joined(separator: " · "))
        #expect(table.cells.count < records.count * 2)
    }
}
