import Foundation
import Testing
import SumCore

@Suite("Daily metrics and normal ranges")
struct DailyMetricsTests {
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

    /// Monday 14 December 2026, 15:30.
    private var now: Date { date(2026, 12, 14, 15, 30) }

    private func record(
        _ app: String,
        _ start: Date,
        minutes: Double,
        category: String = DefaultCatalog.engineeringID,
        device: DeviceKind = .mac,
        focus: Bool = false
    ) -> ActivityRecord {
        ActivityRecord(
            deviceID: "device-\(device.rawValue)",
            deviceName: device.displayName,
            deviceKind: device,
            bundleID: "com.example.\(app.lowercased())",
            appName: app,
            categoryID: category,
            startDate: start,
            endDate: start.addingTimeInterval(minutes * 60),
            source: .manual,
            isFocusSession: focus
        )
    }

    private func build(_ records: [ActivityRecord], from first: Date, device: DeviceKind? = nil, schedules: [FocusSchedule] = []) -> DailyMetrics {
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        var builder = DailyMetricsBuilder(days: DateInterval(start: first, end: end), deviceKind: device, schedules: schedules, categories: DefaultCatalog.categories, now: now, calendar: calendar)
        for record in records.sorted(by: { $0.startDate < $1.startDate }) { builder.add(record) }
        return builder.finish()
    }

    private func value(_ id: DailyMetric.ID, _ metrics: DailyMetrics, on day: Date) -> Double? {
        guard let tally = metrics.days.first(where: { $0.start == day }) else { return nil }
        return DailyMetric.named(id).value(on: tally)
    }

    private func close(_ a: Double?, _ b: Double, _ tolerance: Double = 0.5) -> Bool {
        a.map { abs($0 - b) <= tolerance } ?? false
    }

    // MARK: - Ranges

    @Test("Each day's range is the 25th–75th percentile of the 30 days before it, once there are 14")
    func baseline() {
        let values: [Double?] = (1...40).map(Double.init)
        let baseline = MetricBaseline(values: values)
        // Day 31 (index 30) looks at 1...30.
        #expect(baseline.range(at: 30) == 8.25...22.75)
        #expect(baseline.history[30] == 30)
        #expect(baseline.status(of: 5, at: 30) == .below)
        #expect(baseline.status(of: 15, at: 30) == .normal)
        #expect(baseline.status(of: 31, at: 30) == .above)
        #expect(baseline.status(of: nil, at: 30) == .noData)
        // Day 11 has only 10 days behind it.
        #expect(baseline.range(at: 10) == nil)
        #expect(baseline.status(of: 11, at: 10) == .building(daysLeft: 4))
        #expect(MetricStatus.building(daysLeft: 4).title == "Building your range · 4 more days")
        // Gaps are not history.
        let sparse = MetricBaseline(values: (0..<40).map { $0.isMultiple(of: 2) ? Double($0) : nil })
        #expect(sparse.history[30] == 15)
        #expect(sparse.range(at: 30) != nil)
        #expect(sparse.range(at: 20) == nil)
        #expect(MetricBaseline.percentile([4], 0.25) == 4)
    }

    @Test("Status and changes are coloured by the metric's good direction")
    func tones() {
        #expect(MetricStatus.below.tone(for: .higherIsBetter) == .bad)
        #expect(MetricStatus.above.tone(for: .higherIsBetter) == .good)
        #expect(MetricStatus.above.tone(for: .lowerIsBetter) == .bad)
        #expect(MetricStatus.below.tone(for: .lowerIsBetter) == .good)
        #expect(MetricStatus.above.tone(for: .neutral) == .neutral)
        #expect(MetricStatus.normal.tone(for: .higherIsBetter) == .neutral)

        let days = (0..<40).map { date(2026, 11, 1).addingTimeInterval(Double($0) * 86_400) }
        let rising = MetricSeries(metric: .named(.contextSwitches), days: days, values: (0..<40).map { Double($0) })
        let changes = rising.changes(endingAt: 39)
        #expect(changes.map(\.days) == [3, 7, 14, 30, 90])
        #expect(changes[0].delta == 3)
        #expect(changes[0].tone == .bad) // more switches is worse
        #expect(changes[3].delta == 30)
        #expect(changes[4].delta == nil)
        #expect(changes[1].averages.count == 8)
        let deep = MetricSeries(metric: .named(.deepWork), days: days, values: (0..<40).map { Double($0) * 600 })
        #expect(deep.changes(endingAt: 39)[0].tone == .good)
    }

