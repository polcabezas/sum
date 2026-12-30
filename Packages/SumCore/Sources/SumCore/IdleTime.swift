import Foundation

/// Time the Mac sat idle while a focus timer ran, and what to do with it when you're back (Toggl's idle prompt).
/// A session holds entries (see `RunningEntry`), so cutting idle time out never ends the session itself: only
/// `discard` does, and a locked session doesn't offer it.
public enum IdleChoice: String, CaseIterable, Sendable, Hashable {
    /// The entry ends where the idle time began, and the session with it.
    case discard
    /// The entry ends where the idle time began; the session goes on with a new entry on the same task and
    /// project from now. The idle time is left out, as a gap between the two.
    case discardAndContinue
    /// As `discardAndContinue`, but the idle time becomes an entry of its own with no task or project, to label
    /// later.
    case addAsNewEntry
    /// Nothing changes: the idle time stays in the entry.
    case keep

    /// The choices offered, the main one first. A locked session only ends early through Emergency Exit, so it
    /// offers none that would stop it.
    public static func offered(locked: Bool) -> [IdleChoice] {
        locked ? [.discardAndContinue, .addAsNewEntry, .keep] : allCases
    }

    /// The choices with no entry running: the time is only tracking's, so there is no entry to carry on.
    public static let withoutEntry: [IdleChoice] = [.discard, .addAsNewEntry, .keep]

    /// What this choice does to `entry`, idle since `idleSince`, decided at `now`. nil when it isn't offered
    /// (ending a locked session). Pieces shorter than `FocusEntry.minimumLength` are left out, as a stopped
    /// timer leaves them out.
    public func plan(
        for entry: RunningEntry,
        idleSince: Date,
        now: Date,
        locked: Bool,
        newID: String = UUID().uuidString,
        idleID: String = UUID().uuidString
    ) -> IdlePlan? {
        guard Self.offered(locked: locked).contains(self) else { return nil }
        let idle = min(max(idleSince, entry.start), now)
        var finished: [IdlePlan.Finished] = []
        func finish(_ entry: RunningEntry, at end: Date) {
            if end.timeIntervalSince(entry.start) >= FocusEntry.minimumLength {
                finished.append(IdlePlan.Finished(entry: entry, end: end))
            }
        }
        let next = RunningEntry(id: newID, start: now, taskName: entry.taskName, projectID: entry.projectID, learning: entry.learning)

        switch self {
        case .keep:
            return IdlePlan(finished: [], session: .unchanged)
        case .discard:
            finish(entry, at: idle)
            return IdlePlan(finished: finished, session: .stops(at: idle))
        case .discardAndContinue:
            finish(entry, at: idle)
            return IdlePlan(finished: finished, session: .continues(next))
        case .addAsNewEntry:
            finish(entry, at: idle)
            finish(RunningEntry(id: idleID, start: idle), at: now)
            return IdlePlan(finished: finished, session: .continues(next))
        }
    }
}

/// The records an idle choice leaves, and what becomes of the session.
public struct IdlePlan: Hashable, Sendable {
    /// An entry that ends here, saved as a focus record.
    public struct Finished: Hashable, Sendable {
        public var entry: RunningEntry
        public var end: Date
    }

    public enum Session: Hashable, Sendable {
        /// The entry keeps running, idle time and all.
        case unchanged
        /// The session goes on with this entry (its end, blocking and lock as they were).
        case continues(RunningEntry)
        /// The session ends at this time.
        case stops(at: Date)
    }

    /// Saved in order, before the session changes.
    public var finished: [Finished]
    public var session: Session
}

public enum IdleTime {
    /// When the idle time worth asking about began: when you went idle, but never before the running entry
    /// started (a scheduled block, or a task switched by a shortcut, while you were away). nil when that leaves
    /// less than `threshold`.
    public static func start(idleSince: Date, entryStart: Date, now: Date, threshold: TimeInterval) -> Date? {
        let start = max(idleSince, entryStart)
        return now.timeIntervalSince(start) >= threshold ? start : nil
    }

    /// What to ask when you're back.
    public struct Question: Hashable, Sendable {
        /// When the time asked about began and ended.
        public var since: Date
        public var until: Date
        /// About the running entry too; otherwise only about what was tracked.
        public var isAboutEntry: Bool
    }

    /// The question for an absence, with or without an entry running (`entryStart`). An entry that began while you
    /// were away, too recently to ask about, leaves the time before it. nil when there is less than `threshold`.
    public static func question(idleSince: Date, entryStart: Date?, now: Date, threshold: TimeInterval) -> Question? {
        if let entryStart, let start = start(idleSince: idleSince, entryStart: entryStart, now: now, threshold: threshold) {
            return Question(since: start, until: now, isAboutEntry: true)
        }
        let until = min(now, entryStart.map { max($0, idleSince) } ?? now)
        return until.timeIntervalSince(idleSince) >= threshold ? Question(since: idleSince, until: until, isAboutEntry: false) : nil
    }
}
