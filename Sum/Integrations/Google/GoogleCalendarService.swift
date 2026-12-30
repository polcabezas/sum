import Foundation
import OSLog
import SumCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A Google account connected on this device, with its calendars and how sum. shows them. Accounts are per device:
/// their tokens live in this device's Keychain.
struct GoogleAccount: Codable, Identifiable, Hashable, Sendable {
    var email: String
    var subject: String
    var name: String?
    var pictureURL: String?
    var calendars: [GoogleCalendarEntry]
    /// Enabled calendars hidden in the Calendar tab's sidebar.
    var hiddenCalendars: Set<String> = []
    /// No longer used: tracking is now sum.'s own calendar's. Kept so older saved accounts read.
    var trackedCalendars: Set<String> = []
    /// Its refresh token stopped working: it has to be connected again.
    var needsReconnect = false
    var calendarsFetchedAt: Date?
    /// Calendars turned off in Settings: never loaded, not in the sidebar. nil in accounts saved before (all on).
    var disabledCalendars: Set<String>?
    /// Connected before sum. had its own calendar: connecting again grants it.
    var needsUpgrade: Bool?

    var id: String { email }

    /// sum.'s own calendar in this account, once made.
    var sumCalendar: GoogleCalendarEntry? { calendars.first(where: \.isSumCalendar) }
    var sumCalendarRef: CalendarRef? { sumCalendar.map(ref) }

    func isEnabled(_ calendarID: String) -> Bool { !(disabledCalendars ?? []).contains(calendarID) }

    /// The calendars that are context: every one but sum.'s own, which isn't listed (its events are sessions).
    var contextCalendars: [GoogleCalendarEntry] { sortedCalendars.filter { !$0.isSumCalendar } }

    /// What the Calendar tab loads: enabled and shown calendars, and always sum.'s own.
    var loadedCalendars: [GoogleCalendarEntry] {
        calendars.filter { $0.isSumCalendar || (isEnabled($0.id) && !hiddenCalendars.contains($0.id)) }
    }

    func ref(_ calendar: GoogleCalendarEntry) -> CalendarRef {
        CalendarRef(accountID: email, calendarID: calendar.id)
    }

