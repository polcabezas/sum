import Foundation
import OSLog
import SwiftData
import SumCore

/// Focus entries (the timer's records, one per task stretch) and the projects they belong to: loading them for
/// the Timeline's Entries view off the main thread, editing them, and the projects' part of sync.
///
/// Deleting an entry empties it (no length) instead of removing the row: sync only ever adds and updates rows,
/// so an emptied row is how a deletion reaches the other devices. Every reader skips entries under a second.
@MainActor
@Observable
final class FocusEntryStore {
    static let shared = FocusEntryStore()

    private static let logger = Logger(subsystem: "com.polcabezas.sum", category: "FocusEntries")

    /// Moves on whenever an entry is saved, edited, deleted or synced in. Views reload when it changes.
    private(set) var version = 0
    /// Moves on whenever a project changes.
    private(set) var projectsVersion = 0
    /// Projects are few: loaded once on first use, then kept in memory.
    @ObservationIgnored private var cachedProjects: [ProjectDescriptor] = []
    @ObservationIgnored private var projectsLoaded = false

    /// Never touches the store here: `SumStore` can reach this while it is still starting up.
    private init() {}

    private var context: ModelContext { SumStore.shared.container.mainContext }

    func entriesDidChange() {
        version &+= 1
    }

    // MARK: - Projects

    /// Every project, archived ones included, by name.
    var projects: [ProjectDescriptor] {
        _ = projectsVersion
        if DemoMode.shared.isActive {
            return Self.sorted(SampleDataGenerator.projects)
        }
        if !projectsLoaded {
            projectsLoaded = true
            cachedProjects = Self.sorted(((try? context.fetch(FetchDescriptor<ProjectModel>())) ?? []).map { $0.toDescriptor() })
        }
        return cachedProjects.filter { !SampleDataGenerator.isSampleProject($0.id) }
    }

    /// The projects offered when starting a timer.
    var activeProjects: [ProjectDescriptor] { projects.filter { !$0.isArchived } }

    func project(_ id: String?) -> ProjectDescriptor? {
        guard let id else { return nil }
        return projects.first { $0.id == id }
    }

