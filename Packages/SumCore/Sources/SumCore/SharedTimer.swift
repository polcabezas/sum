import Foundation

/// The one running timer, shared by every device through the hub (`GET`/`PUT /v1/timer`), Toggl style: start it on
/// one device and every open device shows it; stop it on any and it stops on all. The hub only stores it and
/// numbers each change (`SharedTimerEnvelope.version`); every rule lives here.
///
/// The device that ends an entry saves it; the others save the same record when they see it end (same ID, so one
/// entry), which covers a device that went offline in between.
///
/// Blocking is kept apart from the timer: the timer records what you do and can always be stopped, while a
/// commitment (`FocusCommitment`) holds blocking on until its end whatever happens to the timer.
public struct SharedTimer: Codable, Sendable, Hashable {
    /// The session (the timer from start to stop), or nil when nothing runs.
    public var sessionID: String?
    public var startDate: Date?
    /// Its own end, from a length or Until time; nil while it runs until stopped.
    public var endDate: Date?
    public var blocksApps: Bool
    /// The entry it is on now.
    public var entry: RunningEntry?
    /// Planned sessions and locked timers in progress, running or not: blocking holds until each one's end.
    public var commitments: [FocusCommitment]
    /// The last stop, or the last entry that ended before the next one began (idle time cut out): which session and
    /// entry, and when. A device that missed it saves the entry from this.
    public var lastStop: Stop?
    /// Planned occurrences ended by Emergency Exit: no device starts them again before they are over.
    public var exitedOccurrences: [String]
    /// When and where it last changed.
    public var updatedAt: Date
    public var updatedBy: String
    /// The device that started the session, for its entries' "Tracked on".
    public var deviceID: String?
    public var deviceName: String?
    /// What the timer's own blocking lets through: the apps its first entry used for learning. Only while the running
    /// entry still uses them (`openApps`).
    public var allowed: [String]?
    /// Whether the current owning device is actively in front of the user or has gone away (slept, locked, shut down).
    public enum OwnerState: String, Codable, Sendable, Hashable {
        case active
        case away
    }
    public var ownerState: OwnerState?
    /// Last confirmed real work activity on the owning device (e.g., stamped before sleep/shutdown or on handoff).
    public var ownerLastActiveAt: Date?
    /// Last time the user explicitly confirmed "still working / keep running" on a stale/overnight check.
    public var confirmedAt: Date?

    public struct Stop: Codable, Sendable, Hashable {
        public var sessionID: String
        public var entry: RunningEntry?
        public var at: Date
        public var byEmergencyExit: Bool

        public init(sessionID: String, entry: RunningEntry?, at: Date, byEmergencyExit: Bool = false) {
            self.sessionID = sessionID
            self.entry = entry
            self.at = at
            self.byEmergencyExit = byEmergencyExit
        }
    }

    public init(
        sessionID: String? = nil,
        startDate: Date? = nil,
        endDate: Date? = nil,
        blocksApps: Bool = true,
        entry: RunningEntry? = nil,
        commitments: [FocusCommitment] = [],
        lastStop: Stop? = nil,
        exitedOccurrences: [String] = [],
        updatedAt: Date,
        updatedBy: String,
        deviceID: String? = nil,
        deviceName: String? = nil,
        allowed: [String]? = nil,
        ownerState: OwnerState? = nil,
        ownerLastActiveAt: Date? = nil,
        confirmedAt: Date? = nil
    ) {
        self.allowed = allowed
        self.ownerState = ownerState
        self.ownerLastActiveAt = ownerLastActiveAt
        self.confirmedAt = confirmedAt
        self.sessionID = sessionID
        self.startDate = startDate
        self.endDate = endDate
        self.blocksApps = blocksApps
        self.entry = entry
        self.commitments = commitments
        self.lastStop = lastStop
        self.exitedOccurrences = exitedOccurrences
        self.updatedAt = updatedAt
        self.updatedBy = updatedBy
        self.deviceID = deviceID
        self.deviceName = deviceName
    }

    public var isRunning: Bool { sessionID != nil && startDate != nil }

    /// When `entry`, still running in `session` on a device that missed what happened, really ended. nil when this
    /// doesn't say (more than one timer ran since): then the end is a guess, and any copy that knows better wins.
    public func knownEnd(of entry: RunningEntry, in session: String) -> Date? {
        if let lastStop, lastStop.sessionID == session, lastStop.entry.map({ $0.id == entry.id }) ?? (sessionID != session) {
            return lastStop.at
        }
        // Switched to another task without a gap.
        return sessionID == session ? self.entry?.start : nil
    }

