import Foundation
import SumCore

/// Global switch that cleanly swaps the entire UI between real personal data and 100% synthetic demo data
/// (sessions, active focus timer, commitments, planned sessions, Google Calendar events, goals, blocked attempts,
/// live tracking banner, devices, and menu bar).
///
/// Real data in SwiftData, Keychain, and UserDefaults is never deleted, overwritten, or synced differently.
/// Background tracking and sync continue working exclusively on `isSampleData == false` real records.
@MainActor
@Observable
public final class DemoMode {
    public static let shared = DemoMode()

    nonisolated private static let key = "io.sum.demoMode"

    /// Thread-safe read for background actors (`SessionDayCache`, `AnalyticsLoader`, `FocusGoalStore.saved`).
    nonisolated public static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    public private(set) var isActive: Bool
    public private(set) var isTransitioning = false
    /// Active mock timer state while Demo Mode is enabled.
    public private(set) var timer: DemoData.TimerSnapshot?

    /// Mock Google account (no real email, no real profile photo) shown in Calendar & Settings in Demo Mode.
    var googleAccount: GoogleAccount {
        GoogleAccount(
            email: DemoData.accountEmail,
            subject: DemoData.accountSubject,
            name: DemoData.accountName,
            pictureURL: nil,
            calendars: DemoData.googleCalendars
        )
    }

    private init() {
        let enabled = UserDefaults.standard.bool(forKey: Self.key)
        self.isActive = enabled
        self.timer = enabled ? DemoData.runningTimer(referenceDate: .now) : nil
    }

    /// Toggles Demo Mode on or off, loading/clearing the synthetic session history and refreshing every view.
    public func setEnabled(_ enabled: Bool) async {
        guard !isTransitioning else { return }
        isTransitioning = true
        defer { isTransitioning = false }

        if enabled {
            await SumStore.shared.loadSampleData()
            UserDefaults.standard.set(true, forKey: Self.key)
            timer = DemoData.runningTimer(referenceDate: .now)
            isActive = true
        } else {
            UserDefaults.standard.set(false, forKey: Self.key)
            isActive = false
            timer = nil
            await SumStore.shared.clearSampleData()
        }

        await SessionDayCache.shared.clear()
        _ = AnalyticsCache.take()
        SumStore.shared.sampleDataDidChange()
        FocusEntryStore.shared.reloadProjects()
        FocusEntryStore.shared.entriesDidChange()
        PlannedSessionStore.shared.refreshForDemoMode()
        GoogleCalendarService.shared.refreshForDemoMode()
        FocusGoalStore.shared.refreshForDemoMode()
        #if os(iOS)
        LiveActivityManager.shared.sync()
        #endif
    }
}
