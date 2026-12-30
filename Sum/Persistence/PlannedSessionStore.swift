import Foundation
import OSLog
import SwiftData
import SumCore

/// A planned session (see `PlannedSession`), stored. Synced through the hub like projects: every device sends all of
/// them, the newest edit wins, and a deletion is a tombstone (`isRemoved`) so it reaches the others.
@Model
public final class PlannedSessionModel {
    public var plannedID: String = UUID().uuidString
    public var taskName: String?
    public var projectID: String?
    public var startDate: Date = Date()
    public var endDate: Date = Date()
    public var blocksApps: Bool = true
    public var calendarAccountID: String?
    public var calendarID: String?
    public var googleEventID: String?
    public var repeatsRaw: String = PlannedRepeat.never.rawValue
    public var repeatUntil: Date?
    /// Skipped occurrence keys, comma separated.
    public var skippedRaw: String = ""
    public var originRaw: String = PlannedSession.Origin.sum.rawValue
    /// `PlannedSession.isDeleted` (SwiftData keeps `isDeleted` for itself).
    public var isRemoved: Bool = false
    public var isUnlinked: Bool = false
    public var deleteInGoogle: Bool = false
    public var updatedAt: Date = Date()
    public var sourceAccountID: String?
    public var sourceCalendarID: String?
    public var sourceEventID: String?
    public var sourceGone: Bool = false
    public var attachedRaw: String = ""
    public var learningApps: String?

    public init(_ session: PlannedSession) {
        apply(session)
    }

    public func apply(_ session: PlannedSession) {
        plannedID = session.id
        taskName = session.taskName
        projectID = session.projectID
        startDate = session.start
        endDate = session.end
        blocksApps = session.blocksApps
        calendarAccountID = session.calendar?.accountID
        calendarID = session.calendar?.calendarID
        googleEventID = session.googleEventID
        repeatsRaw = session.repeats.rawValue
        repeatUntil = session.repeatUntil
        skippedRaw = session.skipped.sorted().joined(separator: ",")
        originRaw = session.origin.rawValue
        isRemoved = session.isDeleted
        isUnlinked = session.isUnlinked
        deleteInGoogle = session.deleteInGoogle
        updatedAt = session.updatedAt
        sourceAccountID = session.source?.calendar.accountID
        sourceCalendarID = session.source?.calendar.calendarID
        sourceEventID = session.source?.eventID
        sourceGone = session.sourceGone
        attachedRaw = session.attached.sorted().joined(separator: "\n")
        learningApps = LearningApps.stored(session.learning)
    }

    public func toSession() -> PlannedSession {
        PlannedSession(
            id: plannedID,
            taskName: taskName,
            projectID: projectID,
            start: startDate,
            end: endDate,
            blocksApps: blocksApps,
            calendar: calendarAccountID.flatMap { account in calendarID.map { CalendarRef(accountID: account, calendarID: $0) } },
            googleEventID: googleEventID,
            repeats: PlannedRepeat(rawValue: repeatsRaw) ?? .never,
            repeatUntil: repeatUntil,
            skipped: Set(skippedRaw.split(separator: ",").map(String.init)),
            origin: PlannedSession.Origin(rawValue: originRaw) ?? .sum,
            isDeleted: isRemoved,
            isUnlinked: isUnlinked,
            deleteInGoogle: deleteInGoogle,
            updatedAt: updatedAt,
            source: sourceAccountID.flatMap { account in
                sourceCalendarID.flatMap { calendar in
                    sourceEventID.map { LinkedEvent(calendar: CalendarRef(accountID: account, calendarID: calendar), eventID: $0) }
                }
            },
            sourceGone: sourceGone,
            attached: Set(attachedRaw.split(separator: "\n").map(String.init)),
            learning: LearningApps.names(stored: learningApps)
        )
    }
}

/// Planned sessions: the Calendar tab's own items. They are few, so they are read once and kept in memory. Every change
/// goes through `PlannedRules` (nothing changes while one runs), then to the hub, the Mac's runner and Google Calendar.
@MainActor
@Observable
final class PlannedSessionStore {
    static let shared = PlannedSessionStore()