    // MARK: - Definitions

    @Test("Every metric has a unique id; the device filter decides which show")
    func definitions() {
        #expect(Set(DailyMetric.all.map(\.id)).count == DailyMetric.all.count)
        #expect(Set(DailyMetric.all.map(\.id)) == Set(DailyMetric.ID.allCases))
        func shown(_ filter: DeviceKind?) -> Set<DailyMetric.ID> {
            Set(DailyMetric.all.filter { $0.devices.isShown(for: filter) }.map(\.id))
        }
        let shared: Set<DailyMetric.ID> = [.focusScore, .focusTime, .focusShare, .deepWork, .longestFocus, .offTask, .screenTime, .focusTimer, .dayStart, .dayEnd]
        #expect(shown(.mac) == shared.union([.contextSwitches, .scheduleAdherence, .blockedAttempts]))
        #expect(shown(.iPhone) == shared.union([.phoneSessions, .firstPhoneUse, .lateNightPhone, .phoneEntertainment]))
        #expect(shown(.iPad) == shared.union([.iPadLearning, .iPadEvening]))
        #expect(shown(nil) == Set(DailyMetric.ID.allCases))
        #expect(DailyMetric.named(.phoneDuringFocus).devices.crossDevice)

        let score = DailyMetric.named(.focusScore)
        #expect(score.zone(for: 30)?.name == "Poor")
        #expect(score.zone(for: 45)?.name == "Normal")
        #expect(score.zone(for: 82)?.name == "Optimal")

        #expect(MetricUnit.duration.format(9000) == "2h 30m")
        #expect(MetricUnit.percent.format(0.414) == "41%")
        #expect(MetricUnit.perHour.format(8.44) == "8.4/hr")
        #expect(MetricUnit.count("sessions").format(12) == "12 sessions")
        #expect(MetricUnit.timeOfDay.format(8 * 3600 + 42 * 60, calendar: calendar) == "8:42")
        #expect(MetricUnit.duration.formatChange(-720) == "−12m")
        #expect(MetricUnit.percent.formatChange(0.04) == "+4 pts")
    }

    // MARK: - Daily values

