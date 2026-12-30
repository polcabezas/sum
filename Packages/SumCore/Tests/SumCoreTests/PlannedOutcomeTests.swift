import Foundation
import Testing
@testable import SumCore

struct PlannedOutcomeTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
    private func span(_ a: Double, _ b: Double) -> DateInterval { DateInterval(start: at(a), end: at(b)) }
    private var plan: DateInterval { span(0, 120) }

    @Test func doneWhenMostOfThePlanRan() {
        let outcome = PlannedOutcome.evaluate(planned: plan, entries: [span(12, 120)], now: at(130))
        #expect(outcome.status == .done)
        #expect(outcome.summary == "1h 48m of 2h · started 12m late")
        #expect(outcome.googleTitle("Writing") == "✓ Writing")
    }

    @Test func overlapsCountOnce() {
        // Two entries covering the same hour (two Macs before the shared timer) are one hour.
        let outcome = PlannedOutcome.evaluate(planned: plan, entries: [span(0, 60), span(0, 60)], now: at(130))
        #expect(outcome.covered == 3600)
        #expect(outcome.status == .partial)
        #expect(outcome.googleTitle("Writing") == "◐ Writing · 1h of 2h")
    }

    @Test func emergencyExitEndsItEarly() {
        let outcome = PlannedOutcome.evaluate(planned: plan, entries: [span(0, 40)], exitedEarly: true, now: at(130))
        #expect(outcome.status == .endedEarly)
        #expect(outcome.summary == "40m of 2h · ended 1h 20m early")
    }

    @Test func missedWithLittleOrNothing() {
        #expect(PlannedOutcome.evaluate(planned: plan, entries: [], now: at(130)).status == .missed)
        #expect(PlannedOutcome.evaluate(planned: plan, entries: [span(0, 5)], now: at(130)).status == .missed)
        #expect(PlannedOutcome.evaluate(planned: plan, entries: [], now: at(130)).googleTitle("Writing") == "✗ Writing (missed)")
    }

    @Test func upcomingAndRunning() {
        #expect(PlannedOutcome.evaluate(planned: plan, entries: [], now: at(-5)).status == .upcoming)
        #expect(PlannedOutcome.evaluate(planned: plan, entries: [span(0, 30)], now: at(30)).status == .running)
    }

    @Test func timeOutsideThePlanShowsButDoesntCount() {
        let outcome = PlannedOutcome.evaluate(planned: plan, entries: [span(-10, 135)], now: at(140))
        #expect(outcome.covered == 7200)
        #expect(outcome.summary == "2h of 2h · started 10m early · ran 15m over")
    }

    @Test func nearbyEntriesWithinFiveMinutes() {
        #expect(PlannedOutcome.isNearby(span(-30, -4), to: plan))
        #expect(!PlannedOutcome.isNearby(span(-30, -6), to: plan))
        #expect(PlannedOutcome.isNearby(span(124, 150), to: plan))
        #expect(!PlannedOutcome.isNearby(span(126, 150), to: plan))
    }

    @Test func markedWriteKeepsThePlanAndSaysWhatRan() {
        let session = PlannedSession(id: "p", taskName: "Writing", start: plan.start, end: plan.end)
        let utc = TimeZone(identifier: "UTC")!
        let base = GoogleEventWrite.make(for: session, title: "Writing", timeZone: utc)
        let missed = base.marked(PlannedOutcome.evaluate(planned: plan, entries: [], now: at(130)), title: "Writing", timeZone: utc)
        #expect(missed.summary == "✗ Writing (missed)")
        #expect(missed.transparency == "transparent")
        #expect(missed.start == base.start && missed.end == base.end)
        let done = base.marked(PlannedOutcome.evaluate(planned: plan, entries: [span(0, 120)], now: at(130)), title: "Writing", timeZone: utc)
        #expect(done.description?.hasPrefix("Done: 2h of 2h\nRan ") == true)
        #expect(done.transparency == "opaque")
    }

    @Test func entryEventsAreMarkedAndKeyed() {
        let write = GoogleEventWrite.entry(id: "focus-abc", title: "Reading", interval: span(0, 30), projectName: "Thesis")
        #expect(write.extendedProperties.private?[SumEventMarker.entry] == "1")
        #expect(GoogleEventID.forEntry("focus-abc").hasPrefix("e"))
        #expect(GoogleEventID.plannedID(fromEventID: GoogleEventID.forEntry("focus-abc")) == nil)
    }

    @Test func sumCalendarIsKnownByItsDescription() {
        var entry = GoogleCalendarEntry(id: "x@group.calendar.google.com", summary: "Renamed")
        #expect(!entry.isSumCalendar)
        entry.description = SumCalendar.marker
        #expect(entry.isSumCalendar)
        #expect(GoogleOAuthConfig.scopes.contains(SumCalendar.scope))
        #expect(!GoogleOAuthConfig.scopes.contains("https://www.googleapis.com/auth/calendar.events"))
    }
}

struct PlannedOutcomeEntriesTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    private func record(_ id: String, _ a: Double, _ b: Double, task: String? = nil, project: String? = nil) -> ActivityRecord {
        var r = RunningEntry(id: id, start: at(a), taskName: task, projectID: project)
            .record(endingAt: at(b), deviceID: "d", deviceName: "Mac", deviceKind: .mac, categoryID: "c")
        r.projectID = project
        return r
    }

    @Test func linkedAttachedAndNearbyEntriesCount() {
        var session = PlannedSession(id: "p", taskName: "Writing", projectID: "thesis", start: at(0), end: at(120))
        session.attached = ["once|focus-manual"]
        let occurrence = session.occurrences(in: DateInterval(start: at(-60), end: at(240)))[0]
        let records = [
            record(occurrence.entryID, 10, 60),                    // the shared timer's entry
            record("manual", 60, 80),                              // attached by hand
            record("after", 80, 118, task: "x", project: "thesis"), // same project, right after
            record("other", 0, 120, project: "else"),              // other work: doesn't count
        ]
        let outcome = PlannedOutcome.of(occurrence, records: records, now: at(130))
        #expect(outcome.covered == 108 * 60)
        #expect(outcome.status == .done)
        #expect(outcome.startOffset == 600)
    }

    @Test func anotherPlansEntryDoesntCount() {
        let session = PlannedSession(id: "p", taskName: "Writing", start: at(0), end: at(60))
        let occurrence = session.occurrences(in: DateInterval(start: at(-60), end: at(240)))[0]
        let foreign = record(PlannedLink.entryID(plannedID: "q", key: "once"), 0, 60, task: "Writing")
        #expect(PlannedOutcome.of(occurrence, records: [foreign], now: at(70)).status == .missed)
    }
}