    private static let logger = Logger(subsystem: "com.polcabezas.sum", category: "PlannedSessions")

    /// Moves on with every change, saved here or synced in.
    private(set) var version = 0
    @ObservationIgnored private var cached: [PlannedSession] = []
    @ObservationIgnored private var loaded = false

    private init() {}

    private var context: ModelContext { SumStore.shared.container.mainContext }

    /// Every session, tombstones included.
    var all: [PlannedSession] {
        _ = version
        if DemoMode.shared.isActive {
            return DemoData.plannedSessions(referenceDate: .now)
        }
        if !loaded {
            loaded = true
            cached = ((try? context.fetch(FetchDescriptor<PlannedSessionModel>())) ?? []).map { $0.toSession() }
        }
        return cached
    }

    func refreshForDemoMode() {
        version &+= 1
    }

    /// The live ones.
    var sessions: [PlannedSession] { all.filter { !$0.isDeleted } }

    func session(_ id: String) -> PlannedSession? {
        all.first { $0.id == id }
    }

    /// Occurrences overlapping `range`, for the calendar.
    func occurrences(in range: DateInterval) -> [PlannedOccurrence] {
        sessions.flatMap { $0.occurrences(in: range) }.sorted { $0.start < $1.start }
    }

    // MARK: - Changing them

    /// Where a session would go, or why it can't (see `PlannedRules.place`).
    func place(_ proposed: DateInterval, for id: String?, repeats: PlannedRepeat) -> Result<DateInterval, PlannedRules.Problem> {
        PlannedRules.place(proposed, for: id, repeats: repeats, among: sessions, busy: nil, now: Date())
    }

    /// A new session. Its start is never before now; one that starts now runs at once.
    @discardableResult
    func create(_ session: PlannedSession) -> Result<PlannedSession, PlannedRules.Problem> {
        var session = session
        switch place(session.interval, for: nil, repeats: session.repeats) {
        case .failure(let problem): return .failure(problem)
        case .success(let placed):
            session.start = placed.start
            session.end = placed.end
        }
        session.isDeleted = false
        session.updatedAt = Date()
        write(session)
        return .success(session)
    }

    /// Extracts the base recurring event ID from a Google Calendar instance ID
    /// (e.g. `abc123_20261227T113000Z` or `abc123_20261227` → `abc123`).
    static func googleSeriesKey(for eventID: String) -> String {
        guard let range = eventID.range(of: #"_\d{8}(T\d{6}Z)?$"#, options: .regularExpression) else {
            return eventID
        }
        return String(eventID[..<range.lowerBound])
    }

    private func googleSeriesIdentity(of session: PlannedSession) -> (calendar: CalendarRef, seriesID: String)? {
        if let source = session.source {
            return (source.calendar, Self.googleSeriesKey(for: source.eventID))
        }
        if let ref = session.calendar, let gid = session.googleEventID {
            return (ref, Self.googleSeriesKey(for: gid))
        }
        return nil
    }

    private func siblings(inGoogleSeriesOf session: PlannedSession) -> [PlannedSession] {
        guard let identity = googleSeriesIdentity(of: session) else { return [] }
        return sessions.filter { candidate in
            guard candidate.id != session.id, let other = googleSeriesIdentity(of: candidate) else { return false }
            return other.calendar == identity.calendar && other.seriesID == identity.seriesID
        }
    }

    private func googleSeriesTemplate(for event: GoogleEvent, in calendar: CalendarRef) -> PlannedSession? {
        let seriesID = event.recurringEventId ?? Self.googleSeriesKey(for: event.id)
        return sessions.filter { candidate in
            guard let other = googleSeriesIdentity(of: candidate) else { return false }
            return other.calendar == calendar && other.seriesID == seriesID
        }.max { $0.updatedAt < $1.updatedAt }
    }

