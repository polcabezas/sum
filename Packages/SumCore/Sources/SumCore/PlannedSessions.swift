import Foundation

// Planned sessions: focus sessions put on the calendar ahead of time (the Calendar tab), with their task, project,
// Block choice and the Google calendar they live in. When one's start arrives a Mac starts it as a focus session;
// while it runs it is frozen (no stop, no edits, from anywhere); once it ends, the entry it left is edited like any
// other. Upcoming ones move, change and go freely.
//
// Sync with Google Calendar: each account has a calendar of sum.'s own, "sum.". Everything in it is a planned session
// (made in sum., or added there in Google); every other calendar is read-only context. "Plan a session here" on
// another calendar's event makes a session in "sum." that follows that event (`source`). See `CalendarSyncRule`.

/// A Google calendar: an account (its email, the same on every device) and one of its calendars.
public struct CalendarRef: Codable, Sendable, Hashable {
    public var accountID: String
    public var calendarID: String

    public init(accountID: String, calendarID: String) {
        self.accountID = accountID
        self.calendarID = calendarID
    }
}

/// How a planned session repeats. Edits apply to the whole series; one occurrence can be skipped.
public enum PlannedRepeat: String, Codable, Sendable, CaseIterable, Identifiable {
    case never, daily, weekdays, weekly

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .never: "Doesn't repeat"
        case .daily: "Every day"
        case .weekdays: "Every weekday"
        case .weekly: "Every week"
        }
    }
}

/// A Google event in another calendar that a session was planned from: the session follows its times while both
/// are still to come.
public struct LinkedEvent: Codable, Sendable, Hashable {
    public var calendar: CalendarRef
    public var eventID: String

    public init(calendar: CalendarRef, eventID: String) {
        self.calendar = calendar
        self.eventID = eventID
    }
}

public struct PlannedSession: Codable, Sendable, Hashable, Identifiable {
    /// Made in sum., or a Google event the user chose to track.
    public enum Origin: String, Codable, Sendable {
        case sum
        case googleEvent
    }

    public var id: String
    public var taskName: String?
    public var projectID: String?
    /// The first occurrence.
    public var start: Date
    public var end: Date
    /// Blocks the block list while it runs, as a normal session with Block on.
    public var blocksApps: Bool
    /// The Google calendar it is written to; nil keeps it in sum. only.
    public var calendar: CalendarRef?
    /// The Google event it is mirrored as: derived from `id` for sessions made in sum., the event's own for
    /// linked ones.
    public var googleEventID: String?
    public var repeats: PlannedRepeat
    /// The last day a series may start on (inclusive); nil repeats for ever.
    public var repeatUntil: Date?
    /// Occurrences taken out of a series, by `PlannedOccurrence.key`.
    public var skipped: Set<String>
    public var origin: Origin
    /// Deleted (or unlinked): kept as a tombstone so the deletion syncs; every reader skips it.
    public var isDeleted: Bool
    /// Deleted by unlinking: the Google event stays, as a plain event sum. no longer tracks.
    public var isUnlinked: Bool
    /// True only when explicitly deleted in sum., so GoogleCalendarService deletes the Google event too.
    /// Deletions pulled or pruned from Google leave this false so no device ever deletes live Google events.
    public var deleteInGoogle: Bool
    public var updatedAt: Date
    /// The event in another calendar it was planned from, if any.
    public var source: LinkedEvent?
    /// That event was deleted in Google: the session asks whether to stay.
    public var sourceGone: Bool
    /// Entries attached by hand to an occurrence ("Link an entry"), as "<occurrence key>|<entry record ID>".
    public var attached: Set<String>
    /// Apps/sites counted as Learning during this planned session (e.g. `["YouTube"]`).
    public var learning: [String]?

