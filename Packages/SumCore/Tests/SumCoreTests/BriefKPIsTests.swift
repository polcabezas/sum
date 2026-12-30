import Foundation
import Testing
import SumCore

@Suite("Overview KPIs against the normal range")
struct BriefKPIsTests {
    /// UTC, weeks from Monday.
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

    private func day(_ offset: Int, from base: Date, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base)!)!
    }

    private func record(_ start: Date, minutes: Double, category: String = DefaultCatalog.engineeringID, device: DeviceKind = .mac) -> ActivityRecord {
        ActivityRecord(
            deviceID: "device-\(device.rawValue)",
            deviceName: device.displayName,
            deviceKind: device,
            bundleID: "com.example.app",
            appName: "App",
            categoryID: category,
            startDate: start,
            endDate: start.addingTimeInterval(minutes * 60),
            source: .manual
        )
    }

    /// Every day active, so each one counts.
    private let everyDay: FocusGoals = {
        var goals = FocusGoals()
        goals.set(hours: 4, weekdays: Set(1...7), on: .distantPast)
        return goals
    }()

    private func kpis(_ records: [ActivityRecord], period: BriefPeriod, now: Date, devices: Set<DeviceKind> = [], metrics: [DailyMetric.ID] = BriefKPIs.overview) -> BriefKPIs {
        var builder = BriefKPIs.Builder(period: period, metrics: metrics, deviceKinds: devices, categories: DefaultCatalog.categories, goals: everyDay, now: now, calendar: calendar)
        for record in records.sorted(by: { $0.startDate < $1.startDate }) where record.endDate > builder.readInterval.start && record.startDate < builder.readInterval.end {
            builder.add(record)
        }
        return builder.finish()
    }

    /// 20 weekdays-and-all days before `now`, each with 2h of work in the morning and 4h in the afternoon.
    private func usualDays(before now: Date, count: Int = 20) -> [ActivityRecord] {
        (1...count).flatMap { offset in
            [record(day(-offset, from: now, 9), minutes: 120), record(day(-offset, from: now, 14), minutes: 240)]
        }
    }

    @Test("Today so far is compared with earlier days by the same time of day, not with whole days")
    func todayComparesByTimeOfDay() throws {
        let now = date(2026, 12, 14, 12)
        let records = usualDays(before: now) + [record(day(0, from: now, 9), minutes: 120)]
        let result = kpis(records, period: .today, now: now)
        #expect(result.basis == .todaySoFar(asOf: now))
        let focus = try #require(result[.focusTime])
        #expect(focus.value == 7200)
        // By noon the usual day has its 2h of morning work: today is normal, though a whole day holds 6h.
        #expect(focus.range == 7200...7200)
        #expect(focus.status == .normal)
        #expect(focus.history == 20)

        // The same morning at 18:00 is behind: by then the usual day has 6h.
        let evening = date(2026, 12, 14, 18)
        let late = try #require(kpis(records, period: .today, now: evening)[.focusTime])
        #expect(late.range == 21_600...21_600)
        #expect(late.status == .below)
        #expect(late.tone == .bad)
    }

    @Test("Before the usual start, earlier days count as nothing so far for amounts, and are left out for rates")
    func todayEarlyMorning() throws {
        let now = date(2026, 12, 14, 8)
        let records = usualDays(before: now) + [record(day(0, from: now, 7), minutes: 45)]
        let result = kpis(records, period: .today, now: now, metrics: [.focusTime, .focusShare])
        let focus = try #require(result[.focusTime])
        #expect(focus.range == 0...0)
        #expect(focus.status == .above)
        #expect(focus.tone == .good)
        // A share needs time to be a share of: no earlier day has any by 08:00, so there is no range yet.
        let share = try #require(result[.focusShare])
        #expect(share.value == 1)
        #expect(share.status == .building(daysLeft: 14))
    }

    @Test("Under 14 days of history builds the range; nothing today is no data")
    func buildingAndNoData() throws {
        let now = date(2026, 12, 14, 12)
        let building = try #require(kpis(usualDays(before: now, count: 5) + [record(day(0, from: now, 9), minutes: 60)], period: .today, now: now)[.focusTime])
        #expect(building.status == .building(daysLeft: 9))
        #expect(building.status.title == "Building your range · 9 more days")
        #expect(building.range == nil)

        let quiet = try #require(kpis(usualDays(before: now), period: .today, now: now)[.focusTime])
        #expect(quiet.value == nil)
        #expect(quiet.status == .noData)
    }

    @Test("A past day is the whole day against the 30 days before it")
    func pastDay() throws {
        let now = date(2026, 12, 14, 12)
        // Yesterday had a short morning only.
        let records = usualDays(before: now).filter { !calendar.isDate($0.startDate, inSameDayAs: day(-1, from: now, 0)) }
            + [record(day(-1, from: now, 9), minutes: 120)]
        let result = kpis(records, period: .yesterday, now: now)
        #expect(result.basis == .day(day(-1, from: now, 0)))
        let focus = try #require(result[.focusTime])
        #expect(focus.value == 7200)
        #expect(focus.range == 21_600...21_600)
        #expect(focus.status == .below)
        let offTask = try #require(result[.offTask])
        #expect(offTask.value == 0)
        #expect(offTask.status == .normal)
    }

    @Test("Longer periods average their whole days, leave today out, and use the average of the days' ranges")
    func dailyAverage() throws {
        let now = date(2026, 12, 14, 12)
        var records = (1...40).flatMap { offset in [record(day(-offset, from: now, 9), minutes: 120), record(day(-offset, from: now, 14), minutes: 240)] }
        // The last 6 whole days also had an hour of leisure each; today has lots, which must not count.
        records += (1...6).map { record(day(-$0, from: now, 20), minutes: 60, category: DefaultCatalog.entertainmentID) }
        records.append(record(day(0, from: now, 8), minutes: 200, category: DefaultCatalog.entertainmentID))
        let result = kpis(records, period: .last(7), now: now)
        #expect(result.basis == .dailyAverage(days: 6))
        let focus = try #require(result[.focusTime])
        #expect(focus.value == 21_600)
        #expect(focus.status == .normal)
        let offTask = try #require(result[.offTask])
        #expect(offTask.value == 3600)
        #expect(offTask.status == .above)
        #expect(offTask.tone == .bad)
        // The days' ranges move as the leisure enters their 30-day windows: the range is their average.
        let range = try #require(offTask.range)
        #expect(range.lowerBound == 0 && range.upperBound >= 0 && range.upperBound < 3600)
    }

    @Test("A metric's whole series read over a period gives the Overview's numbers (Analytics' cards)")
    func seriesOverPeriod() throws {
        let now = date(2026, 12, 14, 12)
        var records = (1...60).flatMap { offset in [record(day(-offset, from: now, 9), minutes: 120), record(day(-offset, from: now, 14), minutes: Double(180 + offset))] }
        records += (1...6).map { record(day(-$0, from: now, 20), minutes: 60, category: DefaultCatalog.entertainmentID) }
        records.sort { $0.startDate < $1.startDate }
        let first = calendar.startOfDay(for: records[0].startDate)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        var builder = DailyMetricsBuilder(days: DateInterval(start: first, end: end), categories: DefaultCatalog.categories, goals: everyDay, now: now, calendar: calendar)
        records.forEach { builder.add($0) }
        let metrics = builder.finish()

        for period in [BriefPeriod.last(7), .yesterday, .lastMonth] {
            let expected = kpis(records, period: period, now: now, metrics: [.focusTime, .offTask])
            let (basis, measured) = BriefKPIs.basis(for: period, now: now, calendar: calendar)
            #expect(basis == expected.basis)
            for id in [DailyMetric.ID.focusTime, .offTask] {
                let series = metrics.series(DailyMetric.named(id))
                let average: Bool = if case .dailyAverage = basis { true } else { false }
                let item = series.item(over: series.indices(in: measured), average: average)
                let want = try #require(expected[id])
                #expect(item.value == want.value)
                #expect(item.status == want.status)
                #expect(item.range == want.range)
            }
        }
    }

    @Test("A running period on its first day reads as today; finished periods average every day")
    func periodBases() {
        let firstOfMonth = date(2026, 12, 1, 10)
        #expect(kpis([], period: .thisMonth, now: firstOfMonth).basis == .todaySoFar(asOf: firstOfMonth))
        #expect(kpis([], period: .lastMonth, now: firstOfMonth).basis == .dailyAverage(days: 30))
        let monday = date(2026, 12, 14, 12)
        #expect(kpis([], period: .thisWeek, now: monday).basis == .todaySoFar(asOf: monday))
        #expect(kpis([], period: .lastWeek, now: monday).basis == .dailyAverage(days: 7))
        #expect(kpis([], period: BriefPeriod(span: .day, offset: -3), now: monday).basis == .day(date(2026, 12, 11)))

        // It reads the 30 days before the first day measured, through the end of the last.
        let builder = BriefKPIs.Builder(period: .lastWeek, categories: DefaultCatalog.categories, now: monday, calendar: calendar)
        #expect(builder.readInterval == DateInterval(start: date(2026, 11, 7), end: date(2026, 12, 14)))
        let today = BriefKPIs.Builder(period: .today, categories: DefaultCatalog.categories, now: monday, calendar: calendar)
        #expect(today.readInterval == DateInterval(start: date(2026, 11, 14), end: date(2026, 12, 15)))
    }

    @Test("Only the devices picked count; Mac metrics have no value without the Mac")
    func deviceFilter() throws {
        let now = date(2026, 12, 14, 12)
        let phone = (0...20).map { record(day(-$0, from: now, 8), minutes: 30, category: DefaultCatalog.entertainmentID, device: .iPhone) }
        let records = usualDays(before: now) + [record(day(0, from: now, 9), minutes: 120)] + phone
        let mac = kpis(records, period: .today, now: now, devices: [.mac])
        #expect(mac[.offTask]?.value == 0)
        #expect(mac[.deepWork]?.value == 7200)
        let both = kpis(records, period: .today, now: now)
        #expect(both[.offTask]?.value == 1800)
        #expect(both[.offTask]?.status == .normal)
        let phoneOnly = kpis(records, period: .today, now: now, devices: [.iPhone])
        #expect(phoneOnly[.deepWork]?.value == 0)
        #expect(phoneOnly[.contextSwitches]?.value == nil)
        #expect(phoneOnly[.focusTime]?.value == 0)
    }

    @Test("Statuses are coloured by the metric's good direction")
    func tones() {
        let fewer = DailyMetric.named(.offTask)
        #expect(BriefKPIs.Item(metric: fewer, value: 1, range: 2...3, status: .below, history: 30).tone == .good)
        #expect(BriefKPIs.Item(metric: fewer, value: 4, range: 2...3, status: .above, history: 30).tone == .bad)
        let more = DailyMetric.named(.focusTime)
        #expect(BriefKPIs.Item(metric: more, value: 4, range: 2...3, status: .above, history: 30).tone == .good)
        #expect(BriefKPIs.Item(metric: more, value: 2.5, range: 2...3, status: .normal, history: 30).tone == .neutral)
        #expect(BriefKPIs.Item(metric: more, value: 2.5, range: nil, status: .building(daysLeft: 3), history: 11).tone == .neutral)
    }

    @Test("Three years of samples: the Overview's numbers for today build quickly")
    func samplesAreQuick() throws {
        let now = date(2026, 12, 14, 15, 30)
        let samples = CategorizationEngine().contextualized(SampleDataGenerator.generate(referenceDate: now, calendar: calendar))
        let clock = ContinuousClock()
        var result: BriefKPIs?
        let elapsed = clock.measure {
            result = kpis(samples, period: .today, now: now)
        }
        let today = try #require(result)
        #expect(today.items.count == BriefKPIs.overview.count)
        // The samples have no blocked attempts: nothing was ever counted.
        let measured = today.items.filter { $0.id != .blockedAttempts }
        #expect(measured.allSatisfy { $0.value != nil && $0.range != nil })
        #expect(today[.blockedAttempts]?.status == .noData)
        let year = kpis(samples, period: .thisYear, now: now)
        #expect(year.items.filter { $0.id != .blockedAttempts }.allSatisfy { $0.value != nil && $0.range != nil })
        print("Overview KPIs for today: \(elapsed.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1))))")
        #expect(elapsed < .seconds(1))
    }
}