    /// Owned calendars first, the primary one at the top, then shared ones, by name.
    var sortedCalendars: [GoogleCalendarEntry] {
        calendars.sorted { a, b in
            if a.isPrimary != b.isPrimary { return a.isPrimary }
            if a.isWritable != b.isWritable { return a.isWritable }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}

/// A Google event to show, in its calendar's colour (or its own).
struct GoogleCalendarItem: Identifiable, Hashable, Sendable {
    var event: GoogleEvent
    var calendar: CalendarRef
    var colorHex: String

    var id: String { "\(calendar.accountID)|\(calendar.calendarID)|\(event.id)" }
}

/// Google Calendar on this device: the accounts connected, their calendars, events for the week on screen, and
/// keeping sum.'s planned sessions written to Google.
///
/// Nothing polls. Events load when the Calendar tab shows or changes week, again every few minutes only while it
/// stays on screen, and when the app comes to the front. Planned sessions are written a moment after they change
/// (and once one is over, with its entry's real times). Changes made in Google to sum.'s events are read back on the
/// same occasions, with `updatedMin`, so only what changed comes down.
@MainActor
@Observable
final class GoogleCalendarService {
    static let shared = GoogleCalendarService()

    private static let logger = Logger(subsystem: "com.polcabezas.sum", category: "GoogleCalendar")
    private static let accountsKey = "io.sum.google.accounts"
    private static let defaultCalendarKey = "io.sum.google.defaultCalendar"
    private static let pushedKey = "io.sum.google.pushed"
    private static let pushedCalendarKey = "io.sum.google.pushedCalendar"
    private static let pulledKey = "io.sum.google.pulledSince"
    private static let preferencesKey = "io.sum.google.preferences"

    /// nil until the OAuth client ID is set (docs/google-calendar-setup.md).
    let config = GoogleConfig.oauth
    var isConfigured: Bool { config != nil }

    private var realAccounts: [GoogleAccount] = []
    var accounts: [GoogleAccount] {
        DemoMode.shared.isActive ? [DemoMode.shared.googleAccount] : realAccounts
    }

    func refreshForDemoMode() {
        eventsVersion &+= 1
    }
    /// The account whose "sum." calendar new planned sessions go to (with more than one account).
    var defaultCalendar: CalendarRef? {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(defaultCalendar), forKey: Self.defaultCalendarKey) }
    }
    /// What reaches Google, and how (Settings › Integrations).
    var preferences: CalendarPreferences {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(preferences), forKey: Self.preferencesKey)
            // A change of how results or missed sessions show rewrites what's there.
            if preferences.afterRun != oldValue.afterRun || preferences.missed != oldValue.missed { pushed.removeAll() }
            scheduleWrite()
        }
    }
    private(set) var isConnecting = false
    private(set) var isRefreshing = false
    /// The last thing that went wrong, for Settings.
    private(set) var problem: String?
    /// Moves on when the events on hand change.
    private(set) var eventsVersion = 0

    private struct CachedEvents {
        var etag: String?
        var events: [GoogleEvent]
        var used: Date
    }

    /// Events by account, calendar and week: a few weeks' worth at most.
    @ObservationIgnored private var cache: [String: CachedEvents] = [:]
    /// The week range most recently shown in the Calendar tab, so background pulls refresh it too.
    @ObservationIgnored private var lastViewedRange: DateInterval?
    @ObservationIgnored private var writeTask: Task<Void, Never>?
    @ObservationIgnored private var isSyncing = false
    @ObservationIgnored private var syncAgain = false
    /// What was last written to Google per session (and per occurrence of a series), as a fingerprint.
    @ObservationIgnored private var pushed: [String: String]
    /// The calendar ("account|calendar ID") each session's event was last written to, so a change of calendar
    /// moves the event instead of writing to one that doesn't exist there.
    @ObservationIgnored private var pushedCalendars: [String: String]
    /// When each calendar's changes were last read.
    @ObservationIgnored private var pulledSince: [String: Date]
    @ObservationIgnored private let webSignIn = GoogleWebSignIn()
    @ObservationIgnored private var activationToken: NSObjectProtocol?

    private init() {
        let defaults = UserDefaults.standard
        realAccounts = defaults.data(forKey: Self.accountsKey).flatMap { try? JSONDecoder().decode([GoogleAccount].self, from: $0) } ?? []
        defaultCalendar = defaults.data(forKey: Self.defaultCalendarKey).flatMap { try? JSONDecoder().decode(CalendarRef.self, from: $0) }
        preferences = defaults.data(forKey: Self.preferencesKey).flatMap { try? JSONDecoder().decode(CalendarPreferences.self, from: $0) } ?? CalendarPreferences()
        pushed = defaults.dictionary(forKey: Self.pushedKey) as? [String: String] ?? [:]
        pushedCalendars = defaults.dictionary(forKey: Self.pushedCalendarKey) as? [String: String] ?? [:]
        pulledSince = defaults.dictionary(forKey: Self.pulledKey) as? [String: Date] ?? [:]
    }

    /// At launch: follows app activation and writes anything that changed while the app was closed. Does nothing
    /// without a connected account.
    func start() {
        guard isConfigured, !accounts.isEmpty else { return }
        observeActivation()
        scheduleWrite(after: .seconds(8))
    }

    // MARK: - Accounts

    func account(_ email: String) -> GoogleAccount? {
        accounts.first { $0.email == email }
    }

    func calendar(_ ref: CalendarRef) -> GoogleCalendarEntry? {
        account(ref.accountID)?.calendars.first { $0.id == ref.calendarID }
    }

    func colorHex(_ ref: CalendarRef?) -> String? {
        ref.flatMap(calendar)?.colorHex
    }

    /// Calendars sum. writes planned sessions to: each account's "sum.".
    var writableCalendars: [(account: GoogleAccount, calendar: GoogleCalendarEntry)] {
        accounts.filter { !$0.needsReconnect }.compactMap { account in account.sumCalendar.map { (account, $0) } }
    }

    /// Where a new session goes: the chosen account's "sum." calendar, else the first; none if sessions stay in sum.
    var calendarForNewSessions: CalendarRef? {
        guard preferences.newSessions == .sumCalendar else { return nil }
        if let id = defaultCalendar?.accountID, let ref = account(id)?.sumCalendarRef { return ref }
        return writableCalendars.first.map { $0.account.ref($0.calendar) }
    }

    /// Whether `ref` is an account's "sum." calendar.
    func isSumCalendar(_ ref: CalendarRef?) -> Bool {
        ref.flatMap(calendar)?.isSumCalendar == true
    }

    /// Opens Google's sign-in sheet and adds the account chosen there (or refreshes it, if connected already).
    func connect() async {
        guard let config, !isConnecting else { return }
        isConnecting = true
        problem = nil
        defer { isConnecting = false }
        do {
            let (identity, tokens) = try await webSignIn.signIn(config: config)
            await GoogleTokenBroker.shared.store(tokens, for: identity.email)
            let existing = account(identity.email)
            var account = existing ?? GoogleAccount(email: identity.email, subject: identity.subject, calendars: [])
            account.name = identity.name
            account.pictureURL = identity.pictureURL
            account.needsReconnect = false
            let calendars = try await client(for: identity.email).calendars().filter { $0.hidden != true }
            account.calendars = calendars
            account.calendarsFetchedAt = Date()
            if existing == nil || account.disabledCalendars == nil {
                // At first, the calendars Google itself shows are on, and all of those are shown.
                account.disabledCalendars = Set(calendars.filter { $0.selected != true && !$0.isPrimary && !$0.isSumCalendar }.map(\.id))
                account.hiddenCalendars = []
            }
            account.needsUpgrade = nil
            save(account)
            await ensureSumCalendar(identity.email)
            if defaultCalendar == nil || self.account(defaultCalendar!.accountID) == nil, let ref = self.account(identity.email)?.sumCalendarRef {
                defaultCalendar = ref
            }
            observeActivation()
            cache.removeAll()
            eventsVersion &+= 1
            scheduleWrite()
        } catch GoogleOAuthError.cancelled {
            return
        } catch {
            problem = Self.describe(error)
        }
    }

    /// Removes an account from this device: revokes its access at Google and deletes its tokens. Planned sessions
    /// in its calendars stay in sum. and are written again once it is connected again.
    func disconnect(_ email: String) async {
        guard !DemoMode.shared.isActive else { return }
        realAccounts.removeAll { $0.email == email }
        persistAccounts()
        if defaultCalendar?.accountID == email { defaultCalendar = writableCalendars.first.map { $0.account.ref($0.calendar) } }
        cache = cache.filter { !$0.key.hasPrefix(email + "|") }
        pulledSince = pulledSince.filter { !$0.key.hasPrefix(email + "|") }
        UserDefaults.standard.set(pulledSince, forKey: Self.pulledKey)
        eventsVersion &+= 1
        if let tokens = await GoogleTokenBroker.shared.remove(email) {
            await GoogleTokenBroker.shared.revoke(tokens)
        }
    }

    /// Reads an account's calendar list again (new calendars, renamed, recoloured).
    func refreshCalendars(_ email: String) async {
        guard var account = account(email), !account.needsReconnect else { return }
        do {
            let calendars = try await client(for: email).calendars().filter { $0.hidden != true }
            let known = Set(account.calendars.map(\.id))
            // Calendars added in Google since start off; turn them on in Settings.
            var disabled = account.disabledCalendars ?? []
            disabled.formUnion(calendars.filter { !known.contains($0.id) && !$0.isSumCalendar }.map(\.id))
            account.disabledCalendars = disabled
            account.calendars = calendars
            account.calendarsFetchedAt = Date()
            save(account)
        } catch {
            fail(error, account: email)
        }
    }

    /// Calendar lists older than a few hours are read again (when the Calendar tab or Settings shows).
    func refreshCalendarsIfStale() async {
        for account in accounts where (account.calendarsFetchedAt ?? .distantPast) < Date().addingTimeInterval(-6 * 3600) {
            await refreshCalendars(account.email)
        }
    }

    /// sum.'s own calendar: made in the account if it has none, or found if another device made it. An account
    /// connected before sum. asked for that permission is marked to connect again.
    func ensureSumCalendar(_ email: String) async {
        guard var account = account(email), !account.needsReconnect, account.sumCalendar == nil else { return }
        do {
            _ = try await client(for: email).createSumCalendar()
            account.calendars = try await client(for: email).calendars().filter { $0.hidden != true }
            account.calendarsFetchedAt = Date()
            account.needsUpgrade = nil
            save(account)
            migrateSessions()
        } catch GoogleAPIError.forbidden, GoogleAPIError.unauthorized {
            account.needsUpgrade = true
            save(account)
        } catch {
            fail(error, account: email)
        }
    }

    /// Sessions written to other calendars before sum. had its own move into it; linked ones follow their event.
    private func migrateSessions() {
        let store = PlannedSessionStore.shared
        for session in store.sessions {
            guard let ref = session.calendar, !isSumCalendar(ref), let target = account(ref.accountID)?.sumCalendarRef else { continue }
            store.migrate(session.id, to: target)
        }
    }

    func isEnabled(_ ref: CalendarRef) -> Bool {
        account(ref.accountID)?.isEnabled(ref.calendarID) ?? false
    }

    /// Settings: whether sum. loads this calendar at all.
    func setEnabled(_ ref: CalendarRef, _ enabled: Bool) {
        guard var account = account(ref.accountID) else { return }
        var disabled = account.disabledCalendars ?? []
        if enabled { disabled.remove(ref.calendarID) } else { disabled.insert(ref.calendarID) }
        account.disabledCalendars = disabled
        save(account)
        eventsVersion &+= 1
    }

    func isVisible(_ ref: CalendarRef) -> Bool {
        account(ref.accountID).map { $0.isEnabled(ref.calendarID) && !$0.hiddenCalendars.contains(ref.calendarID) } ?? false
    }

    func setVisible(_ ref: CalendarRef, _ visible: Bool) {
        guard var account = account(ref.accountID) else { return }
        if visible { account.hiddenCalendars.remove(ref.calendarID) } else { account.hiddenCalendars.insert(ref.calendarID) }
        save(account)
        eventsVersion &+= 1
    }

    private func save(_ account: GoogleAccount) {
        if let index = realAccounts.firstIndex(where: { $0.email == account.email }) {
            realAccounts[index] = account
        } else {
            realAccounts.append(account)
        }
        persistAccounts()
    }

    private func persistAccounts() {
        UserDefaults.standard.set(try? JSONEncoder().encode(realAccounts), forKey: Self.accountsKey)
    }

    private func client(for email: String) -> GoogleCalendarClient {
        let config = self.config ?? GoogleOAuthConfig(clientID: "")
        return GoogleCalendarClient(transport: URLSessionTransport()) { force in
            try await GoogleTokenBroker.shared.accessToken(for: email, config: config, forceRefresh: force)
        }
    }

    // MARK: - Events

    private static func cacheKey(_ email: String, _ calendarID: String, _ range: DateInterval) -> String {
        "\(email)|\(calendarID)|\(Int(range.start.timeIntervalSince1970))-\(Int(range.end.timeIntervalSince1970))"
    }

    /// The events on hand for `range` in the calendars shown, in their colours. Cancelled ones are left out, and so
    /// are entries sum. wrote to Google (they show as entries).
    func items(in range: DateInterval) -> [GoogleCalendarItem] {
        if DemoMode.shared.isActive {
            return DemoData.googleEvents(in: range).map { entry in
                GoogleCalendarItem(
                    event: entry.event,
                    calendar: CalendarRef(accountID: DemoData.accountEmail, calendarID: entry.calendarID),
                    colorHex: entry.colorHex
                )
            }
        }
        return accounts.flatMap { account in
            account.loadedCalendars.flatMap { calendar -> [GoogleCalendarItem] in
                let ref = account.ref(calendar)
                return (cache[Self.cacheKey(account.email, calendar.id, range)]?.events ?? [])
                    .filter { !$0.isCancelled && !SumEventMarker.isEntry($0) }
                    .map { GoogleCalendarItem(event: $0, calendar: ref, colorHex: $0.colorId.flatMap { GoogleEventColors.hex[$0] } ?? calendar.colorHex) }
            }
        }
    }

    /// Loads `range` (a week) for every calendar shown, in parallel, asking Google for only what changed since the
    /// last time (ETag). Then reads back changes to sum.'s events and writes pending ones.
    func refresh(range: DateInterval) async {
        await refresh(ranges: [range])
    }

    /// Loads multiple weeks sequentially while keeping all of them in cache, updating `eventsVersion` and syncing once.
    func refresh(ranges: [DateInterval]) async {
        guard !DemoMode.shared.isActive else { return }
        if let primary = ranges.first { lastViewedRange = primary }
        guard isConfigured, !accounts.isEmpty, !isRefreshing, !ranges.isEmpty else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        typealias Job = (key: String, account: String, ref: CalendarRef, tracked: Bool, client: GoogleCalendarClient, etag: String?)
        var anyChanged = false
        var failures: Set<String> = []

        for range in ranges {
            guard !Task.isCancelled else { break }
            let jobs: [Job] = accounts.filter { !$0.needsReconnect }.flatMap { account in
                account.loadedCalendars.map { calendar in
                    let key = Self.cacheKey(account.email, calendar.id, range)
                    // Everything in sum.'s own calendar is tracked.
                    return (key, account.email, account.ref(calendar), calendar.isSumCalendar, client(for: account.email), cache[key]?.etag)
                }
            }
            let results = await withTaskGroup(of: (Job, Result<GoogleCalendarClient.EventsResult, Error>).self) { group in
                for job in jobs {
                    group.addTask {
                        do {
                            return (job, .success(try await job.client.events(calendarID: job.ref.calendarID, in: range, etag: job.etag)))
                        } catch {
                            return (job, .failure(error))
                        }
                    }
                }
                var all: [(Job, Result<GoogleCalendarClient.EventsResult, Error>)] = []
                for await result in group { all.append(result) }
                return all
            }
            for (job, result) in results {
                switch result {
                case .success(.notModified):
                    cache[job.key]?.used = Date()
                case .success(.events(let events, let etag)):
                    cache[job.key] = CachedEvents(etag: etag, events: events, used: Date())
                    anyChanged = true
                    if job.tracked { reconcileTrackedEvents(events, in: job.ref, range: range) }
                case .failure(let error):
                    if !failures.contains(job.account) {
                        failures.insert(job.account)
                        fail(error, account: job.account)
                    }
                }
            }
        }
        if failures.isEmpty { problem = nil }
        trimCache()
        if anyChanged { eventsVersion &+= 1 }
        await sync()
    }

    /// Keeps at least 12 weeks per active calendar (minimum 140 calendar-weeks) so scrolling across
    /// multiple weeks with many calendars never evicts visible or adjacent weeks.
    private func trimCache() {
        let activeCalendars = accounts.reduce(0) { $0 + $1.loadedCalendars.count }
        let limit = max(140, activeCalendars * 12)
        guard cache.count > limit else { return }
        for key in cache.sorted(by: { $0.value.used < $1.value.used }).prefix(cache.count - limit).map(\.key) {
            cache[key] = nil
        }
    }

    // MARK: - Planning from Google events

    /// "Plan a session here": a session in sum.'s calendar (or only in sum.) at the event's times, following it.
    @discardableResult
    func planSession(from item: GoogleCalendarItem) -> Result<PlannedSession, PlannedRules.Problem> {
        PlannedSessionStore.shared.plan(from: item.event, in: item.calendar, into: calendarForNewSessions)
    }

    /// Keeps sum.'s own calendar's planned sessions in sync with Google's expanded (`singleEvents=true`) events
    /// for `range`:
    /// 1. Prunes stale upcoming sessions whose Google event disappeared from `range` (e.g. deleted or rescheduled
    ///    recurring instances), locally only (`deleteInGoogle = false`), BEFORE linking new events so reschedules
    ///    never collide.
    /// 2. Updates existing editable sessions when Google has a newer edit, and restores live Google events that
    ///    were previously removed locally (unless explicitly deleted or unlinked by the user).
    /// 3. Links new upcoming timed events added in Google/Notion Calendar without bouncing a PATCH back to Google.
    private func reconcileTrackedEvents(_ events: [GoogleEvent], in ref: CalendarRef, range: DateInterval) {
        let store = PlannedSessionStore.shared
        let now = Date()
        let place = "\(ref.accountID)|\(ref.calendarID)"
        let liveEvents = events.filter { !$0.isCancelled && !SumEventMarker.isEntry($0) }
        let seenGoogleEventIDs = Set(liveEvents.map(\.id))

        // 1. Prune vanished non-recurring sessions first (never against a truncated page, and never while a
        //    local edit in sum. is still waiting to be pushed).
        if events.count < 2_000 {
            for session in store.sessions where session.calendar == ref && !session.isRecurring {
                guard PlannedRules.canEdit(session, at: now),
                      session.interval.end > range.start,
                      session.interval.start < range.end else { continue }
                let currentFingerprint = planFingerprint(for: session)
                switch session.origin {
                case .googleEvent:
                    guard let googleEventID = session.googleEventID,
                          !seenGoogleEventIDs.contains(googleEventID) else { continue }
                    let hasPendingLocalEdit = pushed[session.id] != nil && pushed[session.id] != currentFingerprint
                    let brandNewFromHub = pushed[session.id] == nil && now.timeIntervalSince(session.updatedAt) < 30
                    guard !hasPendingLocalEdit && !brandNewFromHub else { continue }
                    store.applyPulled(.delete, to: session.id)
                    pushed[session.id] = "deleted"
                case .sum:
                    let eventID = GoogleEventID.forPlanned(session.id)
                    guard pushedCalendars[session.id] == place,
                          pushed[session.id] == currentFingerprint,
                          !seenGoogleEventIDs.contains(eventID) else { continue }
                    store.applyPulled(.delete, to: session.id)
                    pushed[session.id] = "deleted"
                }
            }
        }

        // 2 & 3. Update existing sessions, restore live Google events, and link new ones.
        for event in liveEvents {
            if let existing = matchingSession(for: event, in: ref, store: store) {
                guard existing.calendar == ref else { continue }
                if existing.isDeleted {
                    restoreIfLiveInGoogle(event, into: existing, store: store, now: now)
                    continue
                }
                let pulled = CalendarSyncRule.pulled(event, into: existing, now: now)
                if pulled != .nothing {
                    store.applyPulled(pulled, to: existing.id)
                    if let updated = store.session(existing.id) {
                        pushed[existing.id] = updated.isDeleted ? "deleted" : planFingerprint(for: updated)
                        if !updated.isDeleted { pushedCalendars[existing.id] = place }
                    }
                } else if existing.origin == .googleEvent, pushed[existing.id] == nil, matchesGoogleEvent(event, existing) {
                    // Already matches Google: record fingerprint so push() won't send a needless PATCH.
                    pushed[existing.id] = planFingerprint(for: existing)
                    pushedCalendars[existing.id] = place
                }
                continue
            }

            if CalendarSyncRule.isLinkable(event, now: now) {
                if case .success(let linked) = store.link(event, in: ref) {
                    pushed[linked.id] = planFingerprint(for: linked)
                    pushedCalendars[linked.id] = place
                }
            }
        }

        persistPushedState()
    }

    /// Finds the planned session corresponding to `event` in `ref`, preferring exact event ID matches so
    /// individual recurring instances never collide with other instances or masters.
    private func matchingSession(for event: GoogleEvent, in ref: CalendarRef, store: PlannedSessionStore) -> PlannedSession? {
        if let exact = store.session(CalendarSyncRule.plannedID(forLinkedEvent: event.id)), exact.calendar == ref {
            return exact
        }
        if let byGoogleID = store.all.first(where: { $0.googleEventID == event.id && $0.calendar == ref }) {
            return byGoogleID
        }
        if let markedID = SumEventMarker.plannedID(of: event), let session = store.session(markedID), session.calendar == ref {
            if session.origin == .sum || session.googleEventID == event.id {
                return session
            }
        }
        let sumLookupID = event.recurringEventId ?? event.id
        if let plannedID = GoogleEventID.plannedID(fromEventID: sumLookupID),
           let session = store.session(plannedID),
           session.calendar == ref,
           session.origin == .sum {
            return session
        }
        return nil
    }

    /// Restores a deleted `.googleEvent` session when Google Calendar still has it live (for example after
    /// restoring from Google Calendar Trash), as long as the user didn't explicitly delete or unlink it in sum.
    private func restoreIfLiveInGoogle(_ event: GoogleEvent, into existing: PlannedSession, store: PlannedSessionStore, now: Date) {
        guard existing.origin == .googleEvent,
              !existing.isUnlinked,
              !existing.deleteInGoogle,
              CalendarSyncRule.isLinkable(event, now: now),
              let interval = event.interval(),
              !event.isAllDay else { return }
        var restored = existing
        restored.isDeleted = false
        restored.deleteInGoogle = false
        restored.start = interval.start
        restored.end = interval.end
        if let summary = FocusEntry.cleanTask(event.summary) { restored.taskName = summary }
        restored.updatedAt = max(event.updated ?? now, existing.updatedAt.addingTimeInterval(0.001))
        store.applyPulled(.update(restored), to: existing.id)
        if let updated = store.session(existing.id) {
            pushed[existing.id] = planFingerprint(for: updated)
            if let ref = updated.calendar { pushedCalendars[existing.id] = "\(ref.accountID)|\(ref.calendarID)" }
        }
    }

    private func planFingerprint(for session: PlannedSession) -> String {
        GoogleEventWrite.make(for: session, title: title(session), projectName: projectName(session.projectID)).fingerprint
    }

    private func matchesGoogleEvent(_ event: GoogleEvent, _ session: PlannedSession) -> Bool {
        guard let interval = event.interval(), !event.isAllDay else { return false }
        let sameTimes = abs(interval.start.timeIntervalSince(session.start)) < 1 && abs(interval.end.timeIntervalSince(session.end)) < 1
        let remoteTitle = FocusEntry.cleanTask(event.summary)
        let sameTitle = remoteTitle == nil || remoteTitle == session.title(projectNames: FocusEntryStore.shared.projectNames)
        return sameTimes && sameTitle
    }

    private func invalidateCache(for ref: CalendarRef) {
        let prefix = "\(ref.accountID)|\(ref.calendarID)|"
        for key in cache.keys where key.hasPrefix(prefix) {
            cache[key]?.etag = nil
        }
    }

    private func persistPushedState() {
        UserDefaults.standard.set(pushed, forKey: Self.pushedKey)
        UserDefaults.standard.set(pushedCalendars, forKey: Self.pushedCalendarKey)
    }

    /// The Google page of an event, to change it there (sum. only reads other calendars).
    func webLink(_ item: GoogleCalendarItem) -> URL? {
        item.event.htmlLink.flatMap(URL.init(string:))
    }

    // MARK: - Writing sum. to Google, reading Google's edits back

    /// Planned sessions (or entries made from them) changed: sync in a moment, once for a burst of changes.
    func scheduleWrite(after delay: Duration = .seconds(2)) {
        guard isConfigured, !accounts.isEmpty else { return }
        writeTask?.cancel()
        writeTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    /// Reads back Google's edits to sum.'s events, then writes sum.'s changes.
    func sync() async {
        guard isConfigured, !accounts.isEmpty else { return }
        guard !isSyncing else {
            syncAgain = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            syncAgain = false
            await pull()
            await push()
        } while syncAgain
    }

    private func pull() async {
        let store = PlannedSessionStore.shared
        let now = Date()
        var calendarsToReconcile: [CalendarRef] = []
        var anyCalendarChanged = false
        for account in accounts where !account.needsReconnect {
            // sum.'s own calendar, and the calendars of events that sessions follow.
            var calendarIDs = Set(store.sessions.compactMap { $0.source?.calendar.accountID == account.email ? $0.source?.calendar.calendarID : nil })
            if let own = account.sumCalendar { calendarIDs.insert(own.id) }
            let client = client(for: account.email)
            for calendarID in calendarIDs {
                let key = "\(account.email)|\(calendarID)"
                let since = pulledSince[key] ?? now.addingTimeInterval(-86_400)
                do {
                    let changes = try await client.changes(calendarID: calendarID, updatedSince: since.addingTimeInterval(-60), from: now.addingTimeInterval(-7 * 86_400))
                    let ref = CalendarRef(accountID: account.email, calendarID: calendarID)
                    let own = account.sumCalendar?.id == calendarID
                    var needsReconcile = false
                    for event in changes {
                        if applyChange(event, in: ref, tracked: own) {
                            needsReconcile = true
                        }
                    }
                    if own && !changes.isEmpty {
                        invalidateCache(for: ref)
                        anyCalendarChanged = true
                    }
                    if own && needsReconcile {
                        calendarsToReconcile.append(ref)
                    }
                    pulledSince[key] = now
                } catch {
                    fail(error, account: account.email)
                    break
                }
            }
        }
        UserDefaults.standard.set(pulledSince, forKey: Self.pulledKey)

        // When a recurring series was created or modified in Google/Notion Calendar, expand via singleEvents=true
        // for the currently viewed week (if any) and the upcoming 14 days so instances stay in sync everywhere.
        for ref in calendarsToReconcile {
            let client = client(for: ref.accountID)
            let todayStart = Calendar.current.startOfDay(for: now)
            var ranges: [DateInterval] = [DateInterval(start: todayStart, duration: 14 * 86_400)]
            if let viewed = lastViewedRange, !ranges.contains(viewed) {
                ranges.insert(viewed, at: 0)
            }
            for range in ranges {
                do {
                    if case .events(let events, let etag) = try await client.events(calendarID: ref.calendarID, in: range) {
                        if range == lastViewedRange {
                            let cacheKey = Self.cacheKey(ref.accountID, ref.calendarID, range)
                            cache[cacheKey] = CachedEvents(etag: etag, events: events, used: Date())
                        }
                        reconcileTrackedEvents(events, in: ref, range: range)
                        anyCalendarChanged = true
                    }
                } catch {
                    fail(error, account: ref.accountID)
                    break
                }
            }
        }
        persistPushedState()
        if anyCalendarChanged { eventsVersion &+= 1 }
    }

    /// Applies one incremental change from `changes()`. Returns `true` if a recurring master changed in `sum.`'s
    /// calendar and needs a `singleEvents=true` reconciliation.
    @discardableResult
    private func applyChange(_ event: GoogleEvent, in ref: CalendarRef, tracked: Bool) -> Bool {
        let store = PlannedSessionStore.shared
        let now = Date()
        let place = "\(ref.accountID)|\(ref.calendarID)"
        if SumEventMarker.isEntry(event) { return false }
        // An event a session follows, in another calendar: moved, renamed or deleted there.
        if !tracked {
            for session in store.sessions where session.source?.calendar == ref && session.source?.eventID == event.id {
                if event.isCancelled {
                    store.sourceDeleted(session.id)
                } else if let interval = event.interval(), !event.isAllDay {
                    store.follow(session.id, to: interval, title: event.summary)
                }
            }
            return false
        }

        // A cancelled master event in Google/Notion Calendar: remove any upcoming linked instances locally
        // (never pushing DELETE back to Google).
        if event.isCancelled && event.recurringEventId == nil {
            let prefix = "\(event.id)_"
            for session in store.sessions where session.calendar == ref && session.origin == .googleEvent {
                if let gid = session.googleEventID, gid.hasPrefix(prefix), PlannedRules.canEdit(session, at: now) {
                    store.applyPulled(.delete, to: session.id)
                    pushed[session.id] = "deleted"
                }
            }
        }

        // A recurring master event created/edited in Google/Notion Calendar (not a sum.-created series):
        // never link the master itself as a single session; reconcile its expanded instances instead.
        if event.recurrence != nil {
            let existingSumSeries = matchingSession(for: event, in: ref, store: store).flatMap { $0.origin == .sum ? $0 : nil }
            if existingSumSeries == nil {
                return true
            }
        }

        if let session = matchingSession(for: event, in: ref, store: store), session.calendar == ref {
            if session.isDeleted {
                restoreIfLiveInGoogle(event, into: session, store: store, now: now)
                return false
            }
            let pulled = CalendarSyncRule.pulled(event, into: session, now: now)
            if pulled != .nothing {
                store.applyPulled(pulled, to: session.id)
                if let updated = store.session(session.id) {
                    pushed[session.id] = updated.isDeleted ? "deleted" : planFingerprint(for: updated)
                    if !updated.isDeleted { pushedCalendars[session.id] = place }
                }
            } else if !event.isCancelled, session.origin == .googleEvent, pushed[session.id] == nil, matchesGoogleEvent(event, session) {
                pushed[session.id] = planFingerprint(for: session)
                pushedCalendars[session.id] = place
            }
            return false
        }

        if CalendarSyncRule.isLinkable(event, now: now) {
            if case .success(let linked) = store.link(event, in: ref) {
                pushed[linked.id] = planFingerprint(for: linked)
                pushedCalendars[linked.id] = place
            }
        }
        return false
    }

    private func push() async {
        guard preferences.reach != .nothing else { return }
        let store = PlannedSessionStore.shared
        let now = Date()
        let records = await FocusEntryStore.shared.loadEntries(in: DateInterval(start: now.addingTimeInterval(-31 * 86_400), end: now.addingTimeInterval(60)))
        let exited = Set(SharedTimerSync.shared.exitedOccurrences)
        var mutatedCalendars: Set<CalendarRef> = []
        for session in store.all {
            guard let ref = session.calendar, let account = account(ref.accountID), !account.needsReconnect else { continue }
            // sum. writes only to its own calendar; a session from before it existed moves there once it does.
            guard isSumCalendar(ref) else { continue }
            let client = client(for: account.email)
            let eventID = session.googleEventID ?? GoogleEventID.forPlanned(session.id)
            let place = "\(ref.accountID)|\(ref.calendarID)"
            do {
                if session.isDeleted {
                    if session.isUnlinked {
                        guard pushed[session.id] != "unlinked" else { continue }
                        do {
                            try await client.patchMarker(calendarID: ref.calendarID, eventID: eventID, properties: SumEventMarker.unlinked)
                            mutatedCalendars.insert(ref)
                        } catch GoogleAPIError.notFound, GoogleAPIError.gone {}
                        pushed[session.id] = "unlinked"
                    } else if session.deleteInGoogle {
                        // Only explicit deletions made in sum. ever delete the Google Calendar event.
                        do {
                            try await client.delete(calendarID: ref.calendarID, eventID: eventID)
                            mutatedCalendars.insert(ref)
                        } catch GoogleAPIError.notFound, GoogleAPIError.gone {}
                        pushed[session.id] = "deleted"
                        store.clearDeleteInGoogle(session.id)
                    } else {
                        // Deletion originated in Google (or an older tombstone): never delete Google's event.
                        pushed[session.id] = "deleted"
                    }
                    continue
                }
                if session.origin == .sum, let before = pushedCalendars[session.id], before != place {
                    // Moved to another account's "sum.": the event leaves the old calendar and is written afresh.
                    let parts = before.split(separator: "|", maxSplits: 1).map(String.init)
                    if parts.count == 2, let old = self.account(parts[0]), !old.needsReconnect, old.sumCalendar?.id == parts[1] {
                        do {
                            try await self.client(for: old.email).delete(calendarID: parts[1], eventID: eventID)
                        } catch GoogleAPIError.notFound, GoogleAPIError.gone, GoogleAPIError.forbidden {}
                    }
                    pushed[session.id] = nil
                    pushedCalendars[session.id] = nil
                }
                switch desired(session, records: records, exited: exited, now: now) {
                case .nothing:
                    break
                case .write(let write):
                    if pushed[session.id] != write.fingerprint {
                        // For an upcoming Google/Notion-origin event this device hasn't seen before, check Google
                        // first so we never send a pointless PATCH that would detach a recurring instance or
                        // clobber a newer Google/Notion edit.
                        if session.origin == .googleEvent && pushed[session.id] == nil && session.end > now {
                            let remote = try await client.event(calendarID: ref.calendarID, eventID: eventID)
                            if remote.isCancelled || remote.marker[SumEventMarker.session] == "0" {
                                if PlannedRules.canEdit(session, at: now) {
                                    store.applyPulled(.delete, to: session.id)
                                    pushed[session.id] = "deleted"
                                } else {
                                    store.forgetCalendar(of: session.id)
                                }
                                continue
                            }
                            if matchesGoogleEvent(remote, session) {
                                pushed[session.id] = write.fingerprint
                                pushedCalendars[session.id] = place
                                continue
                            }
                            if let remoteUpdated = remote.updated, remoteUpdated > session.updatedAt {
                                let pulled = CalendarSyncRule.pulled(remote, into: session, now: now)
                                if pulled != .nothing {
                                    store.applyPulled(pulled, to: session.id)
                                    if let updated = store.session(session.id) {
                                        pushed[session.id] = updated.isDeleted ? "deleted" : planFingerprint(for: updated)
                                        if !updated.isDeleted { pushedCalendars[session.id] = place }
                                    }
                                    continue
                                }
                            }
                        }
                        try await upsert(write, eventID: eventID, session: session, ref: ref, client: client)
                        pushed[session.id] = write.fingerprint
                        pushedCalendars[session.id] = place
                        mutatedCalendars.insert(ref)
                    }
                case .remove:
                    if pushed[session.id] != "missed" {
                        do {
                            try await client.delete(calendarID: ref.calendarID, eventID: eventID)
                            mutatedCalendars.insert(ref)
                        } catch GoogleAPIError.notFound, GoogleAPIError.gone {}
                        pushed[session.id] = "missed"
                    }
                }
                try await pushOccurrences(of: session, eventID: eventID, ref: ref, records: records, exited: exited, client: client, now: now)
            } catch GoogleAPIError.notFound where session.origin == .sum && pushedCalendars[session.id] != place {
                // Not in this calendar yet (never written there): written afresh. A deletion made in Google arrives
                // as "gone", or through the changes feed, instead.
                pushed[session.id] = nil
                if case .write(let write) = desired(session, records: records, exited: exited, now: now) {
                    do {
                        try await upsert(write, eventID: eventID, session: session, ref: ref, client: client)
                        pushed[session.id] = write.fingerprint
                        pushedCalendars[session.id] = place
                        mutatedCalendars.insert(ref)
                    } catch {
                        fail(error, account: account.email)
                    }
                }
            } catch GoogleAPIError.notFound, GoogleAPIError.gone {
                // Deleted in Google: an upcoming session goes with it; one that ran keeps its entry, unwritten.
                if PlannedRules.canEdit(session, at: now) {
                    store.applyPulled(.delete, to: session.id)
                    pushed[session.id] = "deleted"
                } else {
                    store.forgetCalendar(of: session.id)
                }
            } catch {
                fail(error, account: account.email)
            }
        }
        for ref in mutatedCalendars { invalidateCache(for: ref) }
        if preferences.reach == .plannedAndEntries { await pushEntries(records, now: now) }
        let known = Set(store.all.map(\.id))
        pushed = pushed.filter { known.contains(String($0.key.split(separator: "@").first ?? "")) }
        pushedCalendars = pushedCalendars.filter { known.contains($0.key) }
        persistPushedState()
    }

    /// A new event under the session's own ID (another device may have made it already: then it is updated, and
    /// brought back if it was deleted), or an update of the event.
    private func upsert(_ write: GoogleEventWrite, eventID: String, session: PlannedSession, ref: CalendarRef, client: GoogleCalendarClient) async throws {
        if session.origin == .sum, pushed[session.id] == nil {
            var insert = write
            insert.id = eventID
            do {
                try await client.insert(calendarID: ref.calendarID, event: insert)
                return
            } catch GoogleAPIError.conflict {
                var restore = write
                restore.status = "confirmed"
                try await client.patch(calendarID: ref.calendarID, eventID: eventID, event: restore)
                return
            }
        }
        try await client.patch(calendarID: ref.calendarID, eventID: eventID, event: write)
    }

    private enum Desired {
        case nothing
        case write(GoogleEventWrite)
        case remove
    }

    /// What Google should show for `session`'s own event: the plan while it is to come or running (a series always);
    /// once a one-off is over, as chosen in Settings: the plan with its outcome marked, or rewritten with what ran,
    /// and a missed one marked, left, or removed. One over for more than a month is left alone.
    private func desired(_ session: PlannedSession, records: [ActivityRecord], exited: Set<String>, now: Date) -> Desired {
        let plan = GoogleEventWrite.make(for: session, title: title(session), projectName: projectName(session.projectID))
        if session.isRecurring || session.end > now { return .write(plan) }
        if session.end < now.addingTimeInterval(-31 * 86_400) { return pushed[session.id] == nil ? .write(plan) : .nothing }
        let occurrence = PlannedOccurrence(session: session, key: PlannedSession.onceKey, interval: session.interval)
        return result(PlannedOutcome.of(occurrence, records: records, exited: exited, now: now), plan: plan, session: session, isInstance: false)
    }

    /// The write for an occurrence that is over, as Settings say.
    private func result(_ outcome: PlannedOutcome, plan: GoogleEventWrite, session: PlannedSession, isInstance: Bool) -> Desired {
        if outcome.status == .missed {
            switch preferences.missed {
            case .mark: return .write(plan.marked(outcome, title: title(session)))
            case .leave: return .write(plan)
            case .delete: return .remove
            }
        }
        switch preferences.afterRun {
        case .markResult:
            return .write(plan.marked(outcome, title: title(session)))
        case .rewrite:
            let ran = GoogleEventWrite.make(for: session, interval: outcome.actual ?? outcome.planned, title: title(session), projectName: projectName(session.projectID), isInstance: isInstance)
            return .write(ran)
        }
    }

    /// A series' occurrences of the last two weeks that are over: each instance written as Settings say.
    private func pushOccurrences(of session: PlannedSession, eventID: String, ref: CalendarRef, records: [ActivityRecord], exited: Set<String>, client: GoogleCalendarClient, now: Date) async throws {
        guard session.isRecurring, session.origin == .sum else { return }
        let window = DateInterval(start: now.addingTimeInterval(-14 * 86_400), end: now)
        for occurrence in session.occurrences(in: window) where occurrence.phase(at: now) == .ended {
            let plan = GoogleEventWrite.make(for: session, interval: occurrence.interval, title: title(session), projectName: projectName(session.projectID), isInstance: true)
            let instanceID = GoogleEventID.instance(of: eventID, start: occurrence.start)
            let outcome = PlannedOutcome.of(occurrence, records: records, exited: exited, now: now)
            do {
                switch result(outcome, plan: plan, session: session, isInstance: true) {
                case .nothing:
                    continue
                case .write(let body):
                    // An instance never written keeps the series' plan: nothing to send for that.
                    guard pushed[occurrence.id] != body.fingerprint, !(pushed[occurrence.id] == nil && body == plan) else { continue }
                    try await client.patch(calendarID: ref.calendarID, eventID: instanceID, event: body)
                    pushed[occurrence.id] = body.fingerprint
                case .remove:
                    guard pushed[occurrence.id] != "missed" else { continue }
                    try await client.delete(calendarID: ref.calendarID, eventID: instanceID)
                    pushed[occurrence.id] = "missed"
                }
            } catch GoogleAPIError.notFound, GoogleAPIError.gone {
                pushed[occurrence.id] = "gone"
            }
        }
    }

    // MARK: - Entries to Google

    private static let pushedEntriesKey = "io.sum.google.pushedEntries"

    /// Focus entries of the last two weeks (not planned ones: their session's event stands for them), written to the
    /// default account's "sum." calendar when Settings say entries reach Google. Edits follow; deletions remove them.
    private func pushEntries(_ records: [ActivityRecord], now: Date) async {
        let ref = calendarForNewSessions ?? defaultCalendar.flatMap { account($0.accountID)?.sumCalendarRef } ?? writableCalendars.first.map { $0.account.ref($0.calendar) }
        guard let ref, let account = account(ref.accountID), !account.needsReconnect else { return }
        let client = client(for: account.email)
        var written = UserDefaults.standard.dictionary(forKey: Self.pushedEntriesKey) as? [String: String] ?? [:]
        let since = now.addingTimeInterval(-14 * 86_400)
        var seen: Set<String> = []
        for record in records where record.startDate >= since && PlannedLink.parse(record.id) == nil {
            seen.insert(record.id)
            let eventID = GoogleEventID.forEntry(record.id)
            do {
                if record.endDate.timeIntervalSince(record.startDate) < 1 {
                    // Deleted in sum.
                    guard let state = written[record.id], state != "deleted" else { continue }
                    do { try await client.delete(calendarID: ref.calendarID, eventID: eventID) } catch GoogleAPIError.notFound, GoogleAPIError.gone {}
                    written[record.id] = "deleted"
                    continue
                }
                let body = GoogleEventWrite.entry(
                    id: record.id,
                    title: FocusEntry.displayTask(of: record) ?? "Focus",
                    interval: DateInterval(start: record.startDate, end: record.endDate),
                    projectName: projectName(record.projectID)
                )
                guard written[record.id] != body.fingerprint else { continue }
                if written[record.id] == nil {
                    var insert = body
                    insert.id = eventID
                    do {
                        try await client.insert(calendarID: ref.calendarID, event: insert)
                    } catch GoogleAPIError.conflict {
                        var restore = body
                        restore.status = "confirmed"
                        try await client.patch(calendarID: ref.calendarID, eventID: eventID, event: restore)
                    }
                } else {
                    try await client.patch(calendarID: ref.calendarID, eventID: eventID, event: body)
                }
                written[record.id] = body.fingerprint
            } catch {
                fail(error, account: account.email)
                break
            }
        }
        written = written.filter { seen.contains($0.key) }
        UserDefaults.standard.set(written, forKey: Self.pushedEntriesKey)
    }

    private func title(_ session: PlannedSession) -> String {
        session.title(projectNames: FocusEntryStore.shared.projectNames)
    }

    private func projectName(_ id: String?) -> String? {
        id.flatMap { FocusEntryStore.shared.project($0)?.name }
    }

    // MARK: - Activation and errors

    private func observeActivation() {
        guard activationToken == nil else { return }
        #if os(macOS)
        let name = NSApplication.didBecomeActiveNotification
        #else
        let name = UIApplication.didBecomeActiveNotification
        #endif
        activationToken = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let service = GoogleCalendarService.shared
                if let range = service.lastViewedRange {
                    Task { await service.refresh(range: range) }
                } else {
                    service.scheduleWrite(after: .seconds(1))
                }
            }
        }
    }

    private func fail(_ error: Error, account email: String) {
        if case GoogleOAuthError.invalidGrant = error, var account = account(email) {
            account.needsReconnect = true
            save(account)
        }
        if case GoogleAPIError.unauthorized = error, var account = account(email) {
            account.needsReconnect = true
            save(account)
        }
        problem = Self.describe(error)
        Self.logger.error("Google Calendar (\(email, privacy: .private)): \(String(describing: error), privacy: .public)")
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case GoogleOAuthError.invalidGrant, GoogleAPIError.unauthorized:
            return "Google signed sum. out. Connect the account again."
        case GoogleOAuthError.denied:
            return "Google didn't allow access. Check that your account is a test user of the project."
        case GoogleOAuthError.badResponse(let message):
            return "Google: \(message)"
        case GoogleAPIError.forbidden(let message):
            return message.isEmpty ? "Google refused. Is the Calendar API enabled in your project?" : "Google: \(message)"
        case GoogleAPIError.rateLimited:
            return "Google asked sum. to slow down. It tries again later."
        case let error as URLError:
            return "Couldn't reach Google (\(error.localizedDescription))."
        default:
            return "Google Calendar: \(error.localizedDescription)"
        }
    }
}
