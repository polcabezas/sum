#if os(iOS)
import ActivityKit
import Foundation
import OSLog
import SumCore

/// Manages the local iOS Lock Screen / Dynamic Island Live Activity for the running focus timer.
/// Uses `pushType: nil` so it works completely on a free Apple Developer Personal Team (no APNs, no App Groups).
@MainActor
@Observable
public final class LiveActivityManager {
    public static let shared = LiveActivityManager()

    private static let logger = Logger(subsystem: "com.polcabezas.sum", category: "LiveActivity")

    public private(set) var areActivitiesEnabled: Bool = false
    public private(set) var isLive: Bool = false
    public private(set) var lastError: String?

    @ObservationIgnored private var lastPublishedState: FocusActivityAttributes.ContentState?
    @ObservationIgnored private var lastSessionID: String?
    @ObservationIgnored private var pendingOperation: Task<Void, Never>?
    @ObservationIgnored private var pendingTaskID: UInt64 = 0
    @ObservationIgnored private var updateGeneration: UInt64 = 0
    @ObservationIgnored private var endingIDs: Set<String> = []

    private init() {
        refreshAuthorization()
    }

    public func refreshAuthorization() {
        let info = ActivityAuthorizationInfo()
        areActivitiesEnabled = info.areActivitiesEnabled
        isLive = !liveActivities().isEmpty
    }

    /// Reconciles the Lock Screen Live Activity with `FocusTimerController` and `NotificationSettingsStore`.
    public func sync() {
        refreshAuthorization()
        let prefs = NotificationSettingsStore.shared.preferences
        let focus = FocusTimerController.shared

        guard prefs.liveActivityEnabled,
              focus.isRunning,
              let sessionID = focus.activeFocusID,
              let entry = focus.entry else {
            lastError = nil
            endAll()
            return
        }

        guard areActivitiesEnabled else {
            endAll()
            return
        }

        let project = FocusEntryStore.shared.project(entry.projectID)
        let state = FocusActivityAttributes.ContentState(
            taskName: FocusEntry.cleanTask(entry.taskName) ?? project?.name ?? "Focus Session",
            projectName: FocusEntry.cleanTask(entry.taskName) != nil ? project?.name : nil,
            projectColorHex: project?.colorHex,
            entryStart: entry.start,
            endDate: focus.entryDeadline,
            stopsAtEnd: focus.endDate != nil,
            isOffScreen: entry.offScreen == true,
            isBlocking: focus.isBlocking,
            isLocked: focus.isLocked,
            needsCheckIn: focus.staleAssessment != nil
        )

        let existing = liveActivities()
        if let active = existing.first(where: { $0.attributes.sessionID == sessionID }) {
            let duplicateIDs = existing.compactMap { $0.id == active.id ? nil : $0.id }
            if !duplicateIDs.isEmpty {
                scheduleEnd(ids: duplicateIDs)
            }

            let stateMatches = lastSessionID == sessionID && lastPublishedState == state
            if stateMatches {
                isLive = true
                return
            }

            let targetID = active.id
            let content = ActivityContent(state: state, staleDate: state.endDate)
            lastPublishedState = state
            lastSessionID = sessionID
            isLive = true
            updateGeneration &+= 1
            let generation = updateGeneration

            enqueue { [weak self] in
                guard let self else { return }
                let isLatest = await self.isCurrentUpdate(generation)
                guard isLatest else { return }
                await Self.updateActivity(id: targetID, content: content)
            }
            return
        }

        // Session changed or no live activity running yet: snapshot stale IDs so we never cancel a newly requested activity.
        let staleIDs = existing.map(\.id)
        if !staleIDs.isEmpty {
            scheduleEnd(ids: staleIDs)
        }

        let attributes = FocusActivityAttributes(
            sessionID: sessionID,
            startedAt: focus.startDate ?? entry.start
        )
        let content = ActivityContent(state: state, staleDate: state.endDate)
        do {
            // CRITICAL for free Personal Team: pushType MUST be nil (no APNs entitlement required).
            _ = try Activity<FocusActivityAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            lastPublishedState = state
            lastSessionID = sessionID
            updateGeneration &+= 1
            isLive = true
            lastError = nil
        } catch {
            // Starting a brand-new Live Activity while backgrounded is blocked by iOS; it will start automatically
            // next time sum. comes to the foreground.
            lastError = error.localizedDescription
            isLive = !liveActivities().isEmpty
            Self.logger.debug("Live Activity start deferred/failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Reconciles the Live Activity and awaits any queued ActivityKit updates/ends.
    /// Useful inside short-lived `LiveActivityIntent.perform()` calls so iOS does not suspend before the update lands.
    public func syncAndWait() async {
        sync()
        await waitForPendingOperations()
    }

    public func waitForPendingOperations() async {
        while let task = pendingOperation {
            let taskID = pendingTaskID
            await task.value
            if pendingTaskID == taskID {
                pendingOperation = nil
                break
            }
        }
    }

    public func endAll() {
        lastPublishedState = nil
        lastSessionID = nil
        updateGeneration &+= 1
        let existingIDs = liveActivities().map(\.id)
        isLive = false
        guard !existingIDs.isEmpty else { return }
        scheduleEnd(ids: existingIDs)
    }

    private func scheduleEnd(ids: [String]) {
        endingIDs.formUnion(ids)
        enqueue { [weak self] in
            await Self.endActivities(ids: ids)
            await self?.markEnded(ids: ids)
        }
    }

    private func markEnded(ids: [String]) {
        endingIDs.subtract(ids)
    }

    private func isCurrentUpdate(_ generation: UInt64) -> Bool {
        generation == updateGeneration
    }

    private func enqueue(_ work: @escaping @Sendable () async -> Void) {
        let previous = pendingOperation
        pendingTaskID &+= 1
        let taskID = pendingTaskID
        let task = Task { [weak self] in
            await previous?.value
            await work()
            self?.clearPendingOperation(ifMatches: taskID)
        }
        pendingOperation = task
    }

    private func clearPendingOperation(ifMatches taskID: UInt64) {
        guard pendingTaskID == taskID else { return }
        pendingOperation = nil
    }

    private func liveActivities() -> [Activity<FocusActivityAttributes>] {
        Activity<FocusActivityAttributes>.activities.filter { activity in
            guard !endingIDs.contains(activity.id) else { return false }
            switch activity.activityState {
            case .active, .stale, .pending:
                return true
            case .ended, .dismissed:
                return false
            @unknown default:
                return true
            }
        }
    }

    private nonisolated static func updateActivity(
        id: String,
        content: ActivityContent<FocusActivityAttributes.ContentState>
    ) async {
        guard let activity = Activity<FocusActivityAttributes>.activities.first(where: { $0.id == id }) else {
            return
        }
        switch activity.activityState {
        case .active, .stale, .pending:
            await activity.update(content)
        case .ended, .dismissed:
            return
        @unknown default:
            await activity.update(content)
        }
    }

    private nonisolated static func endActivities(ids: [String]) async {
        let idSet = Set(ids)
        let targets = Activity<FocusActivityAttributes>.activities.filter { idSet.contains($0.id) }
        for activity in targets {
            switch activity.activityState {
            case .active, .stale, .pending:
                await activity.end(nil, dismissalPolicy: .immediate)
            case .ended, .dismissed:
                continue
            @unknown default:
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
#endif
