import Foundation
import Testing
@testable import SumCore

@Suite("Stale timer & off-screen silence rules")
struct StaleTimerAndOffScreenTests {
    private static let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return cal
    }()
    private var calendar: Calendar { Self.calendar }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func record(
        _ category: String,
        from start: Date,
        to end: Date,
        device: DeviceKind = .mac,
        bundleID: String? = nil,
        appName: String? = nil,
        focus: Bool = false,
        offScreen: Bool? = nil
    ) -> ActivityRecord {
        ActivityRecord(
            deviceID: device.rawValue,
            deviceName: device.displayName,
            deviceKind: device,
            bundleID: bundleID ?? category,
            appName: appName ?? category,
            categoryID: category,
            startDate: start,
            endDate: end,
            source: bundleID == FocusEntry.bundleID ? .focusTimer : .macAutomatic,
            isFocusSession: focus,
            offScreenConfirmed: offScreen
        )
    }

    // MARK: - Off-screen silence limits

    @Test("Normal (unconfirmed) entry drops continuous uncovered gaps > 10m, keeps <= 10m")
    func normalEntryDropsLongSilence() {
        let entry = record(DefaultCatalog.engineeringID, from: at(23, 19, 30), to: at(24, 7, 30),
                           bundleID: FocusEntry.bundleID, appName: "Focus", focus: true, offScreen: false)
        // Real Mac work from 19:30-20:25, with a 6-min pause 19:50-19:56.
        let work1 = record(DefaultCatalog.engineeringID, from: at(23, 19, 30), to: at(23, 19, 50))
        let work2 = record(DefaultCatalog.engineeringID, from: at(23, 19, 56), to: at(23, 20, 25))
        let records = [entry, work1, work2]

        // Next morning (Dec 24): 0 minutes of fake focus!
        let dec24 = AnalyticsEngine.compute(
            records: records,
            categories: DefaultCatalog.categories,
            filter: AnalyticsFilter(dateInterval: DateInterval(start: at(24, 0), duration: 86_400)),
            now: at(24, 9, 0),
            calendar: calendar
        )
        #expect(dec24.attention.focus == 0)
        #expect(dec24.attention.deep == 0)
        #expect(dec24.focusDuration == 0)

        // Evening (Dec 23): 20m + 6m (<=10m gap) + 29m = 55m, NOT 4.5h!
        let dec23 = AnalyticsEngine.compute(
            records: records,
            categories: DefaultCatalog.categories,
            filter: AnalyticsFilter(dateInterval: DateInterval(start: at(23, 0), duration: 86_400)),
            now: at(24, 9, 0),
            calendar: calendar
        )
        #expect(Int((dec23.attention.focus / 60).rounded()) == 55)

        // DailyMetricsBuilder matches AnalyticsEngine.
        var daily = DailyMetricsBuilder(
            days: DateInterval(start: at(23, 0), end: at(25, 0)),
            categories: DefaultCatalog.categories,
            now: at(24, 9, 0),
            calendar: calendar
        )
        for r in records.sorted(by: { ($0.startDate, $0.id) < ($1.startDate, $1.id) }) { daily.add(r) }
        let built = daily.finish()
        #expect(Int((built.days[0].attention.focus / 60).rounded()) == 55)
        #expect(built.days[1].attention.focus == 0)
    }

    @Test("Confirmed off-screen entry counts screen-less reading cleanly as focus and deep work")
    func confirmedOffScreenCounts() {
        let entry = record(DefaultCatalog.engineeringID, from: at(23, 20, 30), to: at(23, 22, 0),
                           bundleID: FocusEntry.bundleID, appName: "Focus", focus: true, offScreen: true)
        let snap = AnalyticsEngine.compute(
            records: [entry],
            categories: DefaultCatalog.categories,
            filter: AnalyticsFilter(dateInterval: DateInterval(start: at(23, 0), duration: 86_400)),
            now: at(24, 9, 0),
            calendar: calendar
        )
        #expect(Int((snap.attention.focus / 60).rounded()) == 90)
        #expect(Int((snap.attention.deep / 60).rounded()) == 90)
    }

    @Test("Future-dated entries are clamped to now on Today")
    func futureClampedOnToday() {
        let future = record(DefaultCatalog.engineeringID, from: at(24, 8, 0), to: at(24, 20, 26),
                            bundleID: FocusEntry.bundleID, appName: "Focus", focus: true, offScreen: true)
        let snap = AnalyticsEngine.compute(
            records: [future],
            categories: DefaultCatalog.categories,
            filter: AnalyticsFilter(dateInterval: DateInterval(start: at(24, 0), duration: 86_400)),
            now: at(24, 9, 0),
            calendar: calendar
        )
        #expect(Int((snap.attention.focus / 60).rounded()) == 60)
    }

    @Test("Preview on iPhone without a timer counts as Learning / Focus and Deep Work")
    func previewOnIPhoneWithoutTimer() {
        let engine = CategorizationEngine()
        let cat = engine.categorize(bundleID: "shortcut.preview", appName: "Preview")
        #expect(cat == DefaultCatalog.researchID)
        let reading = record(cat, from: at(24, 8, 0), to: at(24, 8, 45), device: .iPhone, bundleID: "shortcut.preview", appName: "Preview")
        let snap = AnalyticsEngine.compute(
            records: [reading],
            categories: DefaultCatalog.categories,
            filter: AnalyticsFilter(dateInterval: DateInterval(start: at(24, 0), duration: 86_400)),
            now: at(24, 9, 0),
            calendar: calendar
        )
        #expect(Int((snap.attention.focus / 60).rounded()) == 45)
        #expect(Int((snap.attention.deep / 60).rounded()) == 45)
    }

    // MARK: - StaleTimer detection

    @Test("Overnight forgotten timer after Mac shutdown triggers crossedMidnight with suggested end at last Mac work")
    func overnightAfterMacShutdown() {
        let entry = RunningEntry(id: "e1", start: at(23, 19, 36), taskName: "Phase 2")
        let macWork = record(DefaultCatalog.engineeringID, from: at(23, 19, 36), to: at(23, 20, 25), appName: "cmux")
        let netflix = record(DefaultCatalog.entertainmentID, from: at(23, 20, 55), to: at(23, 21, 32), device: .iPhone, appName: "Netflix")
        let evidence = StaleTimer.Evidence.from(records: [macWork, netflix], categories: DefaultCatalog.categories,
                                                entryStart: entry.start, awaySince: at(23, 20, 25), now: at(24, 7, 29))
        let assessment = StaleTimer.evaluate(
            entry: entry, endDate: nil, ownerState: .away, ownerLastActiveAt: at(23, 20, 25),
            confirmedAt: nil, evidence: evidence, now: at(24, 7, 29), calendar: calendar
        )
        #expect(assessment?.reason == .crossedMidnight)
        #expect(assessment?.suggestedEnd == at(23, 20, 25))
    }

    @Test("Active coding past midnight does NOT trigger overnight warning")
    func activeLateNightCodingNoWarning() {
        let entry = RunningEntry(id: "e2", start: at(23, 23, 0), taskName: "Late deploy")
        let macWork = record(DefaultCatalog.engineeringID, from: at(23, 23, 0), to: at(24, 0, 29), appName: "Xcode")
        let evidence = StaleTimer.Evidence.from(records: [macWork], categories: DefaultCatalog.categories,
                                                entryStart: entry.start, awaySince: nil, now: at(24, 0, 30))
        let assessment = StaleTimer.evaluate(
            entry: entry, endDate: nil, ownerState: .active, ownerLastActiveAt: at(24, 0, 29),
            confirmedAt: nil, evidence: evidence, now: at(24, 0, 30), calendar: calendar
        )
        #expect(assessment == nil)
    }

    @Test("Explicit off-screen reading for 90 minutes does NOT trigger stale warning")
    func offScreenReadingNoWarning() {
        let entry = RunningEntry(id: "e3", start: at(23, 20, 30), taskName: "Read book", offScreen: true)
        let assessment = StaleTimer.evaluate(
            entry: entry, endDate: nil, ownerState: .away, ownerLastActiveAt: at(23, 20, 30),
            confirmedAt: nil, evidence: .init(), now: at(23, 22, 0), calendar: calendar
        )
        #expect(assessment == nil)
    }

    @Test("Mac away + sustained mobile leisure triggers offTaskAfterMacAway the same evening")
    func macAwayPlusNetflixSameEvening() {
        let entry = RunningEntry(id: "e4", start: at(23, 19, 36), taskName: "Work")
        let macWork = record(DefaultCatalog.engineeringID, from: at(23, 19, 36), to: at(23, 20, 25), appName: "cmux")
        let netflix = record(DefaultCatalog.entertainmentID, from: at(23, 20, 55), to: at(23, 21, 30), device: .iPhone, appName: "Netflix")
        let evidence = StaleTimer.Evidence.from(records: [macWork, netflix], categories: DefaultCatalog.categories,
                                                entryStart: entry.start, awaySince: at(23, 20, 25), now: at(23, 21, 35))
        let assessment = StaleTimer.evaluate(
            entry: entry, endDate: nil, ownerState: .away, ownerLastActiveAt: at(23, 20, 25),
            confirmedAt: nil, evidence: evidence, now: at(23, 21, 35), calendar: calendar
        )
        #expect(assessment?.reason == .offTaskAfterMacAway)
        #expect(assessment?.suggestedEnd == at(23, 20, 25))
    }
}