    var projectNames: [String: String] {
        Dictionary(projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// A new project with the next free colour, or the one that already has this name (brought back if archived).
    @discardableResult
    func createProject(named name: String) -> ProjectDescriptor? {
        guard let name = ProjectDescriptor.cleanName(name) else { return nil }
        if var existing = projects.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            if existing.isArchived {
                existing.isArchived = false
                save(existing)
            }
            return existing
        }
        let project = ProjectDescriptor(name: name, colorHex: ProjectDescriptor.nextColor(after: projects))
        save(project)
        return project
    }

    /// Saves an edit (name, colour, archived) as the newest, and sends it to the other devices.
    func save(_ project: ProjectDescriptor) {
        var project = project
        project.updatedAt = Date()
        if let name = ProjectDescriptor.cleanName(project.name) { project.name = name }
        let id = project.id
        let models = (try? context.fetch(FetchDescriptor<ProjectModel>(predicate: #Predicate { $0.projectID == id }))) ?? []
        if let model = models.first {
            model.apply(project)
        } else {
            context.insert(ProjectModel(descriptor: project))
        }
        persist()
        HubSyncEngine.shared.scheduleDebouncedSync()
    }

    /// This device's projects for its upload: all of them, as with categories, except the sample's.
    func syncPayload() -> [ProjectDescriptor] {
        projects.filter { !SampleDataGenerator.isSampleProject($0.id) }
    }

    /// Takes in projects from another device's upload: new ones, and newer edits of known ones.
    func merge(_ remote: [ProjectDescriptor]) {
        let remote = remote.filter { !SampleDataGenerator.isSampleProject($0.id) }
        let changes = ProjectDescriptor.changes(from: remote, comparedTo: projects)
        guard !changes.isEmpty else { return }
        let models = (try? context.fetch(FetchDescriptor<ProjectModel>())) ?? []
        let byID = Dictionary(models.map { ($0.projectID, $0) }, uniquingKeysWith: { first, _ in first })
        for project in changes {
            if let model = byID[project.id] {
                model.apply(project)
            } else {
                context.insert(ProjectModel(descriptor: project))
            }
        }
        persist()
    }

    private func persist() {
        do {
            try context.save()
        } catch {
            Self.logger.error("Saving projects failed: \(error.localizedDescription, privacy: .public)")
        }
        reloadProjects()
    }

    /// Projects changed in the store (saved here, or the sample's added or removed): read them again on next use.
    func reloadProjects() {
        projectsLoaded = false
        projectsVersion &+= 1
    }

    private static func sorted(_ projects: [ProjectDescriptor]) -> [ProjectDescriptor] {
        projects.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Loading entries

    /// Returns a saved focus entry by its `sessionID` (e.g. `"focus-<entryID>"`), if it exists and wasn't deleted.
    func entry(id: String) -> ActivityRecord? {
        var descriptor = FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.sessionID == id }
        )
        descriptor.fetchLimit = 1
        guard let model = try? context.fetch(descriptor).first,
              model.endDate.timeIntervalSince(model.startDate) >= 1 else { return nil }
        return model.toRecord()
    }

    /// The entries list: every device's entries since `since`, by day, and whether there are older ones.
    /// Fetched and grouped off the main thread.
    func loadDays(since: Date) async -> (days: [FocusEntryDay], hasMore: Bool) {
        let bundleID = FocusEntry.bundleID
        let wantSample = DemoMode.isEnabled
        let result = try? await SumStore.shared.inBackground { container -> (days: [FocusEntryDay], hasMore: Bool) in
            let context = ModelContext(container)
            var descriptor = FetchDescriptor<ActivitySessionModel>(
                predicate: #Predicate { $0.bundleID == bundleID && $0.isFocusSession == true && $0.startDate >= since && $0.isSampleData == wantSample },
                sortBy: [SortDescriptor(\.startDate, order: .reverse)]
            )
            descriptor.fetchLimit = 3_000
            let days = FocusEntryList.days(try context.fetch(descriptor).map { $0.toRecord() })
            var older = FetchDescriptor<ActivitySessionModel>(
                predicate: #Predicate { $0.bundleID == bundleID && $0.isFocusSession == true && $0.startDate < since && $0.isSampleData == wantSample }
            )
            older.fetchLimit = 1
            return (days, try context.fetchCount(older) > 0)
        }
        return result ?? ([], false)
    }

    /// Entries that overlap `interval`, for reports. Off the main thread.
    func loadEntries(in interval: DateInterval) async -> [ActivityRecord] {
        let bundleID = FocusEntry.bundleID
        let start = interval.start
        let end = interval.end
        let wantSample = DemoMode.isEnabled
        let records = try? await SumStore.shared.inBackground { container -> [ActivityRecord] in
            let descriptor = FetchDescriptor<ActivitySessionModel>(
                predicate: #Predicate { $0.bundleID == bundleID && $0.isFocusSession == true && $0.endDate > start && $0.startDate < end && $0.isSampleData == wantSample }
            )
            return try ModelContext(container).fetch(descriptor).map { $0.toRecord() }
        }
        return records ?? []
    }

    /// "Previously tracked": distinct task and project pairs from the latest entries, built off the
    /// main thread from at most a few thousand rows (three columns each) and kept to the best 500 pairs.
    /// With them, the apps "@" offers: those entries used for learning, then the leisure of the last 30 days.
    func loadSuggestionIndex() async -> (tasks: TaskSuggestionIndex, apps: LearningAppIndex) {
        let bundleID = FocusEntry.bundleID
        let wantSample = DemoMode.isEnabled
        let offTask = [DefaultCatalog.distractionID] + SumStore.shared.allCategoryDescriptors().filter { $0.kind == .leisure }.map(\.id)
        let index = try? await SumStore.shared.inBackground { container -> (tasks: TaskSuggestionIndex, apps: LearningAppIndex) in
            let context = ModelContext(container)
            var descriptor = FetchDescriptor<ActivitySessionModel>(
                predicate: #Predicate { $0.bundleID == bundleID && $0.isSampleData == wantSample },
                sortBy: [SortDescriptor(\.startDate, order: .reverse)]
            )
            descriptor.fetchLimit = 5_000
            descriptor.propertiesToFetch = [\.taskName, \.appName, \.projectID, \.learningApps, \.offScreenConfirmed, \.startDate, \.endDate]
            let entries = try context.fetch(descriptor).filter { $0.endDate.timeIntervalSince($0.startDate) >= 1 }
            // Entries from before tasks existed are named by their app name ("Deep Work", "Writing"), as in the list.
            let uses = entries.compactMap { model -> TaskSuggestionIndex.Use? in
                    let task = FocusEntry.cleanTask(model.taskName) ?? (model.appName == "Focus" ? nil : FocusEntry.cleanTask(model.appName))
                    guard task != nil || model.projectID != nil else { return nil }
                    return TaskSuggestionIndex.Use(
                        task: task,
                        projectID: model.projectID,
                        date: model.startDate,
                        learning: LearningApps.names(stored: model.learningApps),
                        offScreen: model.offScreenConfirmed == true
                    )
                }
            let since = Date().addingTimeInterval(-30 * 86_400)
            var seen = FetchDescriptor<ActivitySessionModel>(
                predicate: #Predicate { offTask.contains($0.categoryID) && $0.startDate >= since && $0.isSampleData == wantSample }
            )
            seen.propertiesToFetch = [\.appName, \.windowTitle, \.domain, \.startDate, \.endDate]
            let leisure = try context.fetch(seen).map { (appName: $0.appName, windowTitle: $0.windowTitle, domain: $0.domain, seconds: $0.duration) }
            let used = entries.flatMap { LearningApps.names(stored: $0.learningApps) ?? [] }
            return (TaskSuggestionIndex(uses: uses), LearningAppIndex(used: used, leisure: leisure))
        }
        return index ?? (.empty, LearningAppIndex())
    }

    // MARK: - Editing entries

    /// Saves an edited entry, from any device, fitted between the other entries so focus time never
    /// overlaps (see `FocusEntry.fit`). Returns where it went; nil when there was no room or it ends in the future.
    /// Every device pushes the entries it holds, so an edit made here reaches the device that tracked it (newest edit wins).
    /// `learning` nil keeps the apps it uses for learning. `offScreen` nil marks an explicitly edited entry as confirmed.
    @discardableResult
    func updateEntry(id: String, task: String?, projectID: String?, learning: [String]? = nil, offScreen: Bool? = nil, interval: DateInterval) -> DateInterval? {
        let now = Date()
        let clampedEnd = min(interval.end, now)
        guard clampedEnd.timeIntervalSince(interval.start) >= 1 else { return nil }
        let clamped = DateInterval(start: interval.start, end: clampedEnd)
        guard let model = entryModel(id),
              let fitted = FocusEntry.fit(clamped, avoiding: obstacles(around: clamped, excluding: id))
        else { return nil }
        let oldSpan = SumStore.span(model.startDate, model.endDate)
        let task = FocusEntry.cleanTask(task)
        model.startDate = fitted.start.wholeSecond
        model.endDate = fitted.end.wholeSecond
        model.taskName = task
        model.projectID = projectID
        if let learning { model.learningApps = LearningApps.stored(learning) }
        model.offScreenConfirmed = offScreen ?? true
        model.windowTitle = task ?? "Focus Session"
        model.updatedAt = Date()
        saveEntries(touching: [oldSpan, fitted])
        // The apps used during it follow its times and its learning apps immediately.
        SumStore.shared.checkEntryLabels(forceFor: [oldSpan, fitted])
        return fitted
    }

    /// Empties an entry, from any device, so the deletion syncs (see the type's note).
    func deleteEntry(id: String) {
        guard let model = entryModel(id) else { return }
        let oldSpan = SumStore.span(model.startDate, model.endDate)
        model.endDate = model.startDate
        model.updatedAt = Date()
        saveEntries(touching: [oldSpan])
        SumStore.shared.checkEntryLabels(forceFor: [oldSpan])
    }

    /// When the latest entry (from any device: the timer is shared) before `date` ended: the earliest the running entry may start.
    func latestEntryEnd(before date: Date, excluding id: String? = nil) -> Date? {
        let bundleID = FocusEntry.bundleID
        let excluded = id.map { "focus-\($0)" } ?? ""
        var descriptor = FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.bundleID == bundleID && $0.startDate < date && $0.sessionID != excluded },
            sortBy: [SortDescriptor(\.endDate, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first.map { min($0.endDate, date) }
    }

    private func entryModel(_ id: String) -> ActivitySessionModel? {
        var descriptor = FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { $0.sessionID == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    /// The other entries near `interval` and the running entry, which an edit may not overlap.
    private func obstacles(around interval: DateInterval, excluding id: String) -> [DateInterval] {
        let bundleID = FocusEntry.bundleID
        let from = interval.start.addingTimeInterval(-2 * 86_400)
        let to = interval.end.addingTimeInterval(2 * 86_400)
        let descriptor = FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.bundleID == bundleID && $0.sessionID != id && $0.endDate > from && $0.startDate < to }
        )
        var intervals = ((try? context.fetch(descriptor)) ?? [])
            .filter { $0.endDate.timeIntervalSince($0.startDate) >= 1 }
            .map { DateInterval(start: $0.startDate, end: $0.endDate) }
        let focus = FocusTimerController.shared
        if focus.isRunning, let start = focus.entryStart {
            intervals.append(DateInterval(start: start, end: max(start, Date().addingTimeInterval(3600 * 24))))
        }
        return intervals
    }

    private func saveEntries(touching ranges: [DateInterval]? = nil) {
        do {
            try context.save()
        } catch {
            Self.logger.error("Saving an entry failed: \(error.localizedDescription, privacy: .public)")
        }
        SumStore.shared.notifyLocalChangeForSync(touching: ranges)
        entriesDidChange()
    }
}