    /// An edited session: refused while it runs (frozen) or once it is over.
    /// For recurring Google Calendar events, changes to `blocksApps`, `projectID`, or `taskName`
    /// propagate to every other editable occurrence in the same series.
    @discardableResult
    func update(_ session: PlannedSession) -> Result<PlannedSession, PlannedRules.Problem> {
        let now = Date()
        guard let current = self.session(session.id), PlannedRules.canEdit(current, at: now) else { return .failure(.locked) }
        var session = session
        if session.interval != current.interval || session.repeats != current.repeats {
            switch place(session.interval, for: session.id, repeats: session.repeats) {
            case .failure(let problem): return .failure(problem)
            case .success(let placed):
                session.start = placed.start
                session.end = placed.end
            }
        }
        guard session != current else { return .success(current) }
        let blocksChanged = session.blocksApps != current.blocksApps
        let projectChanged = session.projectID != current.projectID
        let taskChanged = session.taskName != current.taskName
        let learningChanged = session.learning != current.learning
        session.updatedAt = max(now, current.updatedAt.addingTimeInterval(0.001))
        write(session)

        if blocksChanged || projectChanged || taskChanged || learningChanged {
            for var sibling in siblings(inGoogleSeriesOf: session) where PlannedRules.canEdit(sibling, at: now) {
                var didChange = false
                if blocksChanged && sibling.blocksApps != session.blocksApps {
                    sibling.blocksApps = session.blocksApps
                    didChange = true
                }
                if projectChanged && sibling.projectID != session.projectID {
                    sibling.projectID = session.projectID
                    didChange = true
                }
                if taskChanged && sibling.taskName != session.taskName {
                    sibling.taskName = session.taskName
                    didChange = true
                }
                if learningChanged && sibling.learning != session.learning {
                    sibling.learning = session.learning
                    didChange = true
                }
                if didChange {
                    sibling.updatedAt = max(now, sibling.updatedAt.addingTimeInterval(0.001))
                    write(sibling)
                }
            }
        }
        return .success(session)
    }

    /// Deletes a session (a whole series), and its Google event with it. Refused while it runs.
    @discardableResult
    func delete(_ id: String) -> Bool {
        remove(id, unlinking: false)
    }

    /// Stops tracking a session in sum. but keeps its Google event, as a plain event. Refused while it runs.
    @discardableResult
    func unlink(_ id: String) -> Bool {
        remove(id, unlinking: true)
    }

    /// Takes one upcoming occurrence out of a series.
    @discardableResult
    func skip(_ occurrence: PlannedOccurrence) -> Bool {
        guard var session = session(occurrence.session.id), occurrence.phase(at: Date()) == .upcoming else { return false }
        session.skipped.insert(occurrence.key)
        session.updatedAt = max(Date(), session.updatedAt.addingTimeInterval(0.001))
        write(session)
        return true
    }

    /// An event added in Google to sum.'s own calendar becomes a planned session, keeping its event.
    /// Does not bounce a PATCH back to Google or reject overlapping Google events.
    @discardableResult
    func link(_ event: GoogleEvent, in calendar: CalendarRef) -> Result<PlannedSession, PlannedRules.Problem> {
        let now = Date()
        let template = googleSeriesTemplate(for: event, in: calendar)
        guard CalendarSyncRule.isLinkable(event, now: now),
              var session = CalendarSyncRule.linkedSession(
                  from: event,
                  in: calendar,
                  blocksApps: template?.blocksApps ?? FocusTimerController.rememberedBlocksApps,
                  now: now
              ) else {
            return .failure(.tooShort)
        }
        if let template {
            if session.projectID == nil { session.projectID = template.projectID }
            if let taskName = template.taskName { session.taskName = taskName }
            if session.learning == nil { session.learning = template.learning }
        }
        write(session, notifyGoogle: false)
        return .success(session)
    }