    @Test("Shared daily values match the Overview's engine for each sample day")
    func matchesEngine() {
        let samples = CategorizationEngine().contextualized(SampleDataGenerator.generate(referenceDate: now, calendar: calendar))
        let first = calendar.startOfDay(for: samples[0].startDate)
        let metrics = build(samples, from: first)
        #expect(metrics.days.count > 1000)
        #expect(metrics.lastFullDay == metrics.days.count - 2)
        for offset in [1, 2, 6, 40, 300, 900] {
            let day = calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: now))!
            let filter = AnalyticsFilter(dateInterval: DateInterval(start: day, end: calendar.date(byAdding: .day, value: 1, to: day)!))
            let engine = AnalyticsEngine.compute(records: samples, categories: DefaultCatalog.categories, filter: filter, calendar: calendar)
            guard let tally = metrics.days.first(where: { $0.start == day }) else { Issue.record("missing \(day)"); continue }
            #expect(close(tally.measures.tracked, engine.deviceSumDuration))
            #expect(close(tally.measures.focus, engine.focusDuration))
            #expect(close(tally.measures.wallClock, engine.wallClockDuration))
            #expect(close(tally.measures.deepWork, engine.deepWorkDuration))
            #expect(tally.measures.switches == engine.contextSwitches)
            #expect(tally.measures.focusScore == engine.focusScore)
            if let firstRecord = engine.filteredRecords.first {
                #expect(close(value(.dayStart, metrics, on: day), firstRecord.startDate.timeIntervalSince(day)))
            }
        }
    }

    @Test("Mac metrics count only the Mac; schedule adherence is Work or Learning inside scheduled time")
    func macMetrics() {
        let monday = date(2026, 12, 7)
        let records = [
            record("Xcode", date(2026, 12, 7, 9, 30), minutes: 50),
            record("Terminal", date(2026, 12, 7, 10, 20), minutes: 10),
            record("Slack", date(2026, 12, 7, 10, 30), minutes: 30, category: DefaultCatalog.communicationID),
            record("Kindle", date(2026, 12, 7, 11, 0), minutes: 40, category: DefaultCatalog.researchID, device: .iPad)
        ]
        let schedule = FocusSchedule(weekdays: [2], startMinute: 9 * 60, endMinute: 12 * 60)
        let metrics = build(records, from: date(2026, 12, 1), schedules: [schedule])
        // Focus runs on from the Mac to the iPad's reading; half an hour of messages ends the first stretch.
        #expect(close(value(.deepWork, metrics, on: monday), 100 * 60))
        #expect(close(value(.longestFocus, metrics, on: monday), 60 * 60))
        // Two switches (Xcode → Terminal → Slack) in 1.5 Mac hours.
        #expect(close(value(.contextSwitches, metrics, on: monday), 2 / 1.5, 0.001))
        #expect(close(value(.scheduleAdherence, metrics, on: monday), 60.0 / 180, 0.0001))
        #expect(value(.scheduleAdherence, metrics, on: date(2026, 12, 8)) == nil)
        #expect(value(.deepWork, metrics, on: date(2026, 12, 8)) == nil)
        #expect(close(value(.iPadLearning, metrics, on: monday), 40 * 60))

        let noSchedule = build(records, from: date(2026, 12, 1))
        #expect(value(.scheduleAdherence, noSchedule, on: monday) == nil)
    }

    @Test("iPhone metrics: sessions after 5 quiet minutes, first use, late night until 05:00, social time")
    func phoneMetrics() {
        let day = date(2026, 12, 9)
        let records = [
            record("Messages", date(2026, 12, 9, 7, 10), minutes: 3, category: DefaultCatalog.communicationID, device: .iPhone),
            record("Instagram", date(2026, 12, 9, 7, 15), minutes: 5, category: DefaultCatalog.entertainmentID, device: .iPhone), // 2 min later: same session
            record("YouTube", date(2026, 12, 9, 12, 0), minutes: 10, category: DefaultCatalog.entertainmentID, device: .iPhone),
            record("Reddit", date(2026, 12, 9, 23, 30), minutes: 60, category: DefaultCatalog.entertainmentID, device: .iPhone),
            record("X", date(2026, 12, 10, 3, 0), minutes: 20, category: DefaultCatalog.entertainmentID, device: .iPhone),
            record("Netflix", date(2026, 12, 9, 21, 30), minutes: 45, category: DefaultCatalog.entertainmentID, device: .iPad)
        ]
        let metrics = build(records, from: date(2026, 12, 1))
        #expect(value(.phoneSessions, metrics, on: day) == 3)
        #expect(close(value(.firstPhoneUse, metrics, on: day), (7 * 60 + 10) * 60))
        // 23:30–00:30 and 03:00–03:20 both belong to the night of the 9th.
        #expect(close(value(.lateNightPhone, metrics, on: day), 80 * 60))
        #expect(close(value(.phoneEntertainment, metrics, on: day), (5 + 10 + 30) * 60))
        #expect(close(value(.iPadEvening, metrics, on: day), 45 * 60))
        // Sessions belong to the day they start: the 10th only has the one at 03:00.
        #expect(value(.phoneSessions, metrics, on: date(2026, 12, 10)) == 1)
        #expect(close(value(.lateNightPhone, metrics, on: date(2026, 12, 10)), 0))
        #expect(close(value(.dayEnd, metrics, on: day), 24 * 3600))
    }

    @Test("Phone during focus is iPhone or iPad time inside Mac focus, overlaps once")
    func phoneDuringFocus() {
        let day = date(2026, 12, 9)
        let records = [
            record("Xcode", date(2026, 12, 9, 9), minutes: 60),
            record("Slack", date(2026, 12, 9, 10), minutes: 30, category: DefaultCatalog.communicationID),
            record("Instagram", date(2026, 12, 9, 9, 30), minutes: 15, category: DefaultCatalog.entertainmentID, device: .iPhone),
            record("Books", date(2026, 12, 9, 9, 40), minutes: 10, category: DefaultCatalog.researchID, device: .iPad),
            record("WhatsApp", date(2026, 12, 9, 10, 10), minutes: 5, category: DefaultCatalog.communicationID, device: .iPhone)
        ]
        let metrics = build(records, from: date(2026, 12, 1))
        #expect(close(value(.phoneDuringFocus, metrics, on: day), 20 * 60))
        #expect(value(.phoneDuringFocus, metrics, on: date(2026, 12, 10)) == nil)
        #expect(close(value(.iPhoneShare, metrics, on: day), 20.0 / 120, 0.0001))

        let phoneOnly = build(records, from: date(2026, 12, 1), device: .iPhone)
        #expect(close(value(.screenTime, phoneOnly, on: day), 20 * 60))
        #expect(value(.deepWork, phoneOnly, on: day) == 0)
        // Instagram beside Xcode is distraction, not focus.
        #expect(close(value(.focusTime, metrics, on: day), 45 * 60))
        #expect(close(metrics.days.first { $0.start == day }?.attention.distraction, 15 * 60))
        #expect(phoneOnly.allSeries().map(\.metric.id).contains(.phoneSessions))
        #expect(!phoneOnly.allSeries().map(\.metric.id).contains(.phoneDuringFocus))
    }

    // MARK: - Charts

    @Test("Weekly points average their days and their ranges; zone shares count days")
    func points() {
        let start = date(2026, 10, 5) // a Monday
        let days = (0..<56).map { calendar.date(byAdding: .day, value: $0, to: start)! }
        let values: [Double?] = (0..<56).map { $0 % 7 == 6 ? nil : Double(40 + $0) }
        let series = MetricSeries(metric: .named(.focusScore), days: days, values: values)
        let window = DateInterval(start: date(2026, 11, 2), end: date(2026, 11, 30))
        let weeks = series.points(in: window, unit: .week, calendar: calendar)
        #expect(weeks.count == 4)
        #expect(weeks[0].start == date(2026, 11, 2))
        #expect(weeks[0].days == 6)
        #expect(weeks[0].value == 70.5) // 68 to 73
        #expect(weeks.allSatisfy { $0.low != nil && $0.high != nil })
        let daily = series.points(in: window, unit: .day, calendar: calendar)
        #expect(daily.count == 28)
        #expect(daily[6].value == nil && daily[6].status == .noData)

        let range = series.indices(in: window)
        #expect(range.count == 28)
        let shares = series.zoneShares(in: range)
        #expect(shares.map(\.zone.name) == ["Poor", "Normal", "Optimal"])
        #expect(shares.reduce(0) { $0 + $1.days } == 24)
        #expect(shares[1].days == 2) // 68 and 69
        #expect(shares[2].days == 22)
        #expect(series.average(in: range) == 81)
        #expect(series.lastValue(atOrBefore: 55) == 54)
    }

    @Test("Today is drawn as so far and stays out of its week's average until it's the only day")
    func todaySoFar() {
        let start = date(2026, 12, 7) // a Monday
        let days = (0..<9).map { calendar.date(byAdding: .day, value: $0, to: start)! }
        let interval = DateInterval(start: start, end: date(2026, 12, 16))
        // Today is Tuesday 15 December, the ninth day.
        let series = MetricSeries(metric: .named(.focusScore), days: days, values: [50, 50, 50, 50, 50, 50, 50, 60, 10])
        let daily = series.points(in: interval, unit: .day, today: 8, calendar: calendar)
        #expect(daily.last?.value == 10 && daily.last?.isSoFar == true)
        #expect(daily.dropLast().allSatisfy { !$0.isSoFar })
        let weeks = series.points(in: interval, unit: .week, today: 8, calendar: calendar)
        #expect(weeks.map(\.value) == [50, 60])
        #expect(weeks.allSatisfy { !$0.isSoFar })
        let alone = MetricSeries(metric: .named(.focusScore), days: days, values: [50, 50, 50, 50, 50, 50, 50, nil, 10])
        let last = alone.points(in: interval, unit: .week, today: 8, calendar: calendar).last
        #expect(last?.value == 10 && last?.isSoFar == true)
        // When the day ended can't be told before it has.
        let ends = MetricSeries(metric: .named(.dayEnd), days: days, values: Array(repeating: 60_000, count: 9))
        #expect(ends.points(in: interval, unit: .day, today: 8, calendar: calendar).last?.value == nil)
    }

    @Test("Windows end with today and step back by their own length")
    func windows() {
        let first = date(2024, 3, 1)
        let thirty = MetricWindow(span: .days30)
        #expect(thirty.interval(firstDay: first, now: now, calendar: calendar) == DateInterval(start: date(2026, 11, 15), end: date(2026, 12, 15)))
        #expect(thirty.stepped(-1).interval(firstDay: first, now: now, calendar: calendar) == DateInterval(start: date(2026, 10, 16), end: date(2026, 11, 15)))
        let week = MetricWindow(span: .days7)
        #expect(week.interval(firstDay: first, now: now, calendar: calendar) == DateInterval(start: date(2026, 12, 8), end: date(2026, 12, 15)))
        #expect(!week.canStepForward(now: now, calendar: calendar))
        #expect(!thirty.canStepForward(now: now, calendar: calendar))
        #expect(thirty.stepped(-1).canStepForward(now: now, calendar: calendar))
        #expect(thirty.canStepBack(firstDay: first, now: now, calendar: calendar))
        #expect(MetricWindow(span: .months3).interval(firstDay: first, now: now, calendar: calendar).start == date(2026, 9, 15))
        #expect(MetricWindow(span: .year).interval(firstDay: first, now: now, calendar: calendar).start == date(2025, 12, 15))
        let all = MetricWindow(span: .all)
        #expect(all.interval(firstDay: first, now: now, calendar: calendar) == DateInterval(start: first, end: date(2026, 12, 15)))
        #expect(!all.canStepBack(firstDay: first, now: now, calendar: calendar))
        let custom = MetricWindow.custom(from: date(2026, 11, 1), to: date(2026, 11, 10), calendar: calendar)
        #expect(custom.interval(firstDay: first, now: now, calendar: calendar) == DateInterval(start: date(2026, 11, 1), end: date(2026, 11, 11)))
        #expect(custom.stepped(-1).interval(firstDay: first, now: now, calendar: calendar).start == date(2026, 10, 22))

        let year = MetricWindow(span: .year).interval(firstDay: first, now: now, calendar: calendar)
        #expect(MetricWindow.automaticUnit(for: thirty.interval(firstDay: first, now: now, calendar: calendar)) == .day)
        #expect(MetricWindow.automaticUnit(for: year) == .week)
        #expect(!MetricWindow.allows(.day, for: year, calendar: calendar))
        #expect(MetricWindow.allows(.month, for: year, calendar: calendar))
    }

    @Test("Building only the last few days gives the same yesterday and today as building everything")
    func recentDaysMatch() {
        let samples = CategorizationEngine().contextualized(SampleDataGenerator.generate(referenceDate: now, calendar: calendar))
        let today = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: today)!
        let warmUp = calendar.date(byAdding: .day, value: -3, to: today)!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        for device in [nil, DeviceKind.mac, .iPhone] {
            let full = build(samples, from: calendar.startOfDay(for: samples[0].startDate), device: device, schedules: [FocusSchedule()])
            var builder = DailyMetricsBuilder(days: DateInterval(start: warmUp, end: end), deviceKind: device, schedules: [FocusSchedule()], categories: DefaultCatalog.categories, now: now, calendar: calendar)
            for record in samples where record.endDate > warmUp { builder.add(record) }
            let recent = builder.finish()
            let kept = recent.days.filter { $0.start >= yesterday }
            #expect(kept.count == 2)
            #expect(kept == full.days.filter { $0.start >= yesterday })
        }
    }

    // MARK: - Speed

    @Test("Three years of samples make every daily series quickly")
    func speed() {
        let samples = CategorizationEngine().contextualized(SampleDataGenerator.generate(referenceDate: now, calendar: calendar))
        let schedule = FocusSchedule()
        let clock = ContinuousClock()
        var series: [MetricSeries] = []
        let first = calendar.startOfDay(for: samples[0].startDate)
        let build = clock.measure {
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
            var builder = DailyMetricsBuilder(days: DateInterval(start: first, end: end), schedules: [schedule], categories: DefaultCatalog.categories, now: now, calendar: calendar)
            for record in samples { builder.add(record) }
            let metrics = builder.finish()
            series = metrics.allSeries()
        }
        print("Daily metrics over \(samples.count) records, \(series.first?.days.count ?? 0) days, \(series.count) series: \(build.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1))))")
        #expect(series.count == DailyMetric.all.count)
        #expect(build < .seconds(3))
    }
}
