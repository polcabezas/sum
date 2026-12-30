import Foundation
import Testing
import SumCore

@Suite("Analytics insights")
struct AnalyticsInsightsTests {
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

    private let categories = DefaultCatalog.categories

    private func record(
        _ app: String,
        _ start: Date,
        minutes: Double,
        category: String = DefaultCatalog.engineeringID,
        device: DeviceKind = .mac,
        deviceID: String? = nil,
        domain: String? = nil,
        bundleID: String? = nil,
        focus: Bool = false
    ) -> ActivityRecord {
        ActivityRecord(
            deviceID: deviceID ?? "device-\(device.rawValue)",
            deviceName: device.displayName,
            deviceKind: device,
            bundleID: bundleID ?? "com.example.\(app.lowercased())",
            appName: app,
            domain: domain,
            categoryID: category,
            startDate: start,
            endDate: start.addingTimeInterval(minutes * 60),
            source: .manual,
            isFocusSession: focus
        )
    }

    /// Three years of sample history, labelled as the app stores it.
    private static let samples: [ActivityRecord] = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        cal.locale = Locale(identifier: "en_GB")
        cal.firstWeekday = 2
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 15, minute: 30))!
        return CategorizationEngine().contextualized(SampleDataGenerator.generate(referenceDate: now, calendar: cal))
    }()

    private func query(_ period: BriefPeriod, _ size: AnalyticsBarSize = .auto, device: DeviceKind? = nil, kinds: AnalyticsKindFilter = .all) -> AnalyticsQuery {
        AnalyticsQuery(period: period, barSize: size, deviceKind: device, kinds: kinds, now: now, calendar: calendar)
    }

    private func insights(_ records: [ActivityRecord], _ query: AnalyticsQuery) -> AnalyticsInsights {
        AnalyticsInsights.compute(records: records, categories: categories, query: query, calendar: calendar)
    }

    private func close(_ a: Double, _ b: Double, _ tolerance: Double = 0.5) -> Bool {
        abs(a - b) <= tolerance
    }

    // MARK: - Same numbers as the Overview

    @Test("With no filters the totals, score, apps, categories and devices match the Overview's engine", arguments: [
        BriefPeriod.today, .yesterday, .thisWeek, .last(30), .thisYear
    ])
    func matchesAnalyticsEngine(period: BriefPeriod) {
        let result = insights(Self.samples, query(period))
        for (interval, measures) in [(period.interval(now: now, calendar: calendar), result.current), (period.comparisonInterval(now: now, calendar: calendar), result.previous)] {
            let engine = AnalyticsEngine.compute(records: Self.samples, categories: categories, filter: AnalyticsFilter(dateInterval: interval), now: now, calendar: calendar)
            #expect(close(measures.tracked, engine.deviceSumDuration))
            #expect(close(measures.wallClock, engine.wallClockDuration))
            #expect(close(measures.focus, engine.focusDuration))
            #expect(close(measures.distraction, engine.distractionDuration))
            #expect(close(measures.leisure, engine.leisureDuration))
            #expect(close(measures.deepWork, engine.deepWorkDuration))
            #expect(measures.switches == engine.contextSwitches)
            #expect(close(measures.switchesPerHour, engine.contextSwitchesPerHour, 0.001))
            #expect(measures.focusScore == engine.focusScore)
        }

        let engine = AnalyticsEngine.compute(records: Self.samples, categories: categories, filter: AnalyticsFilter(dateInterval: period.interval(now: now, calendar: calendar)), calendar: calendar)
        #expect(result.deepWorkBlocks == engine.deepWorkBlocks.count)
        let engineApps = engine.byAppAndSite.prefix(15)
        #expect(result.apps.prefix(15).map(\.name) == engineApps.map(\.appName))
        for (mine, theirs) in zip(result.apps, engineApps) {
            #expect(close(mine.duration, theirs.duration))
            #expect(mine.sessions == theirs.sessionCount)
            #expect(mine.isWebsite == theirs.isWebsite)
            #expect(mine.category.id == theirs.category.id)
        }
        #expect(result.categories.map(\.category.id) == engine.byCategory.map(\.category.id))
        #expect(zip(result.categories, engine.byCategory).allSatisfy { close($0.duration, $1.duration) && $0.sessions == $1.sessionCount })
        #expect(result.devices.filter { $0.duration > 0 }.map(\.kind) == DeviceKind.allCases.filter { kind in engine.byDeviceKind.contains { $0.kind == kind } })
        for device in result.devices where device.duration > 0 {
            #expect(close(device.duration, engine.byDeviceKind.first { $0.kind == device.kind }?.duration ?? 0))
        }
    }

    @Test("Bars, days and the heatmap add up to the period's totals")
    func partsAddUp() {
        for size in [AnalyticsBarSize.auto, .week, .month] {
            let result = insights(Self.samples, query(.last(90), size))
            let bars = result.buckets.map(\.measures)
            #expect(close(bars.reduce(0) { $0 + $1.tracked }, result.current.tracked))
            #expect(close(bars.reduce(0) { $0 + $1.wallClock }, result.current.wallClock))
            #expect(close(bars.reduce(0) { $0 + $1.deepWork }, result.current.deepWork))
            #expect(bars.reduce(0) { $0 + $1.switches } == result.current.switches)
            #expect(close(result.buckets.reduce(0) { $0 + $1.byDevice.values.reduce(0, +) }, result.current.tracked))
            #expect(close(result.buckets.reduce(0) { $0 + $1.byCategory.values.reduce(0, +) }, result.current.tracked))
            #expect(close(result.days.reduce(0) { $0 + $1.measures.tracked }, result.current.tracked))
            #expect(close(result.days.reduce(0) { $0 + $1.measures.deepWork }, result.current.deepWork))
            #expect(close(result.heatmap.reduce(0) { $0 + $1.total }, result.current.tracked))
            #expect(close(result.heatmap.reduce(0) { $0 + $1.focus }, result.current.focus))
            #expect(close(result.heatmap.reduce(0) { $0 + $1.distraction }, result.current.distraction))
            #expect(close(result.apps.reduce(0) { $0 + $1.duration }, result.current.tracked))
            #expect(close(result.categories.reduce(0) { $0 + $1.share }, 1, 0.0001))
        }
    }

    // MARK: - Bar sizes

    @Test("Auto picks hours, days, weeks or months; fixed sizes need 2 to 400 bars")
    func barSizes() {
        let threeYears = BriefPeriod.last(1096).interval(now: now, calendar: calendar)
        #expect(AnalyticsTimeUnit.automatic(for: BriefPeriod.today.interval(now: now, calendar: calendar)) == .hour)
        #expect(AnalyticsTimeUnit.automatic(for: BriefPeriod.last(30).interval(now: now, calendar: calendar)) == .day)
        #expect(AnalyticsTimeUnit.automatic(for: BriefPeriod.thisYear.interval(now: now, calendar: calendar)) == .week)
        #expect(AnalyticsTimeUnit.automatic(for: threeYears) == .month)

        #expect(AnalyticsTimeUnit.day.barCount(in: threeYears, calendar: calendar) == 1096)
        #expect(!AnalyticsBarSize.day.isAvailable(for: threeYears, calendar: calendar))
        #expect(AnalyticsBarSize.week.isAvailable(for: threeYears, calendar: calendar))
        #expect(AnalyticsBarSize.month.isAvailable(for: threeYears, calendar: calendar))
        #expect(AnalyticsBarSize.year.isAvailable(for: threeYears, calendar: calendar))
        #expect(AnalyticsBarSize.day.resolvedUnit(for: threeYears, calendar: calendar) == .month)

        // A single day: one bar of a day, week, month or year says nothing, so only Auto (hours) is offered.
        let today = BriefPeriod.today.interval(now: now, calendar: calendar)
        #expect(AnalyticsBarSize.allCases.filter { $0.isAvailable(for: today, calendar: calendar) } == [.auto])

        // Last 30 days (Sunday 15 Nov – Monday 14 Dec) in weeks: six bars from Monday 9 Nov, the first and last a day each.
        let weeks = insights([], query(.last(30), .week))
        #expect(weeks.query.unit == .week)
        #expect(weeks.buckets.count == 6)
        #expect(weeks.buckets.first?.start == date(2026, 11, 9))
        #expect(weeks.buckets.first?.interval.start == date(2026, 11, 15))
        #expect(weeks.buckets.first?.isPartial == true)
        #expect(weeks.buckets.last?.interval.end == date(2026, 12, 15))
        #expect(weeks.buckets.dropFirst().dropLast().allSatisfy { !$0.isPartial })

        let months = insights([], query(.last(1096), .month))
        #expect(months.buckets.count == 37)
    }

    // MARK: - Filters

    @Test("Device and kind filters narrow every number; focus sessions ignore the kind filter")
    func filters() {
        let morning = date(2026, 12, 14, 9)
        let records = [
            record("Xcode", morning, minutes: 50, focus: true),
            record("YouTube", morning.addingTimeInterval(50 * 60 + 20), minutes: 10, category: DefaultCatalog.distractionID, focus: true),
            record("Xcode", morning.addingTimeInterval(60 * 60 + 40), minutes: 30, focus: true),
            record("Finder", morning.addingTimeInterval(95 * 60), minutes: 5, category: DefaultCatalog.utilitiesID),
            record("Instagram", morning.addingTimeInterval(20 * 60), minutes: 15, category: DefaultCatalog.entertainmentID, device: .iPhone)
        ]
        let all = insights(records, query(.today))
        #expect(close(all.current.tracked, (50 + 10 + 30 + 5 + 15) * 60))
        #expect(all.sessions.count == 1)
        // 9:00 to 10:30:40, the distraction inside it included.
        #expect(close(all.sessions.total, 90 * 60 + 40))

        let focus = insights(records, query(.today, kinds: .focus))
        #expect(close(focus.current.tracked, 80 * 60))
        #expect(focus.current.distraction == 0)
        #expect(focus.apps.map(\.name) == ["Xcode"])
        #expect(focus.sessions == all.sessions)

        let distractions = insights(records, query(.today, kinds: .distractions))
        #expect(close(distractions.current.tracked, 25 * 60))
        #expect(Set(distractions.apps.map(\.name)) == ["YouTube", "Instagram"])

        let withoutNeutral = insights(records, query(.today, kinds: .withoutNeutral))
        #expect(close(withoutNeutral.current.tracked, 105 * 60))

        let phone = insights(records, query(.today, device: .iPhone))
        #expect(close(phone.current.tracked, 15 * 60))
        #expect(phone.devices.map(\.kind) == [.iPhone])
        #expect(phone.sessions.count == 0)

        #expect(AnalyticsKindFilter.focus.kinds == [.work, .learning])
        #expect(AnalyticsKindFilter.distractions.kinds == [.leisure, .distraction])
        #expect(AnalyticsKindFilter.withoutNeutral.kinds == [.work, .learning, .leisure, .distraction])
    }

    // MARK: - Sections

    @Test("Focus sessions join work-block time less than 2 minutes apart, skip breaks, and count by weekday")
    func focusSessions() {
        let monday = date(2026, 12, 7, 9)
        let records = [
            record("Xcode", monday, minutes: 40, focus: true),
            record("Terminal", monday.addingTimeInterval(41 * 60), minutes: 20, focus: true),
            record("Break", monday.addingTimeInterval(62 * 60), minutes: 10, category: DefaultCatalog.breakID, bundleID: "io.sum.break", focus: true),
            record("Xcode", monday.addingTimeInterval(80 * 60), minutes: 30, focus: true),
            record("Reading", date(2026, 12, 9, 14), minutes: 90, category: DefaultCatalog.researchID, bundleID: "io.sum.focus", focus: true)
        ]
        let result = insights(records, query(.last(30)))
        #expect(result.sessions.count == 3)
        #expect(close(result.sessions.total, (61 + 30 + 90) * 60))
        #expect(result.sessions.longest == DateInterval(start: date(2026, 12, 9, 14), duration: 90 * 60))
        #expect(close(result.sessions.average, (61 + 30 + 90) * 60 / 3))
        #expect(result.sessions.countByWeekday[1] == 2) // Monday
        #expect(result.sessions.countByWeekday[3] == 1) // Wednesday
        #expect(result.previousSessions.count == 0)
    }

    @Test("The heatmap puts time in its weekday and hour, and counts the weekdays so far")
    func heatmap() {
        let records = [
            record("Xcode", date(2026, 12, 14, 9, 30), minutes: 90),
            record("YouTube", date(2026, 12, 13, 23, 30), minutes: 60, category: DefaultCatalog.distractionID)
        ]
        let result = insights(records, query(.thisWeek.stepped(0)))
        func cell(_ weekday: Int, _ hour: Int) -> AnalyticsInsights.HeatCell {
            result.heatmap[(weekday - 1) * 24 + hour]
        }
        // This week starts Monday 14 Dec, so Sunday's half hour before midnight is outside it.
        #expect(close(cell(2, 9).focus, 30 * 60))
        #expect(close(cell(2, 10).focus, 60 * 60))
        #expect(close(cell(2, 0).distraction, 30 * 60))
        #expect(cell(1, 23).total == 0)
        #expect(result.heatmap.count == 168)
        #expect(result.weekdayCounts == [0, 1, 0, 0, 0, 0, 0])

        let month = insights(records, query(.thisMonth))
        #expect(close(month.heatmap[(1 - 1) * 24 + 23].distraction, 30 * 60))
        #expect(month.weekdayCounts.reduce(0, +) == 14)
        #expect(month.weekdayCounts[1] == 2) // Mondays 7 and 14 December
    }

    @Test("Records: best day, longest deep-work block, and streaks of days with enough deep work")
    func records() {
        // 2h 10m of deep work on 10, 11, 12 and 14 Dec; 13 Dec only 1h; today (14th, still running) reaches it too.
        var records: [ActivityRecord] = []
        for day in [10, 11, 12, 14] {
            records.append(record("Xcode", date(2026, 12, day, 9), minutes: 130))
        }
        records.append(record("Figma", date(2026, 12, 13, 10), minutes: 60, category: DefaultCatalog.designID))
        records.append(record("Cursor", date(2026, 12, 1, 9), minutes: 200))
        let result = insights(records, query(.thisMonth))
        let streaks = result.streaks(minimumDeepWork: 2 * 3600)
        #expect(streaks.current.days == 1)
        #expect(streaks.longest.days == 3)
        #expect(streaks.longest.first == date(2026, 12, 10))
        #expect(streaks.longest.last == date(2026, 12, 12))
        #expect(result.streaks(minimumDeepWork: 3600).current.days == 5)
        #expect(result.bestDay?.start == date(2026, 12, 1))
        #expect(result.longestBlock?.appName == "Cursor")
        #expect(close(result.longestBlock?.interval.duration ?? 0, 200 * 60))
        #expect(result.daysSoFar.count == 14)

        // Today not reached yet: it does not break the run that ended yesterday.
        let early = insights([11, 12, 13].map { record("Xcode", date(2026, 12, $0, 9), minutes: 130) }, query(.thisMonth))
        #expect(early.streaks(minimumDeepWork: 2 * 3600).current.days == 3)
        #expect(early.streaks(minimumDeepWork: 2 * 3600).current.last == date(2026, 12, 13))
    }

    @Test("Apps, categories and devices compare with the period before")
    func comparison() {
        let records = [
            record("Xcode", date(2026, 12, 14, 9), minutes: 120),
            record("Xcode", date(2026, 12, 13, 9), minutes: 60),
            record("Safari", date(2026, 12, 14, 12), minutes: 30, category: DefaultCatalog.engineeringID, domain: "github.com", bundleID: "com.apple.Safari"),
            record("Slack", date(2026, 12, 13, 11), minutes: 20, category: DefaultCatalog.communicationID)
        ]
        let result = insights(records, query(.today))
        let xcode = result.apps.first { $0.name == "Xcode" }
        #expect(xcode?.previousDuration == 3600)
        #expect(xcode?.change == 1)
        let github = result.apps.first { $0.isWebsite }
        #expect(github?.id == "web:github.com")
        #expect(github?.name == "github.com")
        #expect(github?.change == nil)
        #expect(!result.apps.contains { $0.name == "Slack" })
        #expect(result.buckets.count == 24)
        #expect(close(result.previous.tracked, 80 * 60)) // yesterday until 15:30
        #expect(close(result.devices.first?.previousDuration ?? 0, 80 * 60))
        #expect(result.categories.first { $0.category.id == DefaultCatalog.communicationID } == nil)
    }

    @Test("Periods round-trip through their saved text")
    func periodStorage() {
        let periods = BriefPeriod.presets + [
            BriefPeriod.thisWeek.stepped(-3),
            BriefPeriod.last(30).stepped(-1),
            BriefPeriod.custom(from: date(2026, 10, 3), to: date(2026, 10, 19), now: now, calendar: calendar)
        ]
        for period in periods {
            #expect(BriefPeriod(storageValue: period.storageValue) == period)
        }
        #expect(BriefPeriod(storageValue: "nonsense") == nil)
        #expect(BriefPeriod(storageValue: "days:0:0") == nil)
    }

    // MARK: - Speed

    @Test("Three years of samples, and the three years before, build quickly")
    func speed() {
        let records = Self.samples
        let clock = ContinuousClock()
        var result: AnalyticsInsights?
        var timings: [Duration] = []
        for size in [AnalyticsBarSize.auto, .week] {
            let query = query(.last(1096), size)
            let elapsed = clock.measure {
                var builder = AnalyticsInsights.Builder(query: query, categories: categories, calendar: calendar)
                for record in records { builder.add(record) }
                result = builder.finish()
            }
            timings.append(elapsed)
        }
        print("Analytics over \(records.count) records, 3 years: \(timings.map { $0.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1))) })")
        #expect(result?.apps.isEmpty == false)
        #expect(timings.allSatisfy { $0 < .seconds(3) })
    }
}