    /// The planned occurrence in progress at `date`, if any.
    public func plannedOccurrence(at date: Date) -> String? {
        commitments.first { $0.occurrenceID != nil && $0.isActive(at: date) }?.occurrenceID
    }

    /// The same state, ignoring who wrote it and when: a change worth sending or applying.
    public func sameState(as other: SharedTimer) -> Bool {
        var a = self, b = other
        a.updatedAt = .distantPast; b.updatedAt = .distantPast
        a.updatedBy = ""; b.updatedBy = ""
        return a == b
    }

    /// Records an Emergency Exit of `occurrence`. Only the last 20 are kept: theirs are long over by then.
    public mutating func addExit(_ occurrence: String) {
        guard !exitedOccurrences.contains(occurrence) else { return }
        exitedOccurrences = Array((exitedOccurrences + [occurrence]).suffix(20))
    }

    /// Two devices changed the timer at once (or one was offline): which one stands. The hub's copy wins when it
    /// ended this planned occurrence by Emergency Exit, or already has the same planned occurrence in progress (the
    /// device joins it); otherwise the newer change wins.
    public static func local(_ local: SharedTimer, winsOver remote: SharedTimer) -> Bool {
        let now = max(local.updatedAt, remote.updatedAt)
        if let occurrence = local.plannedOccurrence(at: now) {
            if remote.exitedOccurrences.contains(occurrence) { return false }
            if remote.plannedOccurrence(at: now) == occurrence { return false }
        }
        return local.updatedAt > remote.updatedAt
    }
}

extension SharedTimer {
    private enum Keys: String, CodingKey {
        case sessionID, startDate, endDate, blocksApps, entry, commitments, lastStop, exitedOccurrences
        case updatedAt, updatedBy, deviceID, deviceName, allowed
        case ownerState, ownerLastActiveAt, confirmedAt
    }

    /// Copies written before commitments existed still read.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(
            sessionID: try c.decodeIfPresent(String.self, forKey: .sessionID),
            startDate: try c.decodeIfPresent(Date.self, forKey: .startDate),
            endDate: try c.decodeIfPresent(Date.self, forKey: .endDate),
            blocksApps: try c.decodeIfPresent(Bool.self, forKey: .blocksApps) ?? true,
            entry: try c.decodeIfPresent(RunningEntry.self, forKey: .entry),
            commitments: try c.decodeIfPresent([FocusCommitment].self, forKey: .commitments) ?? [],
            lastStop: try c.decodeIfPresent(Stop.self, forKey: .lastStop),
            exitedOccurrences: try c.decodeIfPresent([String].self, forKey: .exitedOccurrences) ?? [],
            updatedAt: try c.decode(Date.self, forKey: .updatedAt),
            updatedBy: try c.decode(String.self, forKey: .updatedBy),
            deviceID: try c.decodeIfPresent(String.self, forKey: .deviceID),
            deviceName: try c.decodeIfPresent(String.self, forKey: .deviceName),
            allowed: try c.decodeIfPresent([String].self, forKey: .allowed),
            ownerState: try c.decodeIfPresent(OwnerState.self, forKey: .ownerState),
            ownerLastActiveAt: try c.decodeIfPresent(Date.self, forKey: .ownerLastActiveAt),
            confirmedAt: try c.decodeIfPresent(Date.self, forKey: .confirmedAt)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encodeIfPresent(sessionID, forKey: .sessionID)
        try c.encodeIfPresent(startDate, forKey: .startDate)
        try c.encodeIfPresent(endDate, forKey: .endDate)
        try c.encode(blocksApps, forKey: .blocksApps)
        try c.encodeIfPresent(entry, forKey: .entry)
        try c.encode(commitments, forKey: .commitments)
        try c.encodeIfPresent(lastStop, forKey: .lastStop)
        try c.encode(exitedOccurrences, forKey: .exitedOccurrences)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(updatedBy, forKey: .updatedBy)
        try c.encodeIfPresent(deviceID, forKey: .deviceID)
        try c.encodeIfPresent(deviceName, forKey: .deviceName)
        try c.encodeIfPresent(allowed, forKey: .allowed)
        try c.encodeIfPresent(ownerState, forKey: .ownerState)
        try c.encodeIfPresent(ownerLastActiveAt, forKey: .ownerLastActiveAt)
        try c.encodeIfPresent(confirmedAt, forKey: .confirmedAt)
    }
}