    /// "Plan a session here" on another calendar's event: a session in `calendar` (sum.'s own, or none) at its
    /// times, on its title, that follows the event while both are to come. The event itself is left alone.
    @discardableResult
    func plan(from event: GoogleEvent, in source: CalendarRef, into calendar: CalendarRef?) -> Result<PlannedSession, PlannedRules.Problem> {
        guard let interval = event.interval(), !event.isAllDay else { return .failure(.tooShort) }
        let id = CalendarSyncRule.plannedID(forLinkedEvent: event.id)
        if let existing = self.session(id), !existing.isDeleted { return .success(existing) }
        let template = googleSeriesTemplate(for: event, in: source)
        let session = PlannedSession(
            id: id,
            taskName: template?.taskName ?? event.summary,
            projectID: template?.projectID,
            start: interval.start,
            end: interval.end,
            blocksApps: template?.blocksApps ?? FocusTimerController.rememberedBlocksApps,
            calendar: calendar,
            source: LinkedEvent(calendar: source, eventID: event.id),
            learning: template?.learning
        )
        return create(session)
    }

    /// The event a session follows moved in Google: the session moves with it, while it may still change.
    func follow(_ id: String, to interval: DateInterval, title: String?) {
        guard var session = session(id), PlannedRules.canEdit(session, at: Date()) else { return }
        var changed = session
        changed.start = interval.start
        changed.end = interval.end
        if let title = FocusEntry.cleanTask(title) { changed.taskName = title }
        guard changed != session else { return }
        session = changed
        session.updatedAt = Date()
        write(session)
    }

    /// The event a session follows was deleted in Google: the session stays, and asks (`keepWithoutSource`).
    func sourceDeleted(_ id: String) {
        guard var session = session(id), !session.sourceGone, PlannedRules.canEdit(session, at: Date()) else { return }
        session.sourceGone = true
        session.updatedAt = Date()
        write(session, notifyGoogle: false)
    }

    /// Keeps a session whose source event was deleted, as a session of its own.
    func keepWithoutSource(_ id: String) {
        guard var session = session(id) else { return }
        session.source = nil
        session.sourceGone = false
        session.updatedAt = Date()
        write(session, notifyGoogle: false)
    }

    /// Moves a session written to another calendar before sum. had its own into `calendar`. One linked to an event
    /// there keeps following that event instead of writing to it.
    func migrate(_ id: String, to calendar: CalendarRef) {
        guard var session = session(id), let old = session.calendar, old != calendar else { return }
        if session.origin == .googleEvent, let eventID = session.googleEventID {
            session.source = LinkedEvent(calendar: old, eventID: eventID)
            session.origin = .sum
            session.googleEventID = nil
        }
        session.calendar = calendar
        session.updatedAt = Date()
        write(session)
    }

    /// "Link an entry": counts `recordID` towards the occurrence `key`.
    func attach(_ recordID: String, to id: String, key: String) {
        guard var session = session(id) else { return }
        session.attached.insert("\(key)|\(recordID)")
        session.updatedAt = Date()
        write(session)
    }

    func detach(_ recordID: String, from id: String, key: String) {
        guard var session = session(id), session.attached.remove("\(key)|\(recordID)") != nil else { return }
        session.updatedAt = Date()
        write(session)
    }

    private func remove(_ id: String, unlinking: Bool) -> Bool {
        guard var session = session(id), PlannedRules.canDelete(session, at: Date()) else { return false }
        session.isDeleted = true
        session.isUnlinked = unlinking
        session.deleteInGoogle = !unlinking
        session.updatedAt = max(Date(), session.updatedAt.addingTimeInterval(0.001))
        write(session)
        return true
    }

    /// Clears `deleteInGoogle` once Google Calendar has confirmed the deletion, so other devices don't retry it.
    func clearDeleteInGoogle(_ id: String) {
        guard var session = session(id), session.deleteInGoogle else { return }
        session.deleteInGoogle = false
        session.updatedAt = max(Date(), session.updatedAt.addingTimeInterval(0.001))
        write(session, notifyGoogle: false)
    }

    // MARK: - Applying changes from Google

