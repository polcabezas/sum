import Foundation
import SwiftData
import SumCore

/// Focus sessions, Toggl style: a timer that runs until stopped, or for a length or until a time. sum. is focused
/// while one runs, and on the Mac it blocks apps and sites unless blocking is off for that session (the Block chip).
///
/// A session holds entries: typing a new task mid-session ends one entry and starts the next at the same instant,
/// without ending the session (see `RunningEntry`). Each entry is saved as one focus record when it ends.
///
/// Blocking is kept apart from the timer. The timer records what you do: it can always be stopped, switched or
/// edited. Blocking comes from two kinds:
/// - Soft: a timer that runs until stopped, with Block on. It blocks while it runs; stopping it ends blocking.
/// - Committed: a planned session that blocks, a timer started for a set time with Block on ("Lock until…"), or a
///   scheduled block (Mac). It blocks from its start to its end whatever happens to the timer: stopping the entry
///   doesn't lift it (except a locked timer stopped within 15 s, a mistaken start), and only Emergency Exit ends it
///   sooner (`commitments`, `scheduledUntil`, `isLocked`).
///
/// Shared: there is one timer across every device (`SharedTimerSync`). Each change here goes to the hub, and a
/// change made on another device is taken up here (`adopt`), so a stop on one stops them all.
@MainActor
@Observable
public final class FocusTimerController {
    public static let shared = FocusTimerController()

    /// The last Block choice, shared with the entry bar's `@AppStorage`. On unless turned off.
    public static let blocksAppsKey = "io.sum.focus.blocksApps"
    public static var rememberedBlocksApps: Bool {
        get { UserDefaults.standard.object(forKey: blocksAppsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: blocksAppsKey) }
    }

    private var _activeFocusID: String?
    public private(set) var activeFocusID: String? {
        get { DemoMode.shared.isActive ? DemoMode.shared.timer?.sessionID : _activeFocusID }
        set { _activeFocusID = newValue }
    }
    /// Sessions have no modes: one kind of session.
    public let title = "Focus"
    /// Focus time counts as work.
    public let categoryID = DefaultCatalog.engineeringID
    /// When the session began.
    private var _startDate: Date?
    public private(set) var startDate: Date? {
        get { DemoMode.shared.isActive ? DemoMode.shared.timer?.startDate : _startDate }
        set { _startDate = newValue }
    }
    /// The session's own end, from its length or Until time; nil while it runs until stopped.
    private var _endDate: Date?
    public private(set) var endDate: Date? {
        get { DemoMode.shared.isActive ? DemoMode.shared.timer?.endDate : _endDate }
        set { _endDate = newValue }
    }
    /// While a scheduled block runs (Mac), when it ends. Committed: it blocks whether or not a timer runs.
    public private(set) var scheduledUntil: Date?
    /// Whether the timer blocks apps and sites while it runs (soft blocking). A timer started by a plan or a
    /// scheduled block has this off: its commitment does the blocking, until its own end.
    public private(set) var blocksApps = true
    /// The entry the session is on now.
    private var _entry: RunningEntry?
    public private(set) var entry: RunningEntry? {
        get { DemoMode.shared.isActive ? DemoMode.shared.timer?.entry : _entry }
        set { _entry = newValue }
    }
    /// Planned sessions and locked timers in progress, whether or not the timer still runs. Shared with every
    /// device through the shared timer.
    private var _commitments: [FocusCommitment] = []
    public private(set) var commitments: [FocusCommitment] {
        get { DemoMode.shared.isActive ? (DemoMode.shared.timer?.commitments ?? []) : _commitments }
        set { _commitments = newValue }
    }
    /// Whether the current owning device is actively in front of the user or has gone away (slept, locked, shut down).
    public private(set) var ownerState: SharedTimer.OwnerState?
    /// Last confirmed real work activity on the owning device.
    public private(set) var ownerLastActiveAt: Date?
    /// Last time the user explicitly confirmed "still working / keep running" on a stale/overnight check.
    public private(set) var confirmedAt: Date?
    /// Non-nil when the running open-ended timer looks stale/forgotten and needs user confirmation.
    public private(set) var staleAssessment: StaleTimer.Assessment?
    /// Prevents hammering `/v1/timer` on every heartbeat when refreshing `ownerLastActiveAt`.
    @ObservationIgnored private var lastHeartbeatSharedAt: Date = .distantPast
    /// Dismissed for the current foreground session until the user taps Stop or re-opens the app.
    @ObservationIgnored private var staleDismissedForEntryID: String?

    /// One timer per session, firing once at its end. Nothing ticks: views work the time out while on screen.
    @ObservationIgnored private var timer: Timer?
    /// Fires at the next commitment's start or end.
    @ObservationIgnored private var commitmentTimer: Timer?
    private static let commitmentsKey = "io.sum.focus.commitments"
    /// Shared with every device: the last stop, and planned occurrences ended by Emergency Exit.
    @ObservationIgnored private var lastStop: SharedTimer.Stop?
    @ObservationIgnored private var exitedOccurrences: [String] = []
    /// What the timer's own blocking, and the scheduled block, let through: chosen before they began.
    @ObservationIgnored private var allowed: [String]?
    @ObservationIgnored private var scheduledAllowed: [String]?
    private static let appliedStopKey = "io.sum.sharedTimer.appliedStop"

    private init() {
        exitedOccurrences = SharedTimerSync.shared.exitedOccurrences
        lastStop = SharedTimerSync.shared.last?.lastStop
        ownerState = SharedTimerSync.shared.last?.ownerState
        ownerLastActiveAt = SharedTimerSync.shared.last?.ownerLastActiveAt
        confirmedAt = SharedTimerSync.shared.last?.confirmedAt
        let saved = UserDefaults.standard.data(forKey: Self.commitmentsKey)
            .flatMap { try? JSONDecoder().decode([FocusCommitment].self, from: $0) } ?? []
        commitments = FocusCommitment.merged(saved, SharedTimerSync.shared.last?.commitments ?? [], at: Date())
        restoreActiveSessionIfAny()
        if !commitments.isEmpty {
            armCommitmentTimer()
            syncBlocker()
        }
    }

