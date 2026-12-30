import Foundation
import Testing
@testable import SumCore

@Suite("Daily coach")
struct DailyCoachTests {
    private static var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }

    private static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    @Test("Today below goal produces concrete next-block score lift lever")
    func todayBelowGoalProducesNextBlockLift() {
        let now = Self.date(2026, 6, 10, 14) // Wednesday 14:00
        let start = Self.date(2026, 6, 10, 9)
        let work = ActivityRecord(
            id: "w1",
            deviceID: "mac",
            deviceName: "Mac",
            deviceKind: .mac,
            bundleID: "com.apple.dt.Xcode",
            appName: "Xcode",
            categoryID: DefaultCatalog.engineeringID,
            startDate: start,
            endDate: start.addingTimeInterval(90 * 60),
            source: .macAutomatic
        )
        let goals = FocusGoals.standard // 4h Mon-Fri
        let report = BriefReport(
            records: [work],
            categories: DefaultCatalog.categories,
            period: .today,
            goals: goals,
            now: now,
            calendar: Self.cal
        )
        let coach = DailyCoachSummary.evaluate(report: report, kpis: nil, goals: goals, now: now, calendar: Self.cal)

        #expect(coach.primaryInsights.contains { $0.id == "next-block-lift" })
        let lift = coach.primaryInsights.first { $0.id == "next-block-lift" }
        #expect(lift?.badge?.hasPrefix("+") == true)
        #expect(!coach.previewParagraph.isEmpty)
        #expect(coach.previewParagraph.contains("4h"))
        #expect(coach.timestamp == now)
    }

    @Test("Inactive day shifts tone to rest day without nagging")
    func inactiveDayUsesRestDayFraming() {
        let sunday = Self.date(2026, 6, 14, 16) // Sunday
        let goals = FocusGoals.standard // Mon-Fri active
        let report = BriefReport(
            records: [],
            categories: DefaultCatalog.categories,
            period: .today,
            goals: goals,
            now: sunday,
            calendar: Self.cal
        )
        let coach = DailyCoachSummary.evaluate(report: report, kpis: nil, goals: goals, now: sunday, calendar: Self.cal)

        #expect(coach.statusTag == "Rest Day")
        #expect(coach.primaryInsights.isEmpty)
    }

    @Test("High distraction during work surfaces distraction culprit with openRules action")
    func highDistractionSurfacesActionableCulprit() {
        let now = Self.date(2026, 6, 10, 17)
        let s1 = Self.date(2026, 6, 10, 9)
        let work = ActivityRecord(
            id: "w1",
            deviceID: "mac",
            deviceName: "Mac",
            deviceKind: .mac,
            bundleID: "com.apple.dt.Xcode",
            appName: "Xcode",
            categoryID: DefaultCatalog.engineeringID,
            startDate: s1,
            endDate: s1.addingTimeInterval(3 * 3600),
            source: .macAutomatic
        )
        // Entertainment on iPhone overlapping Mac work -> distraction
        let d1 = ActivityRecord(
            id: "d1",
            deviceID: "iphone",
            deviceName: "iPhone",
            deviceKind: .iPhone,
            bundleID: "com.google.ios.youtube",
            appName: "YouTube",
            categoryID: DefaultCatalog.distractionID,
            startDate: s1.addingTimeInterval(1800),
            endDate: s1.addingTimeInterval(1800 + 40 * 60),
            source: .iosScreenTime
        )
        let goals = FocusGoals.standard
        let report = BriefReport(
            records: [work, d1],
            categories: DefaultCatalog.categories,
            period: .today,
            goals: goals,
            now: now,
            calendar: Self.cal
        )
        let coach = DailyCoachSummary.evaluate(report: report, kpis: nil, goals: goals, now: now, calendar: Self.cal)

        let lever = coach.primaryInsights.first { $0.id == "distraction-lever" }
        #expect(lever != nil)
        #expect(lever?.action == DailyCoachSummary.Action.openRules)
        #expect(lever?.tone == InsightTone.warning)
    }
}