    public init(
        id: String = UUID().uuidString,
        taskName: String? = nil,
        projectID: String? = nil,
        start: Date,
        end: Date,
        blocksApps: Bool = true,
        calendar: CalendarRef? = nil,
        googleEventID: String? = nil,
        repeats: PlannedRepeat = .never,
        repeatUntil: Date? = nil,
        skipped: Set<String> = [],
        origin: Origin = .sum,
        isDeleted: Bool = false,
        isUnlinked: Bool = false,
        deleteInGoogle: Bool = false,
        updatedAt: Date = Date(),
        source: LinkedEvent? = nil,
        sourceGone: Bool = false,
        attached: Set<String> = [],
        learning: [String]? = nil
    ) {
        self.id = id
        self.taskName = FocusEntry.cleanTask(taskName)
        self.projectID = projectID
        self.start = start
        self.end = max(end, start)
        self.blocksApps = blocksApps
        self.calendar = calendar
        self.googleEventID = googleEventID
        self.repeats = repeats
        self.repeatUntil = repeatUntil
        self.skipped = skipped
        self.origin = origin
        self.isDeleted = isDeleted
        self.isUnlinked = isUnlinked
        self.deleteInGoogle = deleteInGoogle
        self.updatedAt = updatedAt
        self.source = source
        self.sourceGone = sourceGone
        self.attached = attached
        self.learning = LearningApps.clean(learning)
    }

    // Every field but the ID decodes when missing, so files from newer and older apps read both ways.
    private enum CodingKeys: String, CodingKey {
        case id, taskName, projectID, start, end, blocksApps, calendar, googleEventID, repeats, repeatUntil, skipped
        case origin, isDeleted, isUnlinked, deleteInGoogle, updatedAt, source, sourceGone, attached, learning
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        taskName = try c.decodeIfPresent(String.self, forKey: .taskName)
        projectID = try c.decodeIfPresent(String.self, forKey: .projectID)
        start = try c.decodeIfPresent(Date.self, forKey: .start) ?? .distantPast
        end = try c.decodeIfPresent(Date.self, forKey: .end) ?? start
        blocksApps = try c.decodeIfPresent(Bool.self, forKey: .blocksApps) ?? true
        calendar = try c.decodeIfPresent(CalendarRef.self, forKey: .calendar)
        googleEventID = try c.decodeIfPresent(String.self, forKey: .googleEventID)
        repeats = (try? c.decodeIfPresent(PlannedRepeat.self, forKey: .repeats)) ?? .never
        repeatUntil = try c.decodeIfPresent(Date.self, forKey: .repeatUntil)
        skipped = try c.decodeIfPresent(Set<String>.self, forKey: .skipped) ?? []
        origin = (try? c.decodeIfPresent(Origin.self, forKey: .origin)) ?? .sum
        isDeleted = try c.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
        isUnlinked = try c.decodeIfPresent(Bool.self, forKey: .isUnlinked) ?? false
        deleteInGoogle = try c.decodeIfPresent(Bool.self, forKey: .deleteInGoogle) ?? false
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        source = try? c.decodeIfPresent(LinkedEvent.self, forKey: .source)
        sourceGone = try c.decodeIfPresent(Bool.self, forKey: .sourceGone) ?? false
        attached = try c.decodeIfPresent(Set<String>.self, forKey: .attached) ?? []
        learning = LearningApps.clean(try c.decodeIfPresent([String].self, forKey: .learning))
    }

    /// Entry record IDs attached by hand to the occurrence `key`.
    public func attachedEntries(for key: String) -> [String] {
        attached.compactMap { item in
            let parts = item.split(separator: "|", maxSplits: 1)
            return parts.count == 2 && parts[0] == key ? String(parts[1]) : nil
        }
    }

    public var length: TimeInterval { end.timeIntervalSince(start) }
    public var interval: DateInterval { DateInterval(start: start, end: end) }
    public var isRecurring: Bool { repeats != .never }

    /// What to call it: its task, else its project's name, else "Focus session".
    public func title(projectNames: [String: String] = [:]) -> String {
        taskName ?? projectID.flatMap { projectNames[$0] } ?? "Focus session"
    }
}