    // MARK: - State

    public var isRunning: Bool {
        activeFocusID != nil && startDate != nil
    }

    public var isOpenEnded: Bool { isRunning && endDate == nil }

    public var isScheduled: Bool { scheduledUntil.map { $0 > Date() } ?? false }

    public var entryStart: Date? { entry?.start }
    public var taskName: String? { entry?.taskName }
    public var projectID: String? { entry?.projectID }
    /// The apps and sites the running entry uses for learning.
    public var learning: [String]? { entry?.learning }
    /// Whether the running entry is declared off-screen work (reading, paper, whiteboard).
    public var isOffScreen: Bool { entry?.offScreen == true }

    /// The keys (`LearningApps`) of the apps blocking lets through for the running entry.
    public var openApps: Set<String> {
        guard isRunning, isBlocking else { return [] }
        var blocks = activeCommitments.filter(\.blocksApps).map(\.allowed)
        if isSoftBlocking { blocks.append(allowed) }
        if isScheduled { blocks.append(scheduledAllowed) }
        return FocusCommitment.openApps(for: learning, in: blocks)
    }

    /// Commitments in progress now.
    public var activeCommitments: [FocusCommitment] {
        let now = Date()
        return commitments.filter { $0.isActive(at: now) }
    }

    /// The planned session in progress, whether or not its entry still runs.
    public var plannedCommitment: FocusCommitment? { activeCommitments.first { $0.kind == .planned } }
    public var plannedOccurrenceID: String? { plannedCommitment?.occurrenceID }

    /// The commitment holding blocking on now, the one that ends last.
    public var lock: FocusCommitment? {
        activeCommitments.filter(\.blocksApps).max { $0.end < $1.end }
    }

    /// When committed blocking lifts (a planned session, locked timer or scheduled block): until then only
    /// Emergency Exit ends it. nil when nothing committed blocks. Stopping the timer doesn't change it.
    public var lockedUntil: Date? {
        [lock?.end, scheduledUntil.flatMap { $0 > Date() ? $0 : nil }].compactMap { $0 }.max()
    }

    /// Committed blocking is on: it can't be turned off, shortened or quit, except by Emergency Exit. The timer
    /// itself stays free.
    public var isLocked: Bool { lockedUntil != nil }

    /// Soft blocking: the running timer's own Block, lifted when it stops.
    public var isSoftBlocking: Bool { isRunning && blocksApps }

    /// Blocking now, committed or soft.
    public var isBlocking: Bool { isLocked || isSoftBlocking }

    /// When blocking ends; nil while it is off, or on with no end (a timer with Block on that runs until stopped).
    public var blockingUntil: Date? {
        guard isBlocking else { return nil }
        if isSoftBlocking, endDate == nil { return nil }
        return [lockedUntil, isSoftBlocking ? endDate : nil].compactMap { $0 }.max()
    }

    /// Whether the running entry is the one tracking `commitment` (its first entry, or one started again for it).
    public func isTracking(_ commitment: FocusCommitment) -> Bool {
        guard isRunning, let id = entry?.id else { return false }
        if let entryID = commitment.entryID { return id == entryID || id.hasPrefix(entryID + ".") }
        return id == commitment.id
    }

    /// When the running entry is due to end: its own length or Until time, or the end of the planned session it
    /// tracks (whose entry has no end itself, so it can stop early). nil while it runs with no deadline.
    public var entryDeadline: Date? {
        guard isRunning else { return nil }
        return endDate ?? activeCommitments.filter { isTracking($0) }.map(\.end).max()
    }

    // MARK: - Restoring

