import Foundation
import Testing
@testable import SumCore

struct PlannedSessionsTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Madrid")!
        c.firstWeekday = 2
        return c
    }

    /// 14 December 2026 (a Monday) plus `days`, at the given time.
    private func day(_ days: Int = 0, _ hour: Int, _ minute: Int = 0) -> Date {
        let monday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: hour, minute: minute))!
        return calendar.date(byAdding: .day, value: days, to: monday)!
    }

    private func week(from days: Int = 0) -> DateInterval {
        DateInterval(start: day(days, 0), end: day(days + 7, 0))
    }

    // MARK: Occurrences

    @Test func oneOffHasOneOccurrenceWhereverItFalls() {
        let session = PlannedSession(id: "a", start: day(0, 10), end: day(0, 12))
        let occurrences = session.occurrences(in: week(), calendar: calendar)
        #expect(occurrences.count == 1)
        #expect(occurrences.first?.key == PlannedSession.onceKey)
        #expect(occurrences.first?.interval == DateInterval(start: day(0, 10), end: day(0, 12)))
        #expect(session.occurrences(in: week(from: 7), calendar: calendar).isEmpty)
    }

    @Test func dailyWeekdaysAndWeeklyRepeat() {
        let daily = PlannedSession(id: "d", start: day(0, 9), end: day(0, 10), repeats: .daily)
        #expect(daily.occurrences(in: week(), calendar: calendar).count == 7)
        let weekdays = PlannedSession(id: "w", start: day(0, 9), end: day(0, 10), repeats: .weekdays)
        let keys = weekdays.occurrences(in: week(), calendar: calendar).map(\.key)
        #expect(keys == ["20261214", "20261215", "20261216", "20261217", "20261218"])
        let weekly = PlannedSession(id: "k", start: day(2, 9), end: day(2, 10), repeats: .weekly)
        #expect(weekly.occurrences(in: week(from: 7), calendar: calendar).map(\.start) == [day(9, 9)])
        // Far ahead it still lands on the right day, without walking every day from the start.
        let farWeek = week(from: 7 * 52)
        #expect(weekly.occurrences(in: farWeek, calendar: calendar).first?.start == day(2 + 7 * 52, 9))
    }

    @Test func seriesStopsAtItsLastDayAndSkipsOccurrences() {
        var series = PlannedSession(id: "s", start: day(0, 9), end: day(0, 10), repeats: .daily, repeatUntil: day(3, 0))
        #expect(series.occurrences(in: week(), calendar: calendar).count == 4)
        series.skipped = ["20261215"]
        #expect(series.occurrences(in: week(), calendar: calendar).map(\.key) == ["20261214", "20261216", "20261217"])
        #expect(series.occurrence(key: "20261216", calendar: calendar)?.start == day(2, 9))
        #expect(series.occurrence(key: "20261215", calendar: calendar) == nil)
    }

    @Test func seriesKeepsItsClockTimeAcrossDaylightSaving() {
        // 28 March 2027 is the spring change in Madrid.
        let start = calendar.date(from: DateComponents(year: 2027, month: 3, day: 26, hour: 9))!
        let series = PlannedSession(id: "dst", start: start, end: start.addingTimeInterval(3600), repeats: .daily)
        let range = DateInterval(start: start, duration: 4 * 86_400)
        let hours = series.occurrences(in: range, calendar: calendar).map { calendar.component(.hour, from: $0.start) }
        #expect(hours.allSatisfy { $0 == 9 })
    }

    @Test func occurrenceRunningOverMidnightCountsForTheNextDay() {
        let late = PlannedSession(id: "n", start: day(0, 23), end: day(1, 1), repeats: .daily)
        let tuesday = DateInterval(start: day(1, 0), end: day(2, 0))
        #expect(late.occurrences(in: tuesday, calendar: calendar).map(\.key) == ["20261214", "20261215"])
    }

    @Test func deletedSessionsHaveNoOccurrences() {
        let gone = PlannedSession(id: "x", start: day(0, 10), end: day(0, 11), isDeleted: true)
        #expect(gone.occurrences(in: week(), calendar: calendar).isEmpty)
    }

    // MARK: Lock rules

    @Test func phaseFollowsTheClock() {
        let occurrence = PlannedSession(id: "p", start: day(0, 10), end: day(0, 11)).occurrences(in: week(), calendar: calendar)[0]
        #expect(occurrence.phase(at: day(0, 9)) == .upcoming)
        #expect(occurrence.phase(at: day(0, 10)) == .running)
        #expect(occurrence.phase(at: day(0, 11)) == .ended)
    }

    @Test func frozenWhileRunningEditableBeforeEntryAfter() {
        let session = PlannedSession(id: "l", start: day(0, 10), end: day(0, 11))
        #expect(PlannedRules.canEdit(session, at: day(0, 9), calendar: calendar))
        #expect(PlannedRules.canDelete(session, at: day(0, 9), calendar: calendar))
        // Running: nothing changes it, nothing deletes it.
        #expect(!PlannedRules.canEdit(session, at: day(0, 10, 30), calendar: calendar))
        #expect(!PlannedRules.canDelete(session, at: day(0, 10, 30), calendar: calendar))
        // Over: the entry is what changes; the plan itself may be cleared away.
        #expect(!PlannedRules.canEdit(session, at: day(0, 12), calendar: calendar))
        #expect(PlannedRules.canDelete(session, at: day(0, 12), calendar: calendar))
    }

    @Test func seriesIsFrozenOnlyWhileAnOccurrenceRuns() {
        let series = PlannedSession(id: "r", start: day(0, 10), end: day(0, 11), repeats: .daily)
        #expect(PlannedRules.canEdit(series, at: day(2, 9), calendar: calendar))
        #expect(!PlannedRules.canEdit(series, at: day(2, 10, 15), calendar: calendar))
        #expect(PlannedRules.runningOccurrence(of: series, at: day(2, 10, 15), calendar: calendar)?.key == "20261216")
    }

    @Test func placingClampsToNowAndRefusesOverlaps() {
        let now = day(0, 10, 7)
        let other = PlannedSession(id: "o", start: day(0, 14), end: day(0, 15))
        // Dragged to start before now: it starts at the next minute.
        let started = PlannedRules.place(DateInterval(start: day(0, 9), end: day(0, 11)), for: nil, among: [other], now: now, calendar: calendar)
        #expect(started == .success(DateInterval(start: day(0, 10, 8), end: day(0, 11))))
        #expect(PlannedRules.place(DateInterval(start: day(0, 8), end: day(0, 9)), for: nil, among: [], now: now, calendar: calendar) == .failure(.inPast))
        #expect(PlannedRules.place(DateInterval(start: day(0, 12), end: day(0, 12, 3)), for: nil, among: [], now: now, calendar: calendar) == .failure(.tooShort))
        #expect(PlannedRules.place(DateInterval(start: day(0, 13, 30), end: day(0, 14, 30)), for: nil, among: [other], now: now, calendar: calendar) == .failure(.overlaps("o")))
        // Touching ends is fine.
        #expect(PlannedRules.place(DateInterval(start: day(0, 13), end: day(0, 14)), for: nil, among: [other], now: now, calendar: calendar) == .success(DateInterval(start: day(0, 13), end: day(0, 14))))
        // Moving a session over its own old place is fine.
        #expect(PlannedRules.place(DateInterval(start: day(0, 14, 30), end: day(0, 15, 30)), for: "o", among: [other], now: now, calendar: calendar).isSuccess)
        // The session running now is in the way too.
        let busy = DateInterval(start: day(0, 9), end: day(0, 11))
        #expect(PlannedRules.place(DateInterval(start: day(0, 10, 30), end: day(0, 12)), for: nil, among: [], busy: busy, now: now, calendar: calendar) == .failure(.overlaps("running")))
    }

    @Test func aRunningSessionCantBePlacedAnywhere() {
        let running = PlannedSession(id: "run", start: day(0, 10), end: day(0, 11))
        let result = PlannedRules.place(DateInterval(start: day(0, 12), end: day(0, 13)), for: "run", among: [running], now: day(0, 10, 30), calendar: calendar)
        #expect(result == .failure(.locked))
    }

    @Test func aSeriesMayNotRunIntoAnotherSessionLaterOn() {
        let thursday = PlannedSession(id: "t", start: day(3, 9, 30), end: day(3, 10, 30))
        let result = PlannedRules.place(DateInterval(start: day(0, 9), end: day(0, 10)), for: nil, repeats: .daily, among: [thursday], now: day(0, 8), calendar: calendar)
        #expect(result == .failure(.overlaps("t")))
    }

    @Test func snapsToQuarterHours() {
        #expect(PlannedRules.snap(day(0, 10, 7), calendar: calendar) == day(0, 10, 0))
        #expect(PlannedRules.snap(day(0, 10, 8), calendar: calendar) == day(0, 10, 15))
    }

    // MARK: Running them

    @Test func activeAndNextChange() {
        let sessions = [
            PlannedSession(id: "a", start: day(0, 10), end: day(0, 11)),
            PlannedSession(id: "b", start: day(0, 13), end: day(0, 14), blocksApps: false),
        ]
        #expect(PlannedScheduling.active(sessions, at: day(0, 9), calendar: calendar) == nil)
        #expect(PlannedScheduling.active(sessions, at: day(0, 10, 30), calendar: calendar)?.session.id == "a")
        #expect(PlannedScheduling.nextChange(sessions, after: day(0, 9), calendar: calendar) == day(0, 10))
        #expect(PlannedScheduling.nextChange(sessions, after: day(0, 10, 30), calendar: calendar) == day(0, 11))
        #expect(PlannedScheduling.nextChange(sessions, after: day(0, 11), calendar: calendar) == day(0, 13))
        #expect(PlannedScheduling.blockingEnd(sessions, at: day(0, 10, 30), calendar: calendar) == day(0, 11))
        #expect(PlannedScheduling.blockingEnd(sessions, at: day(0, 13, 30), calendar: calendar) == nil)
    }

    // MARK: Entries

    @Test func entryIDsLeadBackToTheirSession() {
        let session = PlannedSession(id: "6F1C2A4E-1111-2222-3333-444455556666", start: day(0, 10), end: day(0, 11))
        let occurrence = session.occurrences(in: week(), calendar: calendar)[0]
        let id = occurrence.entryID
        #expect(id == "planned.6F1C2A4E-1111-2222-3333-444455556666.once")
        #expect(PlannedLink.parse(id)?.plannedID == session.id)
        #expect(PlannedLink.parse("focus-" + id)?.key == "once")
        #expect(PlannedLink.parse("focus-9C1B") == nil)
        let linked = PlannedLink.entryID(plannedID: "gcal-abc_20261214T090000Z", key: "once")
        #expect(PlannedLink.parse(linked)?.plannedID == "gcal-abc_20261214T090000Z")
        // Entries from before the shared timer carry a device part, one per Mac: they still link.
        #expect(PlannedLink.parse("focus-planned.\(session.id).once.ABCDEF12")?.plannedID == session.id)
    }

    // MARK: Sync

    @Test func newestEditWinsAndTombstonesTravel() {
        let base = PlannedSession(id: "m", taskName: "Write", start: day(0, 10), end: day(0, 11), updatedAt: day(-1, 9))
        var newer = base
        newer.taskName = "Write chapter 2"
        newer.updatedAt = day(-1, 10)
        var deleted = base
        deleted.isDeleted = true
        deleted.updatedAt = day(-1, 11)
        #expect(PlannedSession.changes(from: [newer], comparedTo: [base]) == [newer])
        #expect(PlannedSession.changes(from: [base], comparedTo: [newer]).isEmpty)
        #expect(PlannedSession.changes(from: [newer, deleted], comparedTo: [base]).first?.isDeleted == true)
        #expect(deleted.isExpiredTombstone(at: day(100, 0)))
        #expect(!deleted.isExpiredTombstone(at: day(10, 0)))
    }

    @Test func decodesWithFieldsMissing() throws {
        let json = #"{"id":"old","start":"2026-12-14T09:00:00Z","end":"2026-12-14T10:00:00Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let session = try decoder.decode(PlannedSession.self, from: Data(json.utf8))
        #expect(session.blocksApps)
        #expect(session.repeats == .never)
        #expect(session.origin == .sum)
        #expect(!session.isDeleted)
    }

    @Test func titleFallsBackToProjectThenFocusSession() {
        #expect(PlannedSession(taskName: "  Draft   intro ", start: day(0, 9), end: day(0, 10)).title() == "Draft intro")
        #expect(PlannedSession(projectID: "p1", start: day(0, 9), end: day(0, 10)).title(projectNames: ["p1": "Thesis"]) == "Thesis")
        #expect(PlannedSession(start: day(0, 9), end: day(0, 10)).title() == "Focus session")
    }
}

private extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}