// MARK: - Occurrences

/// One occurrence of a planned session: the session itself, or one day of a series.
public struct PlannedOccurrence: Sendable, Hashable, Identifiable {
    public var session: PlannedSession
    /// "once" for a session that doesn't repeat; the day it starts on ("20261214") in a series.
    public var key: String
    public var interval: DateInterval

    public var id: String { "\(session.id)@\(key)" }
    public var start: Date { interval.start }
    public var end: Date { interval.end }

    public init(session: PlannedSession, key: String, interval: DateInterval) {
        self.session = session
        self.key = key
        self.interval = interval
    }

    public func phase(at now: Date) -> PlannedPhase {
        if now < interval.start { return .upcoming }
        return now < interval.end ? .running : .ended
    }

    /// The ID of the focus entry this occurrence leaves: one, whichever devices ran it (see `PlannedLink`).
    public var entryID: String {
        PlannedLink.entryID(plannedID: session.id, key: key)
    }
}

public enum PlannedPhase: String, Sendable, Hashable {
    case upcoming, running, ended
}

public extension PlannedSession {
    static let onceKey = "once"

    /// The day key of `date`: "20261214".
    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Occurrences that overlap `range`, oldest first. Skipped occurrences and deleted sessions have none.
    func occurrences(in range: DateInterval, calendar: Calendar = .current) -> [PlannedOccurrence] {
        guard !isDeleted, end > start else { return [] }
        guard isRecurring else {
            let own = interval
            return own.end > range.start && own.start < range.end
                ? [PlannedOccurrence(session: self, key: Self.onceKey, interval: own)]
                : []
        }
        let length = self.length
        let firstDay = calendar.startOfDay(for: start)
        // Start a day before the range, so an occurrence running into it from the day before counts.
        let rangeDay = calendar.startOfDay(for: range.start)
        let skip = max(0, (calendar.dateComponents([.day], from: firstDay, to: rangeDay).day ?? 0) - 1 - Int(length / 86_400))
        let lastDay = repeatUntil.map { calendar.startOfDay(for: $0) }
        var result: [PlannedOccurrence] = []
        var offset = skip
        while let occurrenceStart = calendar.date(byAdding: .day, value: offset, to: start), occurrenceStart < range.end {
            offset += 1
            if let lastDay, calendar.startOfDay(for: occurrenceStart) > lastDay { break }
            guard repeatsOn(occurrenceStart, calendar: calendar) else { continue }
            let key = Self.dayKey(occurrenceStart, calendar: calendar)
            guard !skipped.contains(key) else { continue }
            let occurrence = DateInterval(start: occurrenceStart, duration: length)
            if occurrence.end > range.start {
                result.append(PlannedOccurrence(session: self, key: key, interval: occurrence))
            }
        }
        return result
    }

    /// Whether the series has an occurrence starting on `date`'s day (before skipping).
    private func repeatsOn(_ date: Date, calendar: Calendar) -> Bool {
        switch repeats {
        case .never: return calendar.isDate(date, inSameDayAs: start)
        case .daily: return true
        case .weekdays:
            let weekday = calendar.component(.weekday, from: date)
            return weekday != 1 && weekday != 7
        case .weekly:
            return calendar.component(.weekday, from: date) == calendar.component(.weekday, from: start)
        }
    }

    /// The occurrence with `key`, wherever it falls.
    func occurrence(key: String, calendar: Calendar = .current) -> PlannedOccurrence? {
        if key == Self.onceKey { return isRecurring || isDeleted ? nil : PlannedOccurrence(session: self, key: key, interval: interval) }
        guard let year = Int(key.prefix(4)), let month = Int(key.dropFirst(4).prefix(2)), let day = Int(key.suffix(2)),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let range = DateInterval(start: date, duration: 86_400)
        return occurrences(in: range, calendar: calendar).first { $0.key == key }
    }
}

// MARK: - Rules

