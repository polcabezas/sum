import Foundation
import SumCore

/// Persists `NotificationPreferences` in `UserDefaults` and triggers rescheduling whenever any setting changes.
@MainActor
@Observable
public final class NotificationSettingsStore {
    public static let shared = NotificationSettingsStore()

    private static let key = "io.sum.notifications.preferences"

    public var preferences: NotificationPreferences {
        didSet {
            guard preferences != oldValue else { return }
            save()
            var oldWithoutLive = oldValue
            oldWithoutLive.liveActivityEnabled = preferences.liveActivityEnabled
            if preferences != oldWithoutLive {
                NotificationManager.shared.rescheduleAll()
            }
            #if os(iOS)
            if preferences.liveActivityEnabled != oldValue.liveActivityEnabled || preferences.isEnabled != oldValue.isEnabled {
                LiveActivityManager.shared.sync()
            }
            #endif
        }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode(NotificationPreferences.self, from: data) {
            self.preferences = decoded
        } else {
            self.preferences = .default
        }
    }

    public func resetToDefaults() {
        preferences = .default
    }

    private func save() {
        if let data = try? JSONEncoder().encode(preferences) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