/// A stretch of time you committed to: a planned session from the Calendar, or a timer started with blocking on
/// for a set time ("Lock until…"). The timer and its entries stay free (stop, switch, edit at any moment); while a
/// commitment that blocks is in progress, apps and sites stay blocked until its end, and only Emergency Exit ends it
/// sooner. It can't be shortened, moved or have blocking turned off while it runs; it can only get stricter.
public struct FocusCommitment: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// A planned session from the Calendar.
        case planned
        /// A timer started for a set time with blocking on.
        case lockedTimer
    }

    public var id: String
    public var kind: Kind
    public var start: Date
    public var end: Date
    public var blocksApps: Bool
    /// What it is for, as the timer bar and the menu show it.
    public var taskName: String?
    public var projectID: String?
    /// A planned session's occurrence ("<session>@<occurrence>") and the entry ID it tracks under.
    public var occurrenceID: String?
    public var entryID: String?
    /// The apps it lets through while the running entry uses them for learning, chosen before it began.
    public var allowed: [String]?

    public init(
        id: String, kind: Kind, start: Date, end: Date, blocksApps: Bool,
        taskName: String? = nil, projectID: String? = nil, occurrenceID: String? = nil, entryID: String? = nil,
        allowed: [String]? = nil
    ) {
        self.allowed = allowed
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.blocksApps = blocksApps
        self.taskName = taskName
        self.projectID = projectID
        self.occurrenceID = occurrenceID
        self.entryID = entryID
    }

    public func isActive(at date: Date) -> Bool { start <= date && date < end }

    /// Whether it holds blocking on at `date`.
    public func locks(at date: Date) -> Bool { blocksApps && isActive(at: date) }

    /// The keys of the apps blocking lets through: those the running entry uses for learning and every block in
    /// progress allowed before it began (`blocks`, one list each). Adding one later labels it but doesn't open it.
    public static func openApps(for learning: [String]?, in blocks: [[String]?]) -> Set<String> {
        blocks.reduce(LearningApps.keys(learning)) { $0.intersection(LearningApps.keys($1)) }
    }

    /// The entry ID for tracking it again after its entry was stopped: linked to the same occurrence
    /// (`PlannedLink.parse` reads the extra part as it reads a device), different each time.
    public func resumedEntryID(at date: Date) -> String? {
        entryID.map { "\($0).r\(Int(date.timeIntervalSince1970))" }
    }

    /// The commitments still in progress at `date`, merged: the same one (same ID) keeps its latest end, since a
    /// commitment can only get stricter.
    public static func merged(_ lists: [FocusCommitment]..., at date: Date) -> [FocusCommitment] {
        var byID: [String: FocusCommitment] = [:]
        for item in lists.joined() where item.end > date {
            if let known = byID[item.id] {
                var stricter = known
                stricter.end = max(known.end, item.end)
                stricter.blocksApps = known.blocksApps || item.blocksApps
                if known.allowed != item.allowed {
                    let both = LearningApps.keys(item.allowed)
                    stricter.allowed = LearningApps.clean(known.allowed?.filter { name in LearningApps.key(name).map(both.contains) ?? false })
                }
                byID[item.id] = stricter
            } else {
                byID[item.id] = item
            }
        }
        return byID.values.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }
}

/// What the hub holds and returns: the timer and its change number (0 before the first).
public struct SharedTimerEnvelope: Codable, Sendable, Hashable {
    public var version: Int
    public var timer: SharedTimer?

    public init(version: Int, timer: SharedTimer?) {
        self.version = version
        self.timer = timer
    }
}

/// A change sent to the hub: applied only if the hub is still at `base`, unless `force`.
public struct SharedTimerUpdate: Codable, Sendable, Hashable {
    public var base: Int
    public var force: Bool
    public var timer: SharedTimer

    public init(base: Int, force: Bool = false, timer: SharedTimer) {
        self.base = base
        self.force = force
        self.timer = timer
    }
}

public enum SharedTimerCoding {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.timeIntervalSince1970)
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            Date(timeIntervalSince1970: try decoder.singleValueContainer().decode(Double.self))
        }
        return decoder
    }
}