/// What may happen to planned sessions, and when. Pure: the app's store asks these before every change.
public enum PlannedRules {
    /// Shortest and longest a planned session may be.
    public static let minimumLength: TimeInterval = 5 * 60
    public static let maximumLength: TimeInterval = 16 * 3600
    /// The grid's step when dragging.
    public static let snapMinutes = 15

    /// The occurrence of `session` running at `now`, if any.
    public static func runningOccurrence(of session: PlannedSession, at now: Date, calendar: Calendar = .current) -> PlannedOccurrence? {
        session.occurrences(in: DateInterval(start: now, duration: 1), calendar: calendar).first { $0.phase(at: now) == .running }
    }

    /// Frozen while it runs: a session (any occurrence of a series) can't be changed, moved, stopped or deleted
    /// until it ends. Ended one-offs can't be changed either: their entry is what gets edited.
    public static func canEdit(_ session: PlannedSession, at now: Date, calendar: Calendar = .current) -> Bool {
        guard !session.isDeleted else { return false }
        if runningOccurrence(of: session, at: now, calendar: calendar) != nil { return false }
        return session.isRecurring || now < session.start
    }

    /// Deleting follows editing, except that an ended one-off may be cleared away (its entry stays).
    public static func canDelete(_ session: PlannedSession, at now: Date, calendar: Calendar = .current) -> Bool {
        guard !session.isDeleted else { return false }
        return runningOccurrence(of: session, at: now, calendar: calendar) == nil
    }

    public enum Problem: Error, Equatable, Sendable {
        /// Running now: frozen until it ends.
        case locked
        /// Ends before it can start, or shorter than `minimumLength`.
        case tooShort
        case tooLong
        /// Already over.
        case inPast
        /// Another planned session (or the running session) covers part of it.
        case overlaps(String)
    }

    /// Where a planned session edited to `proposed` goes, or why it can't. Its start never lies before now
    /// (moving one to now starts it at once), and it may not overlap another planned session's occurrence in
    /// `others` or the `busy` interval of a session running now.
    public static func place(
        _ proposed: DateInterval,
        for id: String?,
        repeats: PlannedRepeat = .never,
        among others: [PlannedSession],
        busy: DateInterval? = nil,
        now: Date,
        calendar: Calendar = .current
    ) -> Result<DateInterval, Problem> {
        if let id, let current = others.first(where: { $0.id == id }), runningOccurrence(of: current, at: now, calendar: calendar) != nil {
            return .failure(.locked)
        }
        guard proposed.end > now else { return .failure(.inPast) }
        let minute = calendar.dateInterval(of: .minute, for: now)?.end ?? now
        let start = proposed.start < now ? minute : proposed.start
        guard proposed.end.timeIntervalSince(start) >= minimumLength else { return .failure(.tooShort) }
        guard proposed.end.timeIntervalSince(start) <= maximumLength else { return .failure(.tooLong) }
        let placed = DateInterval(start: start, end: proposed.end)
        // A series is checked over its next four weeks.
        let probe = PlannedSession(id: id ?? "", start: placed.start, end: placed.end, repeats: repeats)
        let window = DateInterval(start: placed.start, duration: repeats == .never ? placed.duration : 28 * 86_400)
        let mine = probe.occurrences(in: window, calendar: calendar)
        if let busy, mine.contains(where: { overlaps($0.interval, busy) }) {
            return .failure(.overlaps("running"))
        }
        let theirs = others.filter { $0.id != id }.flatMap { $0.occurrences(in: window, calendar: calendar) }
        for occurrence in mine {
            if let hit = theirs.first(where: { overlaps($0.interval, occurrence.interval) }) {
                return .failure(.overlaps(hit.session.id))
            }
        }
        return .success(placed)
    }

    /// Strict overlap: touching ends don't count.
    public static func overlaps(_ a: DateInterval, _ b: DateInterval) -> Bool {
        a.start < b.end && b.start < a.end
    }

