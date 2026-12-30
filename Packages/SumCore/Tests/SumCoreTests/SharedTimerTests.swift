import Foundation
import Testing
@testable import SumCore

struct SharedTimerTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func running(_ occurrence: String?, at date: Date, by device: String = "a") -> SharedTimer {
        SharedTimer(
            sessionID: "s-\(device)", startDate: date, entry: RunningEntry(id: "e-\(device)", start: date),
            commitments: occurrence.map { [FocusCommitment(id: $0, kind: .planned, start: date.addingTimeInterval(-60), end: date.addingTimeInterval(3600), blocksApps: true, occurrenceID: $0)] } ?? [],
            updatedAt: date, updatedBy: device
        )
    }

    @Test func newerChangeWins() {
        let older = running(nil, at: t0)
        let newer = running(nil, at: t0.addingTimeInterval(5), by: "b")
        #expect(SharedTimer.local(newer, winsOver: older))
        #expect(!SharedTimer.local(older, winsOver: newer))
    }

    @Test func aMacThatWakesJoinsThePlannedSessionAlreadyRunning() {
        let hub = running("p@once", at: t0)
        let waking = running("p@once", at: t0.addingTimeInterval(600), by: "b")
        #expect(!SharedTimer.local(waking, winsOver: hub))
    }

    @Test func anEmergencyExitHoldsOnEveryDevice() {
        var hub = SharedTimer(updatedAt: t0, updatedBy: "a")
        hub.addExit("p@once")
        hub.lastStop = .init(sessionID: "s-a", entry: nil, at: t0, byEmergencyExit: true)
        let waking = running("p@once", at: t0.addingTimeInterval(600), by: "b")
        #expect(!SharedTimer.local(waking, winsOver: hub))
        // Another occurrence starts as usual.
        #expect(SharedTimer.local(running("p@20261215", at: t0.addingTimeInterval(600), by: "b"), winsOver: hub))
    }

    @Test func exitsKeepTheLastTwenty() {
        var timer = SharedTimer(updatedAt: t0, updatedBy: "a")
        for i in 0..<25 { timer.addExit("o\(i)") }
        timer.addExit("o24")
        #expect(timer.exitedOccurrences.count == 20)
        #expect(timer.exitedOccurrences.first == "o5")
    }

    @Test func sameStateIgnoresWhoAndWhen() {
        var a = running(nil, at: t0)
        var b = a
        b.updatedAt = t0.addingTimeInterval(9)
        b.updatedBy = "z"
        #expect(a.sameState(as: b))
        a.blocksApps.toggle()
        #expect(!a.sameState(as: b))
    }

    @Test func roundTripsThroughTheHubFormat() throws {
        let envelope = SharedTimerEnvelope(version: 7, timer: running("p@once", at: t0))
        let data = try SharedTimerCoding.encoder().encode(envelope)
        #expect(try SharedTimerCoding.decoder().decode(SharedTimerEnvelope.self, from: data) == envelope)
        let empty = try SharedTimerCoding.decoder().decode(SharedTimerEnvelope.self, from: Data(#"{"version":0,"timer":null}"#.utf8))
        #expect(empty.timer == nil)
    }

    @Test func copiesFromBeforeCommitmentsStillRead() throws {
        let old = #"{"version":3,"timer":{"blocksApps":true,"exitedOccurrences":[],"plannedUntil":1800003600,"updatedAt":1800000000,"updatedBy":"a"}}"#
        let envelope = try SharedTimerCoding.decoder().decode(SharedTimerEnvelope.self, from: Data(old.utf8))
        #expect(envelope.timer?.commitments == [])
    }

    @Test func aStoppedTimerKeepsItsCommitment() {
        var timer = running("p@once", at: t0)
        timer.sessionID = nil
        timer.startDate = nil
        timer.entry = nil
        #expect(!timer.isRunning)
        #expect(timer.plannedOccurrence(at: t0.addingTimeInterval(1800)) == "p@once")
        #expect(timer.plannedOccurrence(at: t0.addingTimeInterval(3600)) == nil)
    }

    @Test func commitmentsOnlyGetStricter() {
        let a = FocusCommitment(id: "x", kind: .lockedTimer, start: t0, end: t0.addingTimeInterval(3600), blocksApps: true)
        var shorter = a
        shorter.end = t0.addingTimeInterval(600)
        shorter.blocksApps = false
        let over = FocusCommitment(id: "y", kind: .lockedTimer, start: t0, end: t0.addingTimeInterval(60), blocksApps: true)
        let merged = FocusCommitment.merged([shorter], [a, over], at: t0.addingTimeInterval(120))
        #expect(merged == [a])
    }

    @Test func aResumedPlannedEntryStillLinks() {
        let entryID = PlannedLink.entryID(plannedID: "p", key: "once")
        let c = FocusCommitment(id: "p@once", kind: .planned, start: t0, end: t0.addingTimeInterval(3600), blocksApps: true, occurrenceID: "p@once", entryID: entryID)
        let resumed = c.resumedEntryID(at: t0.addingTimeInterval(900))!
        #expect(resumed != entryID)
        #expect(PlannedLink.parse(resumed)?.plannedID == "p")
        #expect(PlannedLink.parse("focus-" + resumed)?.key == "once")
    }

    /// 15 December 2026: the timer was stopped before lunch while the iPad slept; it woke to a new timer, and saved
    /// the old entry as if it had run until then.
    @Test func aDeviceThatMissedTheStopLearnsWhenItWas() {
        let noon = Date(timeIntervalSince1970: 1_800_000_000)
        let old = RunningEntry(id: "old", start: noon)
        var timer = running(nil, at: noon.addingTimeInterval(7200), by: "new")
        timer.lastStop = .init(sessionID: "s", entry: old, at: noon.addingTimeInterval(600))
        #expect(timer.knownEnd(of: old, in: "s") == noon.addingTimeInterval(600))
        // Discarded without a record: still the stop's time.
        timer.lastStop = .init(sessionID: "s", entry: nil, at: noon.addingTimeInterval(600))
        #expect(timer.knownEnd(of: old, in: "s") == noon.addingTimeInterval(600))
        // Another timer ran in between: nobody here knows.
        #expect(timer.knownEnd(of: old, in: "other") == nil)
        // The same timer went on after idle time was cut out: the entry ended where that began.
        timer.sessionID = "s"
        timer.lastStop = .init(sessionID: "s", entry: old, at: noon.addingTimeInterval(600))
        #expect(timer.knownEnd(of: old, in: "s") == noon.addingTimeInterval(600))
        // It only switched task: the entry ended where the next began.
        timer.lastStop = nil
        #expect(timer.knownEnd(of: old, in: "s") == noon.addingTimeInterval(7200))
    }
}
