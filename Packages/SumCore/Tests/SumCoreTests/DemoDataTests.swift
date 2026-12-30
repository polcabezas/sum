import Foundation
import Testing
@testable import SumCore

struct DemoDataTests {
    @Test func runningTimerHasActiveEntryAndCommitment() {
        let now = Date(timeIntervalSince1970: 1_798_624_800)
        let timer = DemoData.runningTimer(referenceDate: now)
        #expect(timer.startDate < now)
        #expect(timer.endDate > now)
        #expect(timer.entry.taskName == "Design system typography audit")
        #expect(SampleDataGenerator.isSampleProject(timer.entry.projectID))
        #expect(timer.commitments.count == 1)
        #expect(timer.commitments[0].locks(at: now))
    }

    @Test func plannedSessionsAndGoogleEventsPopulateWeek() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 10))!
        let sessions = DemoData.plannedSessions(referenceDate: now, calendar: cal)
        #expect(sessions.count == 3)
        #expect(sessions.allSatisfy { SampleDataGenerator.isSampleProject($0.projectID) })

        let weekStart = cal.date(byAdding: .day, value: -3, to: cal.startOfDay(for: now))!
        let weekEnd = cal.date(byAdding: .day, value: 4, to: cal.startOfDay(for: now))!
        let events = DemoData.googleEvents(in: DateInterval(start: weekStart, end: weekEnd), calendar: cal)
        #expect(!events.isEmpty)
        #expect(events.allSatisfy { $0.event.summary != nil })
    }

    @Test func blockedAttemptsHasHistoryAndCleanGoals() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 10))!
        let log = DemoData.blockedAttempts(referenceDate: now, calendar: cal)
        #expect(!log.isEmpty)
        #expect(DemoData.goals.scoresFrom == nil)
    }
}