    /// `date` rounded to the nearest `snapMinutes` step of its day.
    public static func snap(_ date: Date, minutes: Int = snapMinutes, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: date)
        let step = TimeInterval(minutes * 60)
        let offset = (date.timeIntervalSince(day) / step).rounded() * step
        return day.addingTimeInterval(offset)
    }
}

// MARK: - Running them

public enum PlannedScheduling {
    /// The occurrence that should be running at `now`: the earliest-starting one under way. Sessions without a
    /// task, project or anything else still run: planned is planned.
    public static func active(_ sessions: [PlannedSession], at now: Date, calendar: Calendar = .current) -> PlannedOccurrence? {
        let probe = DateInterval(start: now, duration: 1)
        return sessions
            .flatMap { $0.occurrences(in: probe, calendar: calendar) }
            .filter { $0.phase(at: now) == .running }
            .min { $0.start < $1.start }
    }

    /// When something next changes after `now`: the active occurrence's end or the next start, looking `days` ahead.
    public static func nextChange(_ sessions: [PlannedSession], after now: Date, days: Int = 8, calendar: Calendar = .current) -> Date? {
        let window = DateInterval(start: now, duration: TimeInterval(days) * 86_400)
        return sessions
            .flatMap { $0.occurrences(in: window, calendar: calendar) }
            .flatMap { [$0.start, $0.end] }
            .filter { $0 > now }
            .min()
    }

    /// Occurrences with Block on that run at `now`: for "Is sum. Focus On" on devices that don't run them.
    public static func blockingEnd(_ sessions: [PlannedSession], at now: Date, calendar: Calendar = .current) -> Date? {
        let probe = DateInterval(start: now, duration: 1)
        return sessions
            .flatMap { $0.occurrences(in: probe, calendar: calendar) }
            .filter { $0.session.blocksApps && $0.phase(at: now) == .running }
            .map(\.end)
            .max()
    }
}

// MARK: - Planned session → focus entry

/// A planned occurrence that ran leaves one focus entry, whose ID says where it came from:
/// "planned.<session>.<occurrence>", so a session finds its entry and an entry its session with no extra field to
/// sync. The timer is shared, so every device that ran it writes this one record. Entries from before then carry a
/// device part ("planned.<session>.<occurrence>.<device>"), one per Mac; they still link.
public enum PlannedLink {
    public static let prefix = "planned."

    public static func entryID(plannedID: String, key: String) -> String {
        "\(prefix)\(plannedID).\(key)"
    }

    /// The planned session and occurrence an entry came from: from a running entry's ID, or its record's ("focus-…").
    public static func parse(_ id: String) -> (plannedID: String, key: String)? {
        var rest = Substring(id)
        if rest.hasPrefix("focus-") { rest = rest.dropFirst(6) }
        guard rest.hasPrefix(prefix) else { return nil }
        let parts = rest.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return (String(parts[0]), String(parts[1]))
    }
}

// MARK: - Sync

public extension PlannedSession {
    /// The remote sessions to save here: unseen ones, and newer edits of known ones (newest edit wins, as projects).
    static func changes(from remote: [PlannedSession], comparedTo local: [PlannedSession]) -> [PlannedSession] {
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.updatedAt >= b.updatedAt ? a : b })
        var newest: [String: PlannedSession] = [:]
        for session in remote where session.updatedAt > (newest[session.id]?.updatedAt ?? .distantPast) {
            newest[session.id] = session
        }
        return newest.values
            .filter { session in localByID[session.id].map { session.updatedAt > $0.updatedAt } ?? true }
            .sorted { $0.start < $1.start }
    }

    /// Tombstones older than this are dropped: every device has heard of the deletion by then.
    static let tombstoneLifetime: TimeInterval = 90 * 86_400

    func isExpiredTombstone(at now: Date) -> Bool {
        isDeleted && now.timeIntervalSince(updatedAt) > Self.tombstoneLifetime
    }
}