    public func restoreActiveSessionIfAny() {
        let context = SumStore.shared.container.mainContext
        let descriptor = FetchDescriptor<FocusSessionStateModel>(
            predicate: #Predicate { $0.isActive == true },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        guard let active = (try? context.fetch(descriptor))?.first else { return }

        activeFocusID = active.focusID
        startDate = active.startDate
        endDate = active.isOpenEnded ? nil : active.startDate.addingTimeInterval(active.targetDuration)
        blocksApps = active.blocksApps
        // Sessions saved before entries existed are one entry, under the session's own ID.
        entry = RunningEntry(
            id: active.entryID ?? active.focusID,
            start: active.entryStartDate ?? active.startDate,
            taskName: active.taskName,
            projectID: active.projectID,
            owner: Self.savedOwner(of: active.entryID ?? active.focusID),
            learning: LearningApps.names(stored: active.learningApps),
            offScreen: active.offScreen ? true : nil
        )
        allowed = LearningApps.names(stored: active.allowedApps)

        // A session that ran out while the app was closed ends at its end time.
        if let end = endDate, end <= Date() {
            stopSession(endingAt: end)
            return
        }
        armEndTimer()
        syncBlocker()
    }

    // MARK: - Starting

    /// Starts a session on `task` in `projectID`: until stopped when `end` is nil, else until `end`.
    /// `blocksApps` nil uses the remembered choice. With an end and Block on it is a commitment: blocking holds
    /// until that end even if the timer is stopped sooner. Whatever ran before is stopped and saved; a commitment
    /// in progress keeps blocking.
    public func start(task: String? = nil, projectID: String? = nil, learning: [String]? = nil, offScreen: Bool? = nil, until end: Date? = nil, blocksApps: Bool? = nil) {
        if isRunning { stopSession() }
        let resolvedOffScreen = offScreen ?? FocusEntryStore.shared.project(projectID)?.defaultsOffScreen
        begin(id: UUID().uuidString, task: task, projectID: projectID, learning: learning, offScreen: resolvedOffScreen, until: end, blocksApps: blocksApps)
    }

    private func begin(id focusID: String, task: String?, projectID: String?, learning: [String]? = nil, offScreen: Bool? = nil, until end: Date?, blocksApps: Bool?) {
        let now = Date()
        let end = end.map { max($0, now.addingTimeInterval(60)) }
        let blocks = blocksApps ?? Self.rememberedBlocksApps
        let first = RunningEntry(id: focusID, start: now, taskName: task, projectID: projectID,
                                 owner: .init(id: DeviceIdentity.currentID, name: DeviceIdentity.currentName, kind: DeviceIdentity.currentKind),
                                 learning: learning,
                                 offScreen: offScreen == true ? true : nil)
        // Blocking lets these through for the entry: picked now, before it begins.
        allowed = blocks ? first.learning : nil

        let model = FocusSessionStateModel(
            focusID: focusID,
            title: title,
            categoryID: categoryID,
            deviceID: DeviceIdentity.currentID,
            deviceName: DeviceIdentity.currentName,
            startDate: now,
            targetDuration: end.map { $0.timeIntervalSince(now) } ?? 0,
            isActive: true,
            isBreak: false
        )
        model.isOpenEnded = end == nil
        model.blocksApps = blocks
        model.allowedApps = LearningApps.stored(allowed)
        Self.write(first, to: model)

        let context = SumStore.shared.container.mainContext
        context.insert(model)
        try? context.save()

        activeFocusID = focusID
        startDate = now
        endDate = end
        self.blocksApps = blocks
        entry = first
        ownerState = .active
        ownerLastActiveAt = now
        confirmedAt = nil
        staleAssessment = nil
        staleDismissedForEntryID = nil
        lastHeartbeatSharedAt = now
        if let end, blocks {
            add(FocusCommitment(id: focusID, kind: .lockedTimer, start: now, end: end, blocksApps: true, taskName: task, projectID: projectID, allowed: allowed))
        }
        armEndTimer()
        syncBlocker()
        share()
    }

    /// Starts a session of `minutes`, e.g. a 2 h block from a shortcut.
    public func start(minutes: Int, task: String? = nil, projectID: String? = nil, blocksApps: Bool? = nil) {
        start(task: task, projectID: projectID, until: Date().addingTimeInterval(TimeInterval(minutes) * 60), blocksApps: blocksApps)
    }

    // MARK: - While running

    /// Moves on to another task without ending the session (a timed session keeps its end). The running entry
    /// ends here and a new one starts, unless it has no label yet or only just started: then it is relabelled.
    public func switchTask(to task: String?, projectID: String?, learning: [String]? = nil, offScreen: Bool? = nil, at date: Date = Date()) {
        guard isRunning, var current = entry else { return }
        let resolvedOffScreen = offScreen ?? (projectID != current.projectID ? FocusEntryStore.shared.project(projectID)?.defaultsOffScreen : nil)
        switch current.switchTo(task: task, projectID: projectID, learning: learning, offScreen: resolvedOffScreen, at: date) {
        case .unchanged:
            return
        case .relabelled:
            break
        case let .split(finished, end):
            save(finished, endingAt: end)
        }
        entry = current
        ownerLastActiveAt = date
        persist()
    }

    /// Renames the running entry and sets its project, without starting a new one: editing it, as the iPhone's
    /// entry sheet does (typing a new task in the bar switches task instead).
    public func relabel(task: String?, projectID: String?) {
        guard isRunning, var current = entry else { return }
        let task = FocusEntry.cleanTask(task)
        guard current.taskName != task || current.projectID != projectID else { return }
        current.taskName = task
        current.projectID = projectID
        entry = current
        persist()
    }

    /// Changes the running entry's project, without splitting it.
    public func setProject(_ projectID: String?) {
        guard isRunning, var current = entry, current.projectID != projectID else { return }
        current.projectID = projectID
        entry = current
        persist()
    }

    /// Sets the apps and sites the running entry uses for learning, for all of it: visits already tracked follow.
    /// A block in progress keeps blocking one added now.
    public func setLearning(_ names: [String]) {
        let names = LearningApps.clean(names)
        guard isRunning, var current = entry, current.learning != names else { return }
        current.learning = names
        entry = current
        persist()
        SumStore.shared.checkEntryLabels()
    }

    /// Toggles intentional off-screen work (reading, paper, whiteboard) on the running entry.
    public func setOffScreen(_ on: Bool) {
        guard isRunning, var current = entry else { return }
        let normalized: Bool? = on ? true : nil
        guard current.offScreen != normalized else { return }
        current.offScreen = normalized
        if on { confirmedAt = Date(); staleAssessment = nil }
        entry = current
        persist()
    }

    /// Sets blocking for the next session. It's chosen before a session starts and holds until it ends: while
    /// one runs the change is refused. Returns whether the setting is now `on`.
    @discardableResult
    public func setBlocking(_ on: Bool) -> Bool {
        guard !isRunning else { return on == blocksApps }
        Self.rememberedBlocksApps = on
        return true
    }

    /// The earliest the running entry may start: when this device's previous entry ended.
    public var earliestEntryStart: Date {
        guard let entry else { return .distantPast }
        return FocusEntryStore.shared.latestEntryEnd(before: entry.start, excluding: entry.id) ?? .distantPast
    }

    /// Moves the running entry's start (the timer's edit popover), never over the previous entry and never into
    /// the future. Moving the first entry moves the session's start with it.
    public func moveEntryStart(to date: Date) {
        guard isRunning, var current = entry else { return }
        let start = min(max(date, earliestEntryStart), Date().addingTimeInterval(-1))
        guard start != current.start else { return }
        current.start = start
        entry = current
        if current.id == activeFocusID || start < (startDate ?? start) { startDate = start }
        persist()
        syncBlocker()
    }

    /// Snapshot of a focus session that was automatically stopped when this Mac went idle or asleep.
    /// Kept in memory by `IdlePrompt` while the Mac is awake so the user can opt-in to recover or resume it.
    public struct AutoStoppedSession: Equatable, Sendable {
        public var sessionID: String
        public var sessionStart: Date
        public var entry: RunningEntry
        public var stoppedAt: Date
        public var originalEndDate: Date?
        public var blocksApps: Bool
        public var allowed: [String]?
    }

    /// Whether this Mac currently owns the running focus entry and should auto-stop it on idle or sleep.
    /// Entries with no owner (older versions) default to owned by this Mac; iPhone/iPad-started entries do not.
    public var isOwnedByThisMac: Bool {
        guard isRunning, let entry else { return false }
        guard let owner = entry.owner else { return true }
        return owner.id == DeviceIdentity.currentID
    }

    /// Claims ownership of a running entry when the user is actively using this Mac (either another Mac owned it,
    /// or the previous owner went away on sleep/shutdown/iPhone). Periodically refreshes `ownerLastActiveAt`.
    /// Never overwrites `.away` while a stale/overnight recovery check is pending or triggers.
    public func claimOwnershipIfActive() {
        guard isRunning, var current = entry, staleAssessment == nil else { return }
        if ownerState == .away, checkStaleTimer() != nil { return }
        let now = Date()
        let me = RunningEntry.Owner(id: DeviceIdentity.currentID, name: DeviceIdentity.currentName, kind: DeviceIdentity.currentKind)
        let ownerChanged = current.owner?.id != me.id
        let wasAway = ownerState != .active
        let shouldClaim = ownerChanged && (current.owner == nil || current.owner?.kind == .mac || ownerState == .away)
        if shouldClaim {
            current.owner = me
            entry = current
            ownerState = .active
            ownerLastActiveAt = now
            lastHeartbeatSharedAt = now
            persist()
        } else if current.owner?.id == me.id && (wasAway || now.timeIntervalSince(lastHeartbeatSharedAt) >= 120) {
            ownerState = .active
            ownerLastActiveAt = now
            lastHeartbeatSharedAt = now
            share()
        }
    }

    /// Called on Mac sleep, screen lock, shutdown, or Quit-keeping-timer: does NOT stop the timer, instead records
    /// when this Mac stopped having input and releases active ownership so another Mac or active iPhone can take over.
    /// Leaves timers owned by another active device (e.g., iPhone/iPad or another Mac) untouched.
    public func yieldOwnershipOnAway(at lastActiveDate: Date, flushSync: Bool = false) {
        guard isRunning, isOwnedByThisMac else { return }
        let clamped = min(max(entry?.start ?? lastActiveDate, lastActiveDate), Date())
        ownerState = .away
        ownerLastActiveAt = max(ownerLastActiveAt ?? clamped, clamped)
        share()
        if flushSync { SharedTimerSync.shared.flushPendingSync(timeout: 1.5) }
    }

    /// Called on iPhone/iPad when a Work or Learning app runs while no Mac is active: keeps the timer's work heartbeat
    /// fresh and claims mobile ownership without letting Leisure/WhatsApp reset the work clock.
    /// Only runs when `SharedTimerSync.shared.isCurrent` so background Shortcuts never resurrect a timer stopped elsewhere.
    public func noteMobileWorkActivity(at date: Date = Date()) {
        guard isRunning, SharedTimerSync.shared.isCurrent, staleAssessment == nil, var current = entry else { return }
        let now = min(date, Date())
        guard ownerState == .away || current.owner?.kind != .mac else { return }
        let me = RunningEntry.Owner(id: DeviceIdentity.currentID, name: DeviceIdentity.currentName, kind: DeviceIdentity.currentKind)
        let changed = current.owner?.id != me.id || ownerState != .active || now.timeIntervalSince(lastHeartbeatSharedAt) >= 120
        guard changed else { return }
        current.owner = me
        entry = current
        ownerState = .active
        ownerLastActiveAt = now
        lastHeartbeatSharedAt = now
        persist()
    }

    /// Evaluates whether the running open-ended timer looks forgotten (overnight, Mac away, long silence, or
    /// off-task mobile use) and surfaces `staleAssessment` for the recovery sheet.
    @discardableResult
    public func checkStaleTimer(force: Bool = false, now: Date = Date()) -> StaleTimer.Assessment? {
        guard isRunning, let current = entry, endDate == nil else {
            staleAssessment = nil
            return nil
        }
        if !force, staleDismissedForEntryID == current.id { return staleAssessment }
        let context = SumStore.shared.container.mainContext
        let since = current.start.addingTimeInterval(-60)
        let focusBundle = FocusEntry.bundleID
        let recent = ((try? context.fetch(FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.endDate > since && $0.bundleID != focusBundle && $0.isSampleData == false }
        ))) ?? []).map { $0.toRecord() }
        let awaySince = ownerState == .away ? ownerLastActiveAt : nil
        let evidence = StaleTimer.Evidence.from(
            records: recent,
            categories: SumStore.shared.allCategoryDescriptors(),
            entryStart: current.start,
            awaySince: awaySince,
            now: now
        )
        let assessment = StaleTimer.evaluate(
            entry: current,
            endDate: endDate,
            ownerState: ownerState,
            ownerLastActiveAt: ownerLastActiveAt,
            confirmedAt: confirmedAt,
            evidence: evidence,
            now: now
        )
        let previous = staleAssessment
        staleAssessment = assessment
        if assessment != nil {
            NotificationManager.shared.evaluateOffTaskMobileNudge(assessment: assessment)
        }
        if (previous == nil) != (assessment == nil) {
            #if os(iOS)
            LiveActivityManager.shared.sync()
            #endif
        }
        return assessment
    }

    /// Ends a stale running timer at `endDate` (e.g., last real work activity or adjusted dial time).
    public func resolveStaleEnd(at endDate: Date, offScreenConfirmed: Bool = false) {
        guard let current = entry else { staleAssessment = nil; return }
        let now = Date()
        let effectiveEnd = min(max(current.start, endDate), now)
        let fullSpan = SumStore.span(current.start, now)
        staleAssessment = nil
        staleDismissedForEntryID = nil
        stopSession(saveRecord: true, endingAt: effectiveEnd, offScreenConfirmed: offScreenConfirmed)
        SumStore.shared.checkEntryLabels(forceFor: [fullSpan])
    }

    /// Confirms the user is still working (optionally switching to Off-screen mode) and silences the stale prompt.
    public func confirmStillRunning(asOffScreen: Bool = true) {
        guard isRunning, var current = entry else { staleAssessment = nil; return }
        let now = Date()
        confirmedAt = now
        if asOffScreen { current.offScreen = true }
        entry = current
        staleAssessment = nil
        staleDismissedForEntryID = nil
        persist()
    }

    public func dismissStalePrompt() {
        staleDismissedForEntryID = entry?.id
        staleAssessment = nil
        #if os(iOS)
        LiveActivityManager.shared.sync()
        #endif
    }

    /// Called when the app returns to the foreground so a previously dismissed stale prompt can re-check.
    public func resetStaleDismissal() {
        staleDismissedForEntryID = nil
    }

    /// Automatically ends the running focus session at `idleDate` when this Mac goes idle while awake.
    /// Does not interrupt explicit off-screen timers or timers claimed by another active device.
    @discardableResult
    public func autoStopForAbsence(at idleDate: Date) -> AutoStoppedSession? {
        guard isRunning, isOwnedByThisMac, !isOffScreen, ownerState != .away,
              let sessionID = activeFocusID,
              let sessionStart = startDate,
              let current = entry else { return nil }
        let effectiveEnd = min(max(current.start, idleDate), Date())
        let stopped = AutoStoppedSession(
            sessionID: sessionID,
            sessionStart: sessionStart,
            entry: current,
            stoppedAt: effectiveEnd,
            originalEndDate: endDate,
            blocksApps: blocksApps,
            allowed: allowed
        )
        stopSession(saveRecord: true, endingAt: effectiveEnd)
        return stopped
    }

    /// Carries out an opt-in answer to the idle prompt for a session that was auto-stopped on idle.
    /// `.discard` is a no-op because the session was already cut at `stopped.stoppedAt`.
    public func recover(_ stopped: AutoStoppedSession, choice: IdleChoice, at now: Date = Date()) {
        let futureEnd = stopped.originalEndDate.flatMap { $0 > now.addingTimeInterval(60) ? $0 : nil }
        switch choice {
        case .discard:
            return
        case .discardAndContinue:
            begin(
                id: UUID().uuidString,
                task: stopped.entry.taskName,
                projectID: stopped.entry.projectID,
                learning: stopped.entry.learning,
                until: futureEnd,
                blocksApps: stopped.blocksApps
            )
        case .addAsNewEntry:
            logEntry(from: stopped.stoppedAt, to: now)
            begin(
                id: UUID().uuidString,
                task: stopped.entry.taskName,
                projectID: stopped.entry.projectID,
                learning: stopped.entry.learning,
                until: futureEnd,
                blocksApps: stopped.blocksApps
            )
        case .keep:
            if let originalEnd = stopped.originalEndDate, originalEnd <= now {
                if originalEnd.timeIntervalSince(stopped.entry.start) >= FocusEntry.minimumLength {
                    save(stopped.entry, endingAt: originalEnd, dated: now, offScreenConfirmed: true)
                }
                return
            }
            if isRunning { stopSession() }
            let context = SumStore.shared.container.mainContext
            let recordID = "focus-\(stopped.entry.id)"
            if let saved = try? context.fetch(FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { $0.sessionID == recordID })).first {
                SumStore.shared.emptySession(saved)
            }
            let sessionID = stopped.sessionID
            let existing = (try? context.fetch(FetchDescriptor<FocusSessionStateModel>(predicate: #Predicate { $0.focusID == sessionID }))) ?? []
            let model: FocusSessionStateModel
            if let first = existing.first {
                model = first
                model.isActive = true
                model.endedAt = nil
            } else {
                model = FocusSessionStateModel(
                    focusID: sessionID,
                    title: title,
                    categoryID: categoryID,
                    deviceID: stopped.entry.owner?.id ?? DeviceIdentity.currentID,
                    deviceName: stopped.entry.owner?.name ?? DeviceIdentity.currentName,
                    startDate: stopped.sessionStart,
                    targetDuration: 0,
                    isActive: true,
                    isBreak: false
                )
                context.insert(model)
            }
            var keptEntry = stopped.entry
            keptEntry.offScreen = true
            model.startDate = stopped.sessionStart
            model.isOpenEnded = stopped.originalEndDate == nil
            model.targetDuration = stopped.originalEndDate.map { $0.timeIntervalSince(stopped.sessionStart) } ?? 0
            model.blocksApps = stopped.blocksApps
            model.allowedApps = LearningApps.stored(stopped.allowed)
            Self.write(keptEntry, to: model)
            try? context.save()

            if lastStop?.sessionID == sessionID, lastStop?.entry?.id == stopped.entry.id {
                lastStop = nil
            }
            activeFocusID = sessionID
            startDate = stopped.sessionStart
            endDate = stopped.originalEndDate
            blocksApps = stopped.blocksApps
            allowed = stopped.allowed
            entry = keptEntry
            ownerState = .active
            ownerLastActiveAt = now
            confirmedAt = now
            armEndTimer()
            syncBlocker()
            share()
        }
    }

    /// Carries out an answer to the idle prompt (Mac, see `IdleChoice`): saves the entries it finished, then
    /// stops the session or moves it on to its next entry. Committed blocking runs on either way.
    public func apply(_ plan: IdlePlan) {
        guard isRunning else { return }
        // Cutting time out is an edit made now: it stands over what other devices worked out on their own.
        for done in plan.finished { save(done.entry, endingAt: done.end, dated: Date()) }
        switch plan.session {
        case .unchanged:
            break
        case let .continues(next):
            if let sessionID = activeFocusID, let ended = entry {
                // The other devices learn where the entry ended: not where the next one begins.
                let end = plan.finished.first { $0.entry.id == ended.id }?.end ?? ended.start
                lastStop = SharedTimer.Stop(sessionID: sessionID, entry: ended, at: end)
                markApplied(lastStop)
            }
            entry = next
            persist()
        case let .stops(end):
            stopSession(saveRecord: false, endingAt: end)
        }
    }

    /// Logs time you were gone with no timer running as an entry with no task, to label later.
    /// Explicitly logged off-screen gaps are marked confirmed so they count as focus.
    public func logEntry(from start: Date, to end: Date, task: String? = nil, projectID: String? = nil, offScreenConfirmed: Bool = true) {
        let clampedEnd = min(end, Date())
        guard clampedEnd.timeIntervalSince(start) >= FocusEntry.minimumLength else { return }
        save(RunningEntry(id: UUID().uuidString, start: start, taskName: task, projectID: projectID, offScreen: offScreenConfirmed ? true : nil),
             endingAt: clampedEnd, offScreenConfirmed: offScreenConfirmed)
    }

    // MARK: - Scheduled blocks

    /// A scheduled block is running (Mac): blocking holds until its end, whatever the timer does. At its start a
    /// timer starts too if none runs, ending with the block; it can be stopped like any.
    public func joinScheduledBlock(_ block: DateInterval) {
        guard scheduledUntil != block.end else { return }
        let starting = scheduledUntil == nil && block.start > Date().addingTimeInterval(-120)
        scheduledUntil = block.end
        scheduledAllowed = starting ? learning : nil
        if starting, !isRunning {
            begin(id: UUID().uuidString, task: nil, projectID: nil, until: block.end, blocksApps: false)
        }
        syncBlocker()
        notifyTimerChanged()
    }

    /// The scheduled block is over, or was exited (here or on another Mac). The timer runs on under its own rules.
    public func leaveScheduledBlock() {
        guard scheduledUntil != nil else { return }
        scheduledUntil = nil
        scheduledAllowed = nil
        syncBlocker()
        notifyTimerChanged()
    }

    // MARK: - Planned sessions

    /// A planned session from the Calendar is due: its commitment starts (blocking until its end if it blocks), and
    /// a timer on its task and project under the entry ID that links it back (`PlannedLink`). Whatever ran before
    /// is stopped and saved. Only once per occurrence: if its entry is stopped, it stays stopped (the block doesn't).
    public func runPlanned(occurrenceID: String, entryID: String, from start: Date = Date(), until end: Date, task: String?, projectID: String?, learning: [String]? = nil, blocksApps: Bool) {
        let known = commitments.contains { $0.id == occurrenceID }
        add(FocusCommitment(
            id: occurrenceID, kind: .planned, start: min(start, Date()), end: end, blocksApps: blocksApps,
            taskName: task, projectID: projectID, occurrenceID: occurrenceID, entryID: entryID,
            allowed: LearningApps.clean(learning)
        ))
        if known || (isRunning && entry?.id == entryID) {
            syncBlocker()
            share()
            return
        }
        if isRunning { stopSession() }
        begin(id: entryID, task: task, projectID: projectID, learning: LearningApps.clean(learning), until: nil, blocksApps: false)
    }

    /// Starts tracking the commitment in progress again, after its entry was stopped: a planned session under an
    /// entry linked to it, a locked timer as a timer that ends with it.
    public func trackCommitmentAgain() {
        guard let commitment = plannedCommitment ?? lock else { return }
        let now = Date()
        if isRunning { stopSession() }
        if let id = commitment.resumedEntryID(at: now) {
            begin(id: id, task: commitment.taskName, projectID: commitment.projectID, learning: commitment.allowed, until: nil, blocksApps: false)
        } else {
            begin(id: UUID().uuidString, task: commitment.taskName, projectID: commitment.projectID, learning: commitment.allowed, until: commitment.end, blocksApps: false)
        }
    }

    /// Forgets commitments that are over and re-checks blocking. Called at each one's start and end.
    public func pruneCommitments() {
        let now = Date()
        let kept = commitments.filter { $0.end > now }
        if kept != commitments {
            commitments = kept
            saveCommitments()
            notifyTimerChanged()
        }
        armCommitmentTimer()
        syncBlocker()
    }

    private func add(_ commitment: FocusCommitment) {
        commitments = FocusCommitment.merged(commitments, [commitment], at: Date())
        saveCommitments()
        armCommitmentTimer()
    }

    private func saveCommitments() {
        UserDefaults.standard.set(try? JSONEncoder().encode(commitments), forKey: Self.commitmentsKey)
    }

    private func armCommitmentTimer() {
        commitmentTimer?.invalidate()
        commitmentTimer = nil
        let now = Date()
        guard let next = commitments.flatMap({ [$0.start, $0.end] }).filter({ $0 > now }).min() else { return }
        let t = Timer(fire: next.addingTimeInterval(0.5), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.pruneCommitments() }
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        commitmentTimer = t
    }

    // MARK: - Stopping

    /// Emergency Exit, from any device: committed blocking ends now on every device (a planned occurrence counts
    /// as ended early and doesn't start again). The timer runs on, without blocking: stop it if you're done.
    /// A scheduled block is let go by `FocusScheduler.emergencyExit`, which calls this.
    public func emergencyExit() {
        let now = Date()
        for commitment in commitments where commitment.locks(at: now) {
            guard let occurrence = commitment.occurrenceID else { continue }
            exitedOccurrences = Array((exitedOccurrences.filter { $0 != occurrence } + [occurrence]).suffix(20))
        }
        commitments.removeAll { $0.locks(at: now) }
        saveCommitments()
        armCommitmentTimer()
        if isRunning, blocksApps {
            blocksApps = false
            persist()
        }
        syncBlocker()
        share()
    }

    /// Ends the session and saves its running entry (unless `saveRecord` is false, or it is under 15 s).
    /// Returns how long the session ran. Committed blocking is left as it is: it runs to its own end.
    @discardableResult
    public func stopSession(saveRecord: Bool = true, endingAt now: Date = Date(), byEmergencyExit: Bool = false, offScreenConfirmed: Bool? = nil, flushSync: Bool = false) -> TimeInterval? {
        guard let focusID = activeFocusID, let start = startDate else { return nil }
        let elapsed = max(0, now.timeIntervalSince(start))

        timer?.invalidate()
        timer = nil

        let context = SumStore.shared.container.mainContext
        if let models = try? context.fetch(FetchDescriptor<FocusSessionStateModel>(predicate: #Predicate { $0.focusID == focusID })) {
            for model in models {
                model.isActive = false
                model.endedAt = now
            }
            try? context.save()
        }

        let saves = saveRecord && entry.map { now.timeIntervalSince($0.start) >= FocusEntry.minimumLength } == true
        if saves, let entry { save(entry, endingAt: now, offScreenConfirmed: offScreenConfirmed) }
        lastStop = SharedTimer.Stop(sessionID: focusID, entry: saves ? entry : nil, at: now, byEmergencyExit: byEmergencyExit)
        markApplied(lastStop)

        // A locked timer stopped as soon as it started was a mistake, like its entry, which isn't kept either: its
        // lock goes with it.
        let mistaken = commitments.filter { $0.id == focusID && $0.kind == .lockedTimer && Date().timeIntervalSince($0.start) < FocusEntry.minimumLength }
        if !mistaken.isEmpty {
            commitments.removeAll(where: mistaken.contains)
            saveCommitments()
            armCommitmentTimer()
        }

        activeFocusID = nil
        startDate = nil
        endDate = nil
        entry = nil
        allowed = nil
        ownerState = nil
        ownerLastActiveAt = nil
        confirmedAt = nil
        staleAssessment = nil
        staleDismissedForEntryID = nil
        syncBlocker()
        share()
        if flushSync { SharedTimerSync.shared.flushPendingSync(timeout: 1.5) }
        return elapsed
    }

    // MARK: - Sharing

    /// The timer as every device shares it. Always reflects real (non-demo) state.
    func snapshot() -> SharedTimer {
        let realRunning = _activeFocusID != nil && _startDate != nil
        return SharedTimer(
            sessionID: realRunning ? _activeFocusID : nil,
            startDate: realRunning ? _startDate : nil,
            endDate: realRunning ? _endDate : nil,
            blocksApps: realRunning ? blocksApps : Self.rememberedBlocksApps,
            entry: realRunning ? _entry : nil,
            commitments: _commitments.filter { $0.end > Date() },
            lastStop: lastStop,
            exitedOccurrences: exitedOccurrences,
            updatedAt: Date(),
            updatedBy: DeviceIdentity.currentID,
            deviceID: DeviceIdentity.currentID,
            deviceName: DeviceIdentity.currentName,
            allowed: realRunning ? allowed : nil,
            ownerState: realRunning ? ownerState : nil,
            ownerLastActiveAt: realRunning ? ownerLastActiveAt : nil,
            confirmedAt: realRunning ? confirmedAt : nil
        )
    }

    /// Whether this device's timer already is `shared`.
    func matches(_ shared: SharedTimer) -> Bool {
        snapshot().sameState(as: shared)
    }

    private func share() {
        SharedTimerSync.shared.publish(snapshot())
        notifyTimerChanged()
    }

    private func notifyTimerChanged() {
        NotificationManager.shared.rescheduleTimerNotifications()
        #if os(iOS)
        LiveActivityManager.shared.sync()
        #endif
    }

    /// Another device changed the shared timer: this one follows. Entries it ended are saved here too (the same
    /// records, so still one entry each), so nothing is lost if that device goes offline before its next upload.
    func adopt(_ shared: SharedTimer) {
        defer {
            exitedOccurrences = shared.exitedOccurrences
            lastStop = shared.lastStop
            markApplied(shared.lastStop)
            let next = shared.commitments.filter { $0.end > Date() }
            if next != commitments {
                commitments = next
                saveCommitments()
                armCommitmentTimer()
            }
            syncBlocker()
            notifyTimerChanged()
        }
        guard shared.isRunning, let sessionID = shared.sessionID, let start = shared.startDate, let sharedEntry = shared.entry else {
            if isRunning {
                if let stop = shared.lastStop, stop.sessionID == activeFocusID {
                    stopSession(saveRecord: stop.entry != nil, endingAt: stop.at, byEmergencyExit: stop.byEmergencyExit)
                } else {
                    stopSession(endingAt: min(Date(), shared.updatedAt))
                }
            } else if let stop = shared.lastStop, let done = stop.entry, !isApplied(stop) {
                save(done, endingAt: stop.at)
            }
            return
        }
        if isRunning, activeFocusID == sessionID {
            // The same session moved on: the entry that ended there is saved here as well.
            if let current = entry, current.id != sharedEntry.id, let end = shared.knownEnd(of: current, in: sessionID),
               end.timeIntervalSince(current.start) >= FocusEntry.minimumLength {
                save(current, endingAt: end)
            }
        } else {
            if isRunning, let missed = activeFocusID, let current = entry {
                // This device missed the stop (it was asleep): the entry ended then, not when the new timer began.
                let known = shared.knownEnd(of: current, in: missed)
                let end = min(Date(), known ?? start)
                if end.timeIntervalSince(current.start) >= FocusEntry.minimumLength {
                    save(current, endingAt: end, dated: known == nil ? current.start : end)
                }
                stopSession(saveRecord: false, endingAt: end)
            } else if isRunning {
                stopSession(saveRecord: false, endingAt: min(Date(), start))
            }
            let model = FocusSessionStateModel(
                focusID: sessionID,
                title: title,
                categoryID: categoryID,
                deviceID: shared.deviceID ?? DeviceIdentity.currentID,
                deviceName: shared.deviceName ?? DeviceIdentity.currentName,
                startDate: start,
                targetDuration: 0,
                isActive: true,
                isBreak: false
            )
            let context = SumStore.shared.container.mainContext
            context.insert(model)
            try? context.save()
            activeFocusID = sessionID
        }
        startDate = start
        endDate = shared.endDate
        blocksApps = shared.blocksApps
        allowed = shared.allowed
        ownerState = shared.ownerState
        ownerLastActiveAt = shared.ownerLastActiveAt
        confirmedAt = shared.confirmedAt
        entry = sharedEntry
        persist()
        armEndTimer()
    }

    /// Stops already applied here, so an entry saved once isn't written over again (it may have been edited since).
    private func isApplied(_ stop: SharedTimer.Stop) -> Bool {
        UserDefaults.standard.double(forKey: Self.appliedStopKey) == stop.at.timeIntervalSince1970
    }

    private func markApplied(_ stop: SharedTimer.Stop?) {
        guard let stop else { return }
        UserDefaults.standard.set(stop.at.timeIntervalSince1970, forKey: Self.appliedStopKey)
    }

    // MARK: - Saving

    /// One focus record per entry, the same on every device: dated when it ended, so one that hears of it later
    /// never writes over an edit made since. `date` says otherwise for an edit, or for a guess.
    private func save(_ entry: RunningEntry, endingAt end: Date, dated date: Date? = nil, offScreenConfirmed: Bool? = nil) {
        let date = date ?? end
        let context = SumStore.shared.container.mainContext
        let recordID = "focus-\(entry.id)"
        let saved = try? context.fetch(FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { $0.sessionID == recordID })).first
        if let saved, saved.updatedAt.wholeSecond > date.wholeSecond { return }
        let confirmed = offScreenConfirmed ?? (entry.offScreen == true ? true : false)
        let model = SumStore.shared.upsertSession(entry.record(
            endingAt: end,
            deviceID: DeviceIdentity.currentID,
            deviceName: DeviceIdentity.currentName,
            deviceKind: DeviceIdentity.currentKind,
            categoryID: categoryID,
            appName: title,
            offScreenConfirmed: confirmed
        ))
        model?.updatedAt = date.wholeSecond
        try? context.save()
    }

    /// Writes the running session to its state row, so a relaunch picks it up where it was.
    private func persist() {
        guard let focusID = activeFocusID, let start = startDate else { return }
        let context = SumStore.shared.container.mainContext
        for model in (try? context.fetch(FetchDescriptor<FocusSessionStateModel>(predicate: #Predicate { $0.focusID == focusID }))) ?? [] {
            model.startDate = start
            model.isOpenEnded = endDate == nil
            model.targetDuration = endDate.map { $0.timeIntervalSince(start) } ?? 0
            model.blocksApps = blocksApps
            model.allowedApps = LearningApps.stored(allowed)
            if let entry { Self.write(entry, to: model) }
        }
        try? context.save()
        applyBlocking()
        share()
    }

    private static func write(_ entry: RunningEntry, to model: FocusSessionStateModel) {
        model.entryID = entry.id
        model.entryStartDate = entry.start
        model.taskName = entry.taskName
        model.projectID = entry.projectID
        model.learningApps = LearningApps.stored(entry.learning)
        model.offScreen = entry.offScreen == true
        UserDefaults.standard.set(entry.owner.flatMap { try? JSONEncoder().encode([entry.id: $0]) }, forKey: ownerKey)
    }

    /// The running entry's owner, kept beside its state row so a relaunch knows it.
    private static let ownerKey = "io.sum.focus.entryOwner"

    private static func savedOwner(of entryID: String) -> RunningEntry.Owner? {
        UserDefaults.standard.data(forKey: ownerKey)
            .flatMap { try? JSONDecoder().decode([String: RunningEntry.Owner].self, from: $0) }?[entryID]
    }

    /// Website and app blocking runs exactly while something blocks (committed or soft), until it ends. Other
    /// devices hear of it with the next upload (their "Is sum. Focus On" Shortcuts action).
    private func syncBlocker() {
        applyBlocking()
        HubSyncEngine.shared.scheduleDebouncedSync()
    }

    private func applyBlocking() {
        #if os(macOS)
        Blocker.shared.setActive(isBlocking, until: blockingUntil, allowing: openApps)
        #endif
    }

    /// A timed session ends on its own at its end time, which also ends blocking. Sessions that run until stopped
    /// have no timer at all.
    private func armEndTimer() {
        timer?.invalidate()
        timer = nil
        guard let end = endDate else { return }
        let t = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let end = self.endDate, Date() >= end.addingTimeInterval(-1) else { return }
                self.stopSession(endingAt: end)
            }
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
