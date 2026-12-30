import Foundation
import SwiftData
import SumCore

/// The daily focus goal, kept in UserDefaults and shared through the hub: the newest edit wins (and for each day switched
/// by hand, its own), so every device works out the same score.
@MainActor
@Observable
final class FocusGoalStore {
    static let shared = FocusGoalStore()

    nonisolated private static let key = "io.sum.focusGoals"
    private static let dismissedKey = "io.sum.focusGoals.dismissedHours"

    private(set) var goals: FocusGoals = FocusGoalStore.saved
    /// The suggestion turned down last: it isn't made again unless the typical day changes.
    private(set) var dismissedHours: Double = UserDefaults.standard.double(forKey: FocusGoalStore.dismissedKey)

    private init() {}

    /// The goal as saved, for loads off the main thread.
    nonisolated static var saved: FocusGoals {
        if DemoMode.isEnabled { return DemoData.goals }
        var goals = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(FocusGoals.self, from: $0) } ?? .standard
        goals.scoresFrom = UserDefaults.standard.string(forKey: firstLiveDayKey)
        return goals
    }

    func refreshForDemoMode() {
        goals = Self.saved
    }

    nonisolated private static let firstLiveDayKey = "io.sum.firstLiveDay"

    /// Scores start the day a Mac first tracked live, or once tracking was complete (`FocusGoals.scoresFrom`).
    static func noteFirstLiveDay(_ date: Date) {
        let day = FocusGoals.scoresFrom(firstLiveDay: BlockedAttemptsLog.dayKey(date, calendar: .current))
        guard day != UserDefaults.standard.string(forKey: firstLiveDayKey) else { return }
        UserDefaults.standard.set(day, forKey: firstLiveDayKey)
        // Once the store is up: it calls this while it opens.
        Task {
            shared.goals = saved
            SumStore.shared.goalsDidChange()
        }
    }

    /// Sets the goal from today on; past days keep theirs.
    func set(hours: Double, weekdays: Set<Int>) {
        var edited = goals
        edited.set(hours: hours, weekdays: weekdays)
        guard edited.history != goals.history else { return }
        store(edited)
        SumStore.shared.goalsDidChange()
        SumStore.shared.notifyLocalChangeForSync()
    }

    /// Applies `hours` starting from `scope` (today only, or backpropagated over past days), preserving historical
    /// weekday schedules, and immediately invalidates caches & syncs across devices.
    func applyHours(_ hours: Double, scope: GoalBackfillScope) {
        var edited = goals
        edited.applyHours(hours, scope: scope)
        guard edited.history != goals.history else { return }
        store(edited)
        SumStore.shared.goalsDidChange()
        SumStore.shared.notifyLocalChangeForSync()
    }

    /// Loads real daily tallies from the first scored day through today so the goal backpropagation preview sheet
    /// can compare old vs. new Focus Scores instantaneously as the user switches ranges or target hours.
    func loadDailyTalliesForImpact() async -> [DayTally] {
        let goals = goals
        let categories = SumStore.shared.allCategoryDescriptors()
        let tallies = try? await SumStore.shared.inBackground { container -> [DayTally] in
            let calendar = Calendar.current
            let now = Date()
            let context = ModelContext(container)
            var earliestDesc = FetchDescriptor<ActivitySessionModel>(
                predicate: #Predicate { $0.isSampleData == false },
                sortBy: [SortDescriptor(\.startDate)]
            )
            earliestDesc.fetchLimit = 1
            guard let firstDate = try context.fetch(earliestDesc).first?.startDate else { return [] }
            let start = max(goals.countedFrom(calendar: calendar) ?? .distantPast, calendar.startOfDay(for: firstDate))
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            guard end > start else { return [] }
            var builder = DailyMetricsBuilder(
                days: DateInterval(start: start, end: end),
                categories: categories,
                includeSampleData: false,
                goals: goals,
                now: now,
                calendar: calendar
            )
            try SumStore.forEachSession(in: container, matching: #Predicate {
                $0.startDate < end && $0.endDate > start && $0.isSampleData == false
            }) {
                builder.add($0.toRecord())
            }
            return builder.finish().days
        }
        return tallies ?? []
    }

    /// Makes one day count, or not, whatever its weekday.
    func setActive(_ isActive: Bool, on day: Date) {
        guard goals.isActive(day) != isActive else { return }
        var edited = goals
        edited.setActive(isActive, on: day)
        store(edited)
        SumStore.shared.goalsDidChange()
        SumStore.shared.notifyLocalChangeForSync()
    }

    func dismissSuggestion(_ hours: Double) {
        dismissedHours = hours
        UserDefaults.standard.set(hours, forKey: Self.dismissedKey)
    }

    // MARK: - Sync

    /// This device's part of its upload; nil until a goal was set or a day switched somewhere.
    var payload: FocusGoals? {
        guard !DemoMode.shared.isActive else { return nil }
        return goals.updatedAt == nil && goals.days.isEmpty ? nil : goals
    }

    func merge(_ bundles: [SyncBundle]) {
        let merged = bundles.compactMap(\.goals).reduce(goals) { $0.merged(with: $1) }
        guard merged != goals else { return }
        store(merged)
        SumStore.shared.goalsDidChange()
    }

    private func store(_ goals: FocusGoals) {
        UserDefaults.standard.set(try? JSONEncoder().encode(goals), forKey: Self.key)
        self.goals = Self.saved
    }

    // MARK: - Suggestion

    /// A goal from the typical working day of the last three weeks, when it differs from the current one.
    func suggestion() async -> Double? {
        let goals = goals
        let categories = SumStore.shared.allCategoryDescriptors()
        let hours = try? await SumStore.shared.inBackground { container -> Double? in
            let calendar = Calendar.current
            let now = Date()
            let today = calendar.startOfDay(for: now)
            guard let start = calendar.date(byAdding: .day, value: -28, to: today) else { return nil }
            var builder = DailyMetricsBuilder(days: DateInterval(start: start, end: today), categories: categories, includeSampleData: false, goals: goals, now: now, calendar: calendar)
            try SumStore.forEachSession(in: container, matching: #Predicate { $0.startDate < today && $0.endDate > start && $0.isSampleData == false }) {
                builder.add($0.toRecord())
            }
            return goals.suggestion(from: builder.finish().days, now: now, calendar: calendar)
        }
        guard let hours = hours ?? nil, hours != dismissedHours else { return nil }
        return hours
    }
}