    /// A change made in Google Calendar to one of sum.'s events (see `CalendarSyncRule.pulled`), already judged.
    func applyPulled(_ pulled: CalendarSyncRule.Pulled, to id: String) {
        guard var session = session(id) else { return }
        switch pulled {
        case .nothing:
            return
        case .update(let changed):
            var updated = changed
            updated.deleteInGoogle = false
            write(updated, notifyGoogle: false)
        case .delete:
            session.isDeleted = true
            session.isUnlinked = false
            session.deleteInGoogle = false
            session.updatedAt = max(Date(), session.updatedAt.addingTimeInterval(0.001))
            write(session, notifyGoogle: false)
        case .skip(let key):
            session.skipped.insert(key)
            session.updatedAt = max(Date(), session.updatedAt.addingTimeInterval(0.001))
            write(session, notifyGoogle: false)
        }
    }

    /// Its Google event is gone for good (deleted in Google once the session was over): sum. keeps the session and
    /// stops writing it.
    func forgetCalendar(of id: String) {
        guard var session = session(id), session.calendar != nil else { return }
        session.calendar = nil
        session.googleEventID = nil
        session.updatedAt = Date()
        write(session, notifyGoogle: false)
    }

    // MARK: - Sync

    /// Every session this device knows, tombstones included, for its upload.
    func syncPayload() -> [PlannedSession] {
        let now = Date()
        return all.filter { !$0.isExpiredTombstone(at: now) }
    }

    /// Takes in other devices' sessions: new ones and newer edits. A session running here stays as it is until it
    /// ends (it is frozen); the newer copy comes again with the next sync.
    func merge(_ bundles: [SyncBundle]) {
        let remote = bundles.flatMap { $0.planned ?? [] }
        guard !remote.isEmpty else { return }
        let now = Date()
        let local = all
        let running = Set(local.filter { PlannedRules.runningOccurrence(of: $0, at: now) != nil }.map(\.id))
        let changes = PlannedSession.changes(from: remote, comparedTo: local).filter { !running.contains($0.id) }
        guard !changes.isEmpty else { return }
        let models = (try? context.fetch(FetchDescriptor<PlannedSessionModel>())) ?? []
        let byID = Dictionary(models.map { ($0.plannedID, $0) }, uniquingKeysWith: { first, _ in first })
        for session in changes {
            if let model = byID[session.id] {
                model.apply(session)
            } else {
                context.insert(PlannedSessionModel(session))
            }
        }
        save()
        didChange(notifyHub: false, notifyGoogle: true)
    }

    /// Drops tombstones every device has heard of by now. Run now and then (at launch).
    func pruneTombstones() {
        let now = Date()
        let models = (try? context.fetch(FetchDescriptor<PlannedSessionModel>(predicate: #Predicate { $0.isRemoved == true }))) ?? []
        let expired = models.filter { $0.toSession().isExpiredTombstone(at: now) }
        guard !expired.isEmpty else { return }
        expired.forEach(context.delete)
        save()
        didChange(notifyHub: false, notifyGoogle: false)
    }

    // MARK: - Writing

    private func write(_ session: PlannedSession, notifyGoogle: Bool = true) {
        let id = session.id
        let models = (try? context.fetch(FetchDescriptor<PlannedSessionModel>(predicate: #Predicate { $0.plannedID == id }))) ?? []
        if let model = models.first {
            model.apply(session)
            models.dropFirst().forEach(context.delete)
        } else {
            context.insert(PlannedSessionModel(session))
        }
        save()
        didChange(notifyHub: true, notifyGoogle: notifyGoogle)
    }

    private func save() {
        do {
            try context.save()
        } catch {
            Self.logger.error("Saving planned sessions failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func didChange(notifyHub: Bool, notifyGoogle: Bool) {
        loaded = false
        version &+= 1
        if notifyHub { HubSyncEngine.shared.scheduleDebouncedSync() }
        #if os(macOS)
        PlannedSessionRunner.shared.evaluate()
        #endif
        NotificationManager.shared.reschedulePlannedAndScheduleNotifications()
        if notifyGoogle { GoogleCalendarService.shared.scheduleWrite() }
    }
}
