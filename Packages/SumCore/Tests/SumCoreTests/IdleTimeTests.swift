import Foundation
import Testing
@testable import SumCore

@Suite("Idle time")
struct IdleTimeTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { base.addingTimeInterval(minutes * 60) }

    /// Started at 0 on "Marketing plan" in p1, idle from 40, back at 100.
    private var entry: RunningEntry { RunningEntry(id: "a", start: at(0), taskName: "Marketing plan", projectID: "p1") }

    private func plan(_ choice: IdleChoice, idleSince: Double = 40, now: Double = 100, locked: Bool = false, entry: RunningEntry? = nil) -> IdlePlan? {
        choice.plan(for: entry ?? self.entry, idleSince: at(idleSince), now: at(now), locked: locked, newID: "next", idleID: "idle")
    }

    @Test("Keep changes nothing")
    func keep() {
        #expect(plan(.keep) == IdlePlan(finished: [], session: .unchanged))
        #expect(plan(.keep, locked: true) == IdlePlan(finished: [], session: .unchanged))
    }

    @Test("Discard ends the entry, and the session, where the idle time began")
    func discard() {
        #expect(plan(.discard) == IdlePlan(finished: [.init(entry: entry, end: at(40))], session: .stops(at: at(40))))
    }

    @Test("Discard and continue cuts the idle time out: the entry ends at the idle start, the same work goes on from now")
    func discardAndContinue() {
        let next = RunningEntry(id: "next", start: at(100), taskName: "Marketing plan", projectID: "p1")
        #expect(plan(.discardAndContinue) == IdlePlan(finished: [.init(entry: entry, end: at(40))], session: .continues(next)))
    }

    @Test("Add as new entry logs the idle time unlabelled between the entry and the same work from now")
    func addAsNewEntry() {
        guard let plan = plan(.addAsNewEntry) else {
            Issue.record("Expected a plan")
            return
        }
        #expect(plan.finished.count == 2)
        #expect(plan.finished.first == .init(entry: entry, end: at(40)))
        let idle = plan.finished.last
        #expect(idle?.entry == RunningEntry(id: "idle", start: at(40)))
        #expect(idle?.entry.isLabelled == false)
        #expect(idle?.end == at(100))
        #expect(plan.session == .continues(RunningEntry(id: "next", start: at(100), taskName: "Marketing plan", projectID: "p1")))
        // Back to back: nothing overlaps and nothing is lost.
        #expect(plan.finished[0].end == plan.finished[1].entry.start)
        #expect(plan.finished[1].end == at(100))
    }

    @Test("A locked session offers nothing that ends it early, and refuses Discard")
    func locked() {
        #expect(IdleChoice.offered(locked: false) == [.discard, .discardAndContinue, .addAsNewEntry, .keep])
        #expect(IdleChoice.offered(locked: true) == [.discardAndContinue, .addAsNewEntry, .keep])
        #expect(plan(.discard, locked: true) == nil)
        for choice in IdleChoice.offered(locked: true) {
            guard let plan = plan(choice, locked: true) else {
                Issue.record("\(choice) should be offered while locked")
                continue
            }
            if case .stops = plan.session { Issue.record("\(choice) stops a locked session") }
        }
    }

    @Test("Idle time never starts before the entry: an entry begun while away is all idle")
    func entryStartedWhileIdle() {
        let late = RunningEntry(id: "b", start: at(60), taskName: nil, projectID: nil)
        // Nothing before the idle time is long enough to keep.
        #expect(plan(.discard, entry: late) == IdlePlan(finished: [], session: .stops(at: at(60))))
        let added = plan(.addAsNewEntry, entry: late)
        #expect(added?.finished == [.init(entry: RunningEntry(id: "idle", start: at(60)), end: at(100))])
    }

    @Test("Slivers under the minimum length are left out, as a stopped timer leaves them")
    func slivers() {
        let justStarted = RunningEntry(id: "c", start: at(40).addingTimeInterval(-10), taskName: "Write", projectID: nil)
        #expect(plan(.discardAndContinue, entry: justStarted)?.finished == [])
        // Decided seconds after going idle: no idle entry worth saving.
        let quick = IdleChoice.addAsNewEntry.plan(for: entry, idleSince: at(40), now: at(40).addingTimeInterval(5), locked: false)
        #expect(quick?.finished.count == 1)
    }

    @Test("Only idle time of at least the threshold is asked about, counted from the entry's start at the earliest")
    func askableStart() {
        let threshold: TimeInterval = 5 * 60
        #expect(IdleTime.start(idleSince: at(40), entryStart: at(0), now: at(100), threshold: threshold) == at(40))
        #expect(IdleTime.start(idleSince: at(40), entryStart: at(60), now: at(100), threshold: threshold) == at(60))
        #expect(IdleTime.start(idleSince: at(40), entryStart: at(97), now: at(100), threshold: threshold) == nil)
        #expect(IdleTime.start(idleSince: at(96), entryStart: at(0), now: at(100), threshold: threshold) == nil)
        #expect(IdleTime.start(idleSince: at(95), entryStart: at(0), now: at(100), threshold: threshold) == at(95))
    }

    @Test("Time away is asked about with or without an entry")
    func question() {
        func ask(_ since: Double, entry: Double?, now: Double = 100) -> IdleTime.Question? {
            IdleTime.question(idleSince: at(since), entryStart: entry.map(at), now: at(now), threshold: 5 * 60)
        }
        #expect(ask(40, entry: nil) == .init(since: at(40), until: at(100), isAboutEntry: false))
        #expect(ask(40, entry: 0) == .init(since: at(40), until: at(100), isAboutEntry: true))
        #expect(ask(40, entry: 60) == .init(since: at(60), until: at(100), isAboutEntry: true))
        // The entry began just before you came back: the time before it is still asked about.
        #expect(ask(40, entry: 98) == .init(since: at(40), until: at(98), isAboutEntry: false))
        #expect(ask(96, entry: nil) == nil)
        #expect(ask(96, entry: 98) == nil)
        #expect(IdleChoice.withoutEntry == [.discard, .addAsNewEntry, .keep])
    }
}
