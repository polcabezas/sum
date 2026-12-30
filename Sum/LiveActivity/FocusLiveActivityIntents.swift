#if os(iOS)
import AppIntents
import Foundation

/// Interactive Lock Screen / Dynamic Island button: stops the active focus session from the Lock Screen.
/// If committed blocking is active (`isLocked`), only the timer stops — blocking continues until its own end.
/// Runs inside the main `Sum` app process (no App Groups needed).
public struct StopFocusLiveActivityIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Stop Focus Timer"
    public static let description = IntentDescription("Stops the running sum. focus timer from the Lock Screen. Committed blocking remains active until its scheduled end.")
    public static let openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        #if !SUM_WIDGET_EXTENSION
        let focus = FocusTimerController.shared
        if focus.isRunning {
            // If a timed session already passed its endDate while the app was suspended, cap the saved stop time.
            let now = Date()
            let effectiveEnd = focus.endDate.map { min($0, now) } ?? now
            focus.stopSession(endingAt: effectiveEnd, flushSync: true)
            await HubSyncEngine.shared.flushOutboundSnapshotNow()
        }
        await LiveActivityManager.shared.syncAndWait()
        #endif
        return .result()
    }
}

/// Interactive Lock Screen / Dynamic Island button: confirms the user is still working off-screen.
public struct ConfirmStillRunningLiveActivityIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Confirm Still Working"
    public static let description = IntentDescription("Confirms you are still working off-screen and clears the check-in badge.")
    public static let openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        #if !SUM_WIDGET_EXTENSION
        let focus = FocusTimerController.shared
        if focus.isRunning {
            let now = Date()
            if let deadline = focus.endDate, deadline <= now {
                // Timed session already finished while suspended — stop cleanly instead of confirming past its end.
                focus.stopSession(endingAt: deadline, flushSync: true)
            } else {
                focus.confirmStillRunning(asOffScreen: true)
            }
            await HubSyncEngine.shared.flushOutboundSnapshotNow()
        }
        await LiveActivityManager.shared.syncAndWait()
        #endif
        return .result()
    }
}
#endif
