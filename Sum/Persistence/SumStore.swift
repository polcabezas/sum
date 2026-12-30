import Foundation
import OSLog
import SwiftData
import SumCore

@MainActor
@Observable
public final class SumStore {
    public static let shared = SumStore()

    private static let logger = Logger(subsystem: "com.polcabezas.sum", category: "Store")
    private static let openShortcutSessionKey = "io.sum.openShortcutSession"
    private static let lastShortcutEventAtKey = "io.sum.shortcut.lastEventAt"
    private static let lastShortcutEventSummaryKey = "io.sum.shortcut.lastEventSummary"

    public let container: ModelContainer
    public private(set) var lastMutationAt: Date = Date()
    /// Which days' sessions changed when, so pages and caches keep what was worked out for days that didn't.
    @ObservationIgnored public private(set) var changeLog = StoreChangeLog()

    // Observable Shortcuts telemetry (lets iPhone & iPad confirm background automations are firing live)
    public private(set) var activeShortcutAppName: String?
    public private(set) var activeShortcutBundleID: String?
    public private(set) var activeShortcutCategoryID: String?
    public private(set) var activeShortcutStartDate: Date?
    public private(set) var lastShortcutEventAt: Date?
    public private(set) var lastShortcutEventSummary: String?

    public static let schema = Schema([
        ActivitySessionModel.self,
        WorkCategoryModel.self,
        CategorizationRuleModel.self,
        DeviceProfileModel.self,
        FocusSessionStateModel.self,
        ProjectModel.self,
        PlannedSessionModel.self
    ])

    private init() {
        LegacyMigration.copySettingsAndStoreIfNeeded()
        self.container = Self.makeModelContainer()
        LegacyMigration.renameRecordIDsIfNeeded(in: container.mainContext)
        seedDefaultsIfNeeded()
        updateLabelsIfNeeded()
        settleMusicIfNeeded()
        registerCurrentDevice()
        noteFirstLiveDay()
        refreshShortcutTelemetry()
    }

    private static func makeModelContainer() -> ModelContainer {
        do {
            let localConfig = ModelConfiguration(
                "Sum",
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .none
            )
            let container = try ModelContainer(for: schema, configurations: [localConfig])
            logger.info("Initialized local SwiftData store (Personal Team & zero-entitlement ready).")
            return container
        } catch {
            logger.error("Failed to open persistent SwiftData store (\(error.localizedDescription, privacy: .public)). Using in-memory fallback.")
            let memConfig = ModelConfiguration("SumMemory", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            return try! ModelContainer(for: schema, configurations: [memConfig])
        }
    }

    // MARK: - Default Seeding & Device Registration

    private static let seedRulesVersionKey = "io.sum.seed.rulesVersion"
    private static let currentSeedRulesVersion = 7

    public func seedDefaultsIfNeeded() {
        let context = container.mainContext
        do {
            let existingCategories = try context.fetch(FetchDescriptor<WorkCategoryModel>())
            let existingCategoryIDs = Set(existingCategories.map(\.categoryID))
            for descriptor in DefaultCatalog.categories where !existingCategoryIDs.contains(descriptor.id) {
                context.insert(WorkCategoryModel(descriptor: descriptor))
            }
            // System categories follow the catalog, so taxonomy and palette changes reach existing installs.
            let catalogByID = Dictionary(uniqueKeysWithValues: DefaultCatalog.categories.map { ($0.id, $0) })
            for model in existingCategories where model.isSystem {
                guard let d = catalogByID[model.categoryID] else { continue }
                // A new kind counts as an edit, so a device still on the old one doesn't bring it back.
                if model.kind != d.kind { model.updatedAt = model.updatedAt.addingTimeInterval(1) }
                model.name = d.name
                model.symbol = d.symbol
                model.colorHex = d.colorHex
                model.kind = d.kind
                model.sortOrder = d.sortOrder
            }

            let existingRules = try context.fetch(FetchDescriptor<CategorizationRuleModel>())
            let storedSeedVersion = UserDefaults.standard.integer(forKey: Self.seedRulesVersionKey)
            if existingRules.isEmpty || storedSeedVersion < Self.currentSeedRulesVersion {
                let existingRuleIDs = Set(existingRules.map(\.ruleID))
                for rule in DefaultCatalog.rules where !existingRuleIDs.contains(rule.id) {
                    context.insert(CategorizationRuleModel(descriptor: rule))
                }
                UserDefaults.standard.set(Self.currentSeedRulesVersion, forKey: Self.seedRulesVersionKey)
            }
            try context.save()
        } catch {
            Self.logger.error("Seeding defaults failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static let labelUpdateKey = "io.sum.labelUpdate.2026-12"

    /// Once: past sessions and the browser rules follow the new labels (see `LabelUpdate`). Each change is dated one
    /// second after the last edit, so every device makes the same one and any later edit still wins.
    private func updateLabelsIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.labelUpdateKey) else { return }
        let context = container.mainContext
        do {
            var rules: [CategorizationRuleDescriptor] = []
            for rule in try context.fetch(FetchDescriptor<CategorizationRuleModel>()) {
                if DefaultCatalog.browserRuleIDs.contains(rule.ruleID), rule.categoryID == DefaultCatalog.researchID {
                    rule.categoryID = DefaultCatalog.uncategorizedID
                    rule.updatedAt = rule.updatedAt.addingTimeInterval(1)
                }
                rules.append(rule.toDescriptor())
            }
            let sessions = try context.fetch(FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { $0.isSampleData == false }))
            let records = sessions.map { $0.toRecord() }
            let update = LabelUpdate(rules: rules, categories: allCategoryDescriptors(), blocks: WorkBlocks(records: records))
            var changed = 0
            for (session, record) in zip(sessions, records) {
                switch update.change(for: record) {
                case .relabel(let category): session.categoryID = category
                case .byHand: session.labelledByHand = true
                case nil: continue
                }
                session.updatedAt = session.updatedAt.addingTimeInterval(1)
                changed += 1
            }
            try context.save()
            UserDefaults.standard.set(true, forKey: Self.labelUpdateKey)
            Self.logger.info("Updated the labels of \(changed, privacy: .public) past sessions")
        } catch {
            Self.logger.error("Updating labels failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static let musicUpdateKey = "io.sum.labelUpdate.music.2026-12"

    /// Once: past visits to a music app longer than two minutes become entertainment, as new ones do. Dated one second
    /// after the last edit, like `updateLabelsIfNeeded`.
    private func settleMusicIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.musicUpdateKey) else { return }
        let context = container.mainContext
        let music = DefaultCatalog.breakID
        do {
            let sessions = try context.fetch(FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { $0.categoryID == music && $0.isSampleData == false }))
            let engine = currentRuleEngine()
            let blocks = try Self.workBlocks(in: context)
            for session in sessions {
                let category = engine.categorize(session.toRecord(), in: blocks)
                guard category != session.categoryID else { continue }
                session.categoryID = category
                session.updatedAt = session.updatedAt.addingTimeInterval(1)
            }
            try context.save()
            UserDefaults.standard.set(true, forKey: Self.musicUpdateKey)
        } catch {
            Self.logger.error("Updating music labels failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Works out the first day a Mac tracked live: scores start there (`FocusGoals.scoresFrom`).
    private func noteFirstLiveDay() {
        let source = SessionSource.macAutomatic.rawValue
        var first = FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.sourceRaw == source && $0.isSampleData == false }, sortBy: [SortDescriptor(\.startDate)]
        )
        first.fetchLimit = 1
        guard let session = try? container.mainContext.fetch(first).first else { return }
        FocusGoalStore.noteFirstLiveDay(session.startDate)
    }

    /// The times of the focus entries, and of the one `running`.
    nonisolated static func workBlocks(in context: ModelContext, running: EntrySpan? = nil) throws -> WorkBlocks {
        let entry = FocusEntry.bundleID
        return WorkBlocks(entries: try context.fetch(FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.isFocusSession == true && $0.bundleID == entry }
        )).map { EntrySpan(span($0.startDate, $0.endDate), learning: LearningApps.names(stored: $0.learningApps)) } + (running.map { [$0] } ?? []))
    }

    /// Empties old Mac estimates on days that have a score (the first import also filled those on a Mac that began
    /// tracking later). Dated a second after their last edit, so every Mac does the same.
    func emptyEstimatesOfCountedDays() throws {
        guard let start = FocusGoalStore.saved.countedFrom() else { return }
        let context = container.mainContext
        let source = SessionSource.imported.rawValue
        let found = try context.fetch(FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.sourceRaw == source && $0.startDate >= start && $0.endDate > $0.startDate }
        ))
        guard !found.isEmpty else { return }
        let touched = found.map { Self.span($0.startDate, $0.endDate) }
        for session in found {
            session.endDate = session.startDate
            session.updatedAt = session.updatedAt.addingTimeInterval(1)
        }
        try context.save()
        notifyLocalChangeForSync(touching: touched)
    }

    /// Takes in what Apple's log (or this Mac's old usage log) says. New sessions are dated when they ended, and the
    /// estimates they replace a second after their last edit: every Mac writes the same, and any edit by hand wins.
    func apply(added: [ActivityRecord], estimates: [ScreenLogUpdate.Estimate] = [], labels: [ScreenLogUpdate.Labels] = []) throws {
        let context = container.mainContext
        var touched: [DateInterval] = []
        func stored(_ ids: [String]) throws -> [String: ActivitySessionModel] {
            let found = try context.fetch(FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { ids.contains($0.sessionID) }))
            return Dictionary(found.map { ($0.sessionID, $0) }, uniquingKeysWith: { first, _ in first })
        }
        for from in stride(from: 0, to: added.count, by: 500) {
            let batch = added[from..<min(added.count, from + 500)]
            let existing = try stored(batch.map(\.id))
            for record in batch where existing[record.id] == nil {
                let model = ActivitySessionModel(record: record)
                model.updatedAt = model.endDate
                context.insert(model)
                touched.append(Self.span(model.startDate, model.endDate))
            }
        }
        let others = try stored(estimates.map(\.id) + labels.map(\.id))
        for estimate in estimates {
            guard let session = others[estimate.id], session.startDate < estimate.start else { continue }
            touched.append(Self.span(session.startDate, session.endDate))
            if estimate.start >= session.endDate {
                // Emptied, not moved: where it began says which device a log belongs to.
                session.endDate = session.startDate
            } else {
                session.startDate = estimate.start
            }
            session.updatedAt = session.updatedAt.addingTimeInterval(1)
        }
        for label in labels {
            guard let session = others[label.id] else { continue }
            if let category = label.categoryID { session.categoryID = category; session.labelledByHand = true }
            if label.notWatching { session.notWatching = true }
            session.updatedAt = Date()
            touched.append(Self.span(session.startDate, session.endDate))
        }
        try context.save()
        if !touched.isEmpty { notifyLocalChangeForSync(touching: touched) }
    }

    private static let wholeSecondsKey = "io.sum.sessionsInWholeSeconds"

    /// Once: cuts the dates of sessions saved before `wholeSecond` was used, as the other devices already have them.
    private func cutSessionsToWholeSeconds() {
        guard !UserDefaults.standard.bool(forKey: Self.wholeSecondsKey) else { return }
        let context = container.mainContext
        do {
            for session in try context.fetch(FetchDescriptor<ActivitySessionModel>()) {
                session.startDate = session.startDate.wholeSecond
                session.endDate = session.endDate.wholeSecond
            }
            try context.save()
            UserDefaults.standard.set(true, forKey: Self.wholeSecondsKey)
        } catch {
            Self.logger.error("Cutting sessions to whole seconds failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Empties a session, on this device and (with the next sync) on every other. Deleting the row would leave the
    /// other devices' copies, and their numbers, as they were.
    public func emptySession(_ session: ActivitySessionModel) {
        let span = Self.span(session.startDate, session.endDate)
        let context = container.mainContext
        if session.isSampleData {
            context.delete(session)
        } else {
            session.endDate = session.startDate
            session.updatedAt = Date()
        }
        try? context.save()
        notifyLocalChangeForSync(touching: [span])
    }

    /// Ends this Mac's automatic sessions at `date`: you were gone after it. Ones begun later are emptied.
    func cutTracking(after date: Date) {
        let context = container.mainContext
        let deviceID = DeviceIdentity.currentID
        let source = SessionSource.macAutomatic.rawValue
        let cut = date.wholeSecond
        let late = (try? context.fetch(FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.endDate > cut && $0.deviceID == deviceID && $0.sourceRaw == source && $0.isSampleData == false }
        ))) ?? []
        guard !late.isEmpty else { return }
        let touched = late.map { Self.span($0.startDate, $0.endDate) }
        for session in late {
            session.endDate = max(session.startDate, cut)
            session.updatedAt = Date()
        }
        try? context.save()
        notifyLocalChangeForSync(touching: touched)
    }

    /// "I wasn't watching": leaves entertainment sessions out of the focus score, or puts them back.
    public func setNotWatching(_ on: Bool, for ids: [String]) {
        let context = container.mainContext
        let sessions = (try? context.fetch(FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { ids.contains($0.sessionID) }))) ?? []
        for session in sessions {
            session.notWatching = on ? true : nil
            session.updatedAt = Date()
        }
        try? context.save()
        notifyLocalChangeForSync(touching: sessions.map { Self.span($0.startDate, $0.endDate) })
    }

    /// Files an app or site under a category for good: one rule, on every device, for past sessions too.
    public func fileUnder(_ categoryID: String, domain: String?, bundleID: String, appName: String) async -> Int {
        let context = container.mainContext
        // iPhone and iPad apps go by name: Shortcuts knows nothing else of them, Apple's log has their ID.
        let mac = DeviceKind.mac.rawValue
        let isMobile = ((try? context.fetchCount(FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { $0.bundleID == bundleID && $0.deviceKindRaw != mac }))) ?? 0) > 0
        let byName = bundleID.isEmpty || isMobile
        let field: RuleMatchField = domain != nil ? .domain : byName ? .appName : .bundleID
        let pattern = domain ?? (byName ? appName : bundleID)
        let fieldRaw = field.rawValue
        let exact = RuleMatchType.exact.rawValue
        let same = try? context.fetch(FetchDescriptor<CategorizationRuleModel>(
            predicate: #Predicate { $0.fieldRaw == fieldRaw && $0.matchTypeRaw == exact && $0.pattern == pattern }
        )).first
        if let same {
            same.categoryID = categoryID
            same.isEnabled = true
            same.updatedAt = Date()
        } else {
            context.insert(CategorizationRuleModel(descriptor: CategorizationRuleDescriptor(
                name: "Always \(domain ?? appName)", field: field, matchType: .exact, pattern: pattern,
                categoryID: categoryID, priority: field == .domain ? 96 : 82
            )))
        }
        try? context.save()
        let updated = await reapplyRules()
        if updated == 0 { triggerOutboundSync() }
        return updated
    }

    public func registerCurrentDevice() {
        cutSessionsToWholeSeconds()
        let context = container.mainContext
        let deviceID = DeviceIdentity.currentID
        do {
            let descriptor = FetchDescriptor<DeviceProfileModel>(
                predicate: #Predicate { $0.deviceID == deviceID }
            )
            let matches = try context.fetch(descriptor)
            if let existing = matches.first {
                existing.deviceName = DeviceIdentity.currentName
                existing.deviceKindRaw = DeviceIdentity.currentKind.rawValue
                existing.osVersion = DeviceIdentity.osVersionString
                existing.lastSeenAt = Date()
                for duplicate in matches.dropFirst() {
                    context.delete(duplicate)
                }
            } else {
                let profile = DeviceProfileModel(
                    deviceID: deviceID,
                    deviceName: DeviceIdentity.currentName,
                    deviceKind: DeviceIdentity.currentKind,
                    osVersion: DeviceIdentity.osVersionString
                )
                context.insert(profile)
            }
            try context.save()
        } catch {
            Self.logger.error("Device registration failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Queries & Rule Helpers

    public func currentRuleEngine() -> CategorizationEngine {
        let context = container.mainContext
        let rules = (try? context.fetch(FetchDescriptor<CategorizationRuleModel>())) ?? []
        let descriptors = rules.isEmpty ? DefaultCatalog.rules : rules.map { $0.toDescriptor() }
        return CategorizationEngine(rules: descriptors, categories: allCategoryDescriptors())
    }

    /// True while a focus entry runs. An iPhone or iPad that hasn't heard from the hub lately can't tell, so it says
    /// no; `checkEntryLabels` puts it right.
    public var isInWorkBlock: Bool {
        #if os(iOS)
        guard SharedTimerSync.shared.isCurrent else { return false }
        #endif
        return FocusTimerController.shared.isRunning
    }

    /// The entry under way, up to now.
    var runningBlock: EntrySpan? {
        guard isInWorkBlock, let entry = FocusTimerController.shared.entry else { return nil }
        return EntrySpan(Self.span(entry.start, Date()), learning: entry.learning)
    }

    /// Whether the running entry makes this app or site Learning: it would be Distraction, but was picked with "@".
    func isLearnedNow(_ categoryID: String, appName: String, windowTitle: String? = nil, domain: String? = nil) -> Bool {
        guard categoryID == DefaultCatalog.distractionID, isInWorkBlock, let names = FocusTimerController.shared.learning,
              let key = LearningApps.key(appName: appName, windowTitle: windowTitle, domain: domain) else { return false }
        return LearningApps.keys(names).contains(key)
    }

    @ObservationIgnored private var checkedEntries: WorkBlocks?

    /// Puts Leisure, Distraction, and stale `isFocusSession` flags right by the entries' real times (see `EntryLabels`),
    /// after a sync or immediately after a local entry edit/delete (`forceFor`). Edits are dated a second after the
    /// last one, so every device makes the same.
    func checkEntryLabels(forceFor forcedRanges: [DateInterval]? = nil) {
        let forced = forcedRanges != nil
        guard forced || SharedTimerSync.shared.isCurrent else { return }
        let context = container.mainContext
        do {
            let entries = try Self.workBlocks(in: context)
            let since: Date
            if let forcedRanges, let earliest = forcedRanges.map(\.start).min() {
                since = earliest.addingTimeInterval(-3600)
            } else {
                since = entries == checkedEntries ? Date().addingTimeInterval(-7 * 86_400) : .distantPast
            }
            // When forced by a local entry edit/delete, include sessions right up to now; otherwise avoid racing an entry
            // that just ended on another device and hasn't synced in yet.
            let until = forced ? Date().addingTimeInterval(60) : Date().addingTimeInterval(-120)
            let categories = allCategoryDescriptors()
            let ids = [DefaultCatalog.distractionID] + categories.filter { $0.kind == .leisure }.map(\.id)
            let activeBlocks = try Self.workBlocks(in: context, running: runningBlock)
            let labels = EntryLabels(engine: currentRuleEngine(), categories: categories, entries: activeBlocks)
            let focusBundle = FocusEntry.bundleID
            let labelCandidates = try context.fetch(FetchDescriptor<ActivitySessionModel>(predicate: #Predicate {
                (ids.contains($0.categoryID) || $0.learnedInEntry == true) && $0.isSampleData == false && $0.endDate >= since && $0.endDate < until
            }))
            let flaggedCandidates = try context.fetch(FetchDescriptor<ActivitySessionModel>(predicate: #Predicate {
                $0.isFocusSession == true && $0.bundleID != focusBundle && $0.bundleID != "io.sum.break" && $0.isSampleData == false && $0.endDate >= since && $0.endDate < until
            }))
            var seenIDs: Set<String> = []
            let sessions = (labelCandidates + flaggedCandidates).filter { seenIDs.insert($0.sessionID).inserted }
            var touched: [DateInterval] = []
            for session in sessions {
                let record = session.toRecord()
                if let pieces = labels.change(for: record), let first = pieces.first {
                    touched.append(Self.span(session.startDate, session.endDate))
                    let edited = session.updatedAt.addingTimeInterval(1)
                    session.categoryID = first.categoryID
                    session.learnedInEntry = first.isLearning ? true : nil
                    session.endDate = first.end
                    if !first.inEntry { session.isFocusSession = false }
                    session.updatedAt = edited
                    for piece in pieces.dropFirst() {
                        let id = EntryLabels.pieceID(of: record.id, at: piece.start)
                        guard try context.fetchCount(FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { $0.sessionID == id })) == 0 else { continue }
                        var rest = record
                        rest.id = id
                        rest.startDate = piece.start
                        rest.endDate = piece.end
                        rest.categoryID = piece.categoryID
                        rest.learnedInEntry = piece.isLearning ? true : nil
                        rest.isFocusSession = record.isFocusSession && piece.inEntry
                        rest.pickups = 0
                        rest.notifications = 0
                        let model = ActivitySessionModel(record: rest)
                        model.updatedAt = edited
                        context.insert(model)
                    }
                } else if session.isFocusSession && session.bundleID != focusBundle && session.bundleID != "io.sum.break"
                    && !activeBlocks.contains(record.startDate.addingTimeInterval(record.duration / 2)) {
                    // Clear ghost work-block flags left on regular app sessions after a focus entry was shortened or deleted.
                    touched.append(Self.span(session.startDate, session.endDate))
                    session.isFocusSession = false
                    session.updatedAt = session.updatedAt.addingTimeInterval(1)
                }
            }
            if !touched.isEmpty {
                try context.save()
                notifyLocalChangeForSync(touching: touched)
                Self.logger.info("Put \(touched.count, privacy: .public) labels right by the entries")
            }
            if !forced { checkedEntries = entries }
        } catch {
            Self.logger.error("Checking labels against entries failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func allCategoryDescriptors() -> [CategoryDescriptor] {
        let context = container.mainContext
        let models = (try? context.fetch(FetchDescriptor<WorkCategoryModel>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        return models.isEmpty ? DefaultCatalog.categories : models.map { $0.toDescriptor() }
    }

    // MARK: - Session Upsert & Batch Operations

    @discardableResult
    public func upsertSession(_ record: ActivityRecord, notifySync: Bool = true) -> ActivitySessionModel? {
        let context = container.mainContext
        let targetID = record.id
        do {
            let descriptor = FetchDescriptor<ActivitySessionModel>(
                predicate: #Predicate { $0.sessionID == targetID }
            )
            let existing = try context.fetch(descriptor)
            let model: ActivitySessionModel
            var touched = [Self.span(record.startDate, record.endDate)]
            if let first = existing.first {
                touched.append(Self.span(first.startDate, first.endDate))
                first.deviceName = record.deviceName
                first.bundleID = record.bundleID
                first.appName = record.appName
                first.windowTitle = record.windowTitle
                first.domain = record.domain
                // A category picked by hand stays while the tracker keeps saving the session.
                if first.labelledByHand != true { first.categoryID = record.categoryID }
                first.startDate = record.startDate.wholeSecond
                first.endDate = max(record.startDate, record.endDate).wholeSecond
                first.sourceRaw = record.source.rawValue
                first.isFocusSession = record.isFocusSession
                first.pickups = max(first.pickups, record.pickups)
                first.notifications = max(first.notifications, record.notifications)
                first.taskName = record.taskName
                first.projectID = record.projectID
                first.learningApps = LearningApps.stored(record.learning)
                first.learnedInEntry = record.learnedInEntry
                if record.offScreenConfirmed != nil { first.offScreenConfirmed = record.offScreenConfirmed }
                first.updatedAt = Date()
                model = first
                for dup in existing.dropFirst() { context.delete(dup) }
            } else {
                model = ActivitySessionModel(record: record)
                context.insert(model)
            }
            try context.save()
            didChange(touched)
            if record.bundleID == FocusEntry.bundleID { FocusEntryStore.shared.entriesDidChange() }
            if notifySync && !record.isSampleData {
                triggerOutboundSync()
            }
            return model
        } catch {
            Self.logger.error("Upsert session failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    public func upsertSessionsBatch(_ records: [ActivityRecord], notifySync: Bool = true) {
        guard !records.isEmpty else { return }
        let context = container.mainContext
        do {
            // Sample rows never match real ones, so they are left out of the lookup.
            let existing = try context.fetch(FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { $0.isSampleData == false }))
            var byID: [String: ActivitySessionModel] = [:]
            for item in existing {
                byID[item.sessionID] = item
            }

            var touched: [DateInterval] = []
            for record in records {
                touched.append(Self.span(record.startDate, record.endDate))
                if let match = byID[record.id] {
                    touched.append(Self.span(match.startDate, match.endDate))
                    match.endDate = max(match.startDate, record.endDate.wholeSecond)
                    if match.labelledByHand != true { match.categoryID = record.categoryID }
                    match.windowTitle = record.windowTitle
                    match.domain = record.domain
                    match.pickups = max(match.pickups, record.pickups)
                    match.notifications = max(match.notifications, record.notifications)
                    match.updatedAt = Date()
                } else {
                    let model = ActivitySessionModel(record: record)
                    context.insert(model)
                    byID[record.id] = model
                }
            }
            try context.save()
            didChange(touched)
            if notifySync && records.contains(where: { !$0.isSampleData }) {
                triggerOutboundSync()
            }
        } catch {
            Self.logger.error("Batch upsert failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Background Work

    /// Runs `work` off the main thread, so reads and writes over the whole history never block the UI.
    /// Work makes its own contexts (see `forEachSession`), and every model it loads goes when it ends.
    public func inBackground<T: Sendable>(_ work: @escaping @Sendable (ModelContainer) throws -> T) async throws -> T {
        let container = container
        return try await Task.detached(priority: .userInitiated) { try work(container) }.value
    }

    /// Visits every session matching `predicate`, oldest first, a batch at a time on a fresh context, saving any
    /// changes per batch. Memory stays flat however long the history is, where one big fetch (or `enumerate`)
    /// keeps every row alive until it ends.
    nonisolated public static func forEachSession(
        in container: ModelContainer,
        matching predicate: Predicate<ActivitySessionModel>? = nil,
        _ body: (ActivitySessionModel) throws -> Void
    ) throws {
        let batchSize = 5_000
        var offset = 0
        while try autoreleasepool(invoking: {
            let context = ModelContext(container)
            context.autosaveEnabled = false
            var descriptor = FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\ActivitySessionModel.startDate), SortDescriptor(\.sessionID)])
            descriptor.fetchOffset = offset
            descriptor.fetchLimit = batchSize
            let batch = try context.fetch(descriptor)
            try batch.forEach(body)
            if context.hasChanges { try context.save() }
            return batch.count == batchSize
        }) {
            offset += batchSize
        }
    }

    // MARK: - Sample Data

    /// Replaces the sample history (about three years on Mac, iPhone and iPad) and its projects in the background,
    /// in batches. Sample rows and projects are never synced or exported.
    public func loadSampleData() async {
        let engine = CategorizationEngine(rules: [], categories: allCategoryDescriptors())
        do {
            try await inBackground { container in
                try SumStore.deleteSampleData(in: container)
                let projects = ModelContext(container)
                for project in SampleDataGenerator.projects { projects.insert(ProjectModel(descriptor: project)) }
                try projects.save()
                let records = engine.contextualized(SampleDataGenerator.generate(referenceDate: Date()))
                // Sample IDs are deterministic and the old ones are gone, so rows go in without a lookup.
                for start in stride(from: 0, to: records.count, by: 2_000) {
                    try autoreleasepool {
                        let context = ModelContext(container)
                        context.autosaveEnabled = false
                        for record in records[start..<min(start + 2_000, records.count)] {
                            context.insert(ActivitySessionModel(record: record))
                        }
                        try context.save()
                    }
                }
            }
            UserDefaults.standard.set(Self.sampleDataVersion, forKey: Self.sampleDataVersionKey)
        } catch {
            Self.logger.error("Loading sample data failed: \(error.localizedDescription, privacy: .public)")
        }
        sampleDataDidChange()
    }

    /// The sample history this build makes. Bump it when the generator changes, so a loaded sample is replaced.
    /// 3: a timer entry with a task and a sample project for every work block. 4: Safari on unknown sites is Uncategorized.
    private static let sampleDataVersion = 4
    private static let sampleDataVersionKey = "io.sum.sampleDataVersion"

    /// Keeps a loaded sample current, at launch: an older generator's sample is replaced with this one's, and a
    /// sample that stops before today is extended to now. Does nothing when no sample is loaded.
    public func refreshSampleDataIfNeeded() async {
        let newestEnd = try? await inBackground { container -> Date? in
            var descriptor = FetchDescriptor<ActivitySessionModel>(
                predicate: #Predicate { $0.isSampleData == true },
                sortBy: [SortDescriptor(\.endDate, order: .reverse)]
            )
            descriptor.fetchLimit = 1
            return try ModelContext(container).fetch(descriptor).first?.endDate
        }
        guard let newestEnd = newestEnd ?? nil else { return }
        let current = UserDefaults.standard.integer(forKey: Self.sampleDataVersionKey) >= Self.sampleDataVersion
        guard !current || newestEnd < Calendar.current.startOfDay(for: Date()) else { return }
        await loadSampleData()
    }

    /// Removes every sample row in one batch delete, and the sample projects, in the background. Real history
    /// and projects are untouched.
    public func clearSampleData() async {
        do {
            try await inBackground { try SumStore.deleteSampleData(in: $0) }
        } catch {
            Self.logger.error("Removing sample data failed: \(error.localizedDescription, privacy: .public)")
        }
        sampleDataDidChange()
    }

    nonisolated private static func deleteSampleData(in container: ModelContainer) throws {
        let context = ModelContext(container)
        try context.delete(model: ActivitySessionModel.self, where: #Predicate { $0.isSampleData == true })
        // Projects are few: read them all and drop the sample's by their ID prefix.
        for project in try context.fetch(FetchDescriptor<ProjectModel>()) where SampleDataGenerator.isSampleProject(project.projectID) {
            context.delete(project)
        }
        try context.save()
    }

    /// Sample sessions and projects changed underneath: views reload, and the projects are read again.
    func sampleDataDidChange() {
        didChange(nil)
        FocusEntryStore.shared.reloadProjects()
        FocusEntryStore.shared.entriesDidChange()
    }

    public var hasSampleData: Bool {
        var descriptor = FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { $0.isSampleData == true })
        descriptor.fetchLimit = 1
        return ((try? container.mainContext.fetchCount(descriptor)) ?? 0) > 0
    }

    // MARK: - Re-applying Rules

    /// Re-labels every session with the current rules in the background, batch by batch; returns how many changed.
    public func reapplyRules() async -> Int {
        let engine = currentRuleEngine()
        let running = runningBlock
        let updated: Int
        do {
            updated = try await inBackground { container in
                let blocks = try Self.workBlocks(in: ModelContext(container), running: running)
                var updated = 0
                try SumStore.forEachSession(in: container) { session in
                    let category = engine.categorize(session.toRecord(), in: blocks)
                    guard session.categoryID != category else { return }
                    // Its entry made it Learning: that stands while the app is leisure by the rules.
                    if session.learnedInEntry == true, category == DefaultCatalog.distractionID { return }
                    session.learnedInEntry = nil
                    session.categoryID = category
                    session.updatedAt = Date()
                    updated += 1
                }
                return updated
            }
        } catch {
            Self.logger.error("Recategorize failed: \(error.localizedDescription, privacy: .public)")
            return 0
        }
        didChange(nil)
        if updated > 0 { triggerOutboundSync() }
        return updated
    }

    /// Starts re-applying the rules in the background, for callers that don't wait for the count.
    @discardableResult
    public func recategorizeAllSessions() -> Task<Int, Never> {
        Task { await reapplyRules() }
    }

    /// Sessions were changed or deleted elsewhere: `touching` the times they had, when known (nil: any day).
    public func notifyLocalChangeForSync(touching ranges: [DateInterval]? = nil) {
        didChange(ranges)
        triggerOutboundSync()
    }

    /// The focus goal came from another device: every score may differ.
    func goalsDidChange() { didChange(nil) }

    /// Notes what changed, for the log and for views watching `lastMutationAt`. Each stamp is later than the last.
    private func didChange(_ ranges: [DateInterval]?) {
        let now = max(Date(), lastMutationAt.addingTimeInterval(0.001))
        if let ranges { changeLog.record(ranges, at: now) } else { changeLog.record(nil, at: now) }
        lastMutationAt = now
    }

    /// Categories and rules: the newest edit, to the second, then the same one everywhere.
    private static func replaces<T: Equatable>(_ new: Date, _ incoming: T, _ old: Date, _ existing: T) -> Bool {
        SyncOrder.replaces(incoming: new, incomingKey: String(describing: incoming), isFromOwner: false,
                           existing: old, existingKey: String(describing: existing), isEntry: true)
    }

    nonisolated static func span(_ start: Date, _ end: Date) -> DateInterval {
        DateInterval(start: start, end: max(start, end))
    }

    private func triggerOutboundSync() {
        HubSyncEngine.shared.scheduleDebouncedSync()
    }

    // MARK: - Conflict-Free Sync Bundle Build & Merge

    public func buildSyncBundle(onlyCurrentDeviceSessions: Bool) -> SyncBundle {
        let context = container.mainContext
        let currentID = DeviceIdentity.currentID

        // Only real sessions are read (and only this device's when asked, plus every focus entry: entries can be
        // edited on any device, and the newest edit wins wherever it arrives), never the sample history.
        // Other devices' sessions go too while the hub lacks them or has an older copy (see `noteUnshared`).
        let focusBundle = FocusEntry.bundleID
        let unshared = Array(unsharedSessions)
        let predicate = onlyCurrentDeviceSessions
            ? #Predicate<ActivitySessionModel> {
                $0.isSampleData == false && ($0.deviceID == currentID || $0.bundleID == focusBundle || unshared.contains($0.sessionID))
            }
            : #Predicate<ActivitySessionModel> { $0.isSampleData == false }
        let exportedSessions = ((try? context.fetch(FetchDescriptor(predicate: predicate))) ?? [])
            .map { s in
                SyncedSessionDTO(
                    sessionID: s.sessionID,
                    deviceID: s.deviceID,
                    deviceName: s.deviceName,
                    deviceKind: s.deviceKind,
                    bundleID: s.bundleID,
                    appName: s.appName,
                    windowTitle: s.windowTitle,
                    domain: s.domain,
                    categoryID: s.categoryID,
                    startDate: s.startDate,
                    endDate: s.endDate,
                    source: s.source,
                    isFocusSession: s.isFocusSession,
                    pickups: s.pickups,
                    notifications: s.notifications,
                    notes: s.notes,
                    updatedAt: s.updatedAt,
                    taskName: s.taskName,
                    projectID: s.projectID,
                    labelledByHand: s.labelledByHand,
                    notWatching: s.notWatching,
                    learningApps: s.learningApps,
                    learnedInEntry: s.learnedInEntry,
                    offScreenConfirmed: s.offScreenConfirmed
                )
            }

        let allCategories = (try? context.fetch(FetchDescriptor<WorkCategoryModel>())) ?? []
        let exportedCategories = allCategories.map {
            SyncedCategoryDTO(descriptor: $0.toDescriptor(), updatedAt: $0.updatedAt)
        }

        let allRules = (try? context.fetch(FetchDescriptor<CategorizationRuleModel>())) ?? []
        let exportedRules = allRules.map {
            SyncedRuleDTO(descriptor: $0.toDescriptor(), updatedAt: $0.updatedAt)
        }

        let allDevices = (try? context.fetch(FetchDescriptor<DeviceProfileModel>())) ?? []
        let exportedDevices = allDevices
            .filter { !onlyCurrentDeviceSessions || $0.deviceID == currentID }
            .map {
                SyncedDeviceDTO(
                    deviceID: $0.deviceID,
                    deviceName: $0.deviceName,
                    deviceKind: $0.deviceKind,
                    osVersion: $0.osVersion,
                    lastSeenAt: $0.lastSeenAt
                )
            }

        return SyncBundle(
            senderDeviceID: currentID,
            senderDeviceName: DeviceIdentity.currentName,
            senderDeviceKind: DeviceIdentity.currentKind,
            devices: exportedDevices,
            categories: exportedCategories,
            rules: exportedRules,
            sessions: exportedSessions,
            projects: FocusEntryStore.shared.syncPayload()
        )
    }

    /// Sessions of other devices edited here, or that no other device sends: without them in this device's upload the
    /// rest would never hear of them, and their numbers would differ.
    public private(set) var unsharedSessions: Set<String> = []

    /// Works out `unsharedSessions` against what every other device sent. True when there is something new to send.
    func noteUnshared(against bundles: [SyncBundle]) -> Bool {
        var latest: [String: Date] = [:]
        for bundle in bundles {
            for dto in bundle.sessions { latest[dto.sessionID] = max(latest[dto.sessionID] ?? .distantPast, dto.updatedAt.wholeSecond) }
        }
        let currentID = DeviceIdentity.currentID
        let focusBundle = FocusEntry.bundleID
        let others = (try? container.mainContext.fetch(FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.isSampleData == false && $0.deviceID != currentID && $0.bundleID != focusBundle }
        ))) ?? []
        let found = Set(others.filter { $0.updatedAt.wholeSecond > latest[$0.sessionID] ?? .distantPast }.map(\.sessionID))
        defer { unsharedSessions = found }
        return !found.isSubset(of: unsharedSessions)
    }

    @discardableResult
    public func mergeSyncBundle(_ bundle: SyncBundle) -> SyncMergeReport {
        let context = container.mainContext
        var sessionsAdded = 0
        var sessionsUpdated = 0
        var devicesMerged = 0
        var focusEntriesChanged = false

        do {
            // 1. Merge Devices (Last-Seen wins)
            let existingDevices = try context.fetch(FetchDescriptor<DeviceProfileModel>())
            var devicesByID = Dictionary(uniqueKeysWithValues: existingDevices.map { ($0.deviceID, $0) })
            for dto in bundle.devices {
                if let match = devicesByID[dto.deviceID] {
                    if dto.lastSeenAt > match.lastSeenAt {
                        match.deviceName = dto.deviceName
                        match.deviceKindRaw = dto.deviceKind.rawValue
                        match.osVersion = dto.osVersion
                        match.lastSeenAt = dto.lastSeenAt
                        devicesMerged += 1
                    }
                } else {
                    let model = DeviceProfileModel(
                        deviceID: dto.deviceID,
                        deviceName: dto.deviceName,
                        deviceKind: dto.deviceKind,
                        osVersion: dto.osVersion,
                        lastSeenAt: dto.lastSeenAt
                    )
                    context.insert(model)
                    devicesByID[dto.deviceID] = model
                    devicesMerged += 1
                }
            }

            // 2. Merge Categories (Last-Write-Wins)
            let existingCats = try context.fetch(FetchDescriptor<WorkCategoryModel>())
            var catsByID = Dictionary(uniqueKeysWithValues: existingCats.map { ($0.categoryID, $0) })
            for dto in bundle.categories {
                if let match = catsByID[dto.descriptor.id] {
                    if Self.replaces(dto.updatedAt, dto.descriptor, match.updatedAt, match.toDescriptor()) {
                        match.name = dto.descriptor.name
                        match.symbol = dto.descriptor.symbol
                        match.colorHex = dto.descriptor.colorHex
                        match.kindRaw = dto.descriptor.kind.rawValue
                        match.sortOrder = dto.descriptor.sortOrder
                        match.updatedAt = dto.updatedAt
                    }
                } else {
                    let model = WorkCategoryModel(descriptor: dto.descriptor)
                    model.updatedAt = dto.updatedAt
                    context.insert(model)
                    catsByID[dto.descriptor.id] = model
                }
            }

            // 3. Merge Rules (Last-Write-Wins)
            let existingRules = try context.fetch(FetchDescriptor<CategorizationRuleModel>())
            var rulesByID = Dictionary(uniqueKeysWithValues: existingRules.map { ($0.ruleID, $0) })
            for dto in bundle.rules {
                if let match = rulesByID[dto.descriptor.id] {
                    if Self.replaces(dto.updatedAt, dto.descriptor, match.updatedAt, match.toDescriptor()) {
                        match.name = dto.descriptor.name
                        match.fieldRaw = dto.descriptor.field.rawValue
                        match.matchTypeRaw = dto.descriptor.matchType.rawValue
                        match.pattern = dto.descriptor.pattern
                        match.categoryID = dto.descriptor.categoryID
                        match.priority = dto.descriptor.priority
                        match.isEnabled = dto.descriptor.isEnabled
                        match.updatedAt = dto.updatedAt
                    }
                } else {
                    let model = CategorizationRuleModel(descriptor: dto.descriptor)
                    model.updatedAt = dto.updatedAt
                    context.insert(model)
                    rulesByID[dto.descriptor.id] = model
                }
            }

            // 4. Merge Sessions (Last-Write-Wins by sessionID)
            let existingSessions = try context.fetch(FetchDescriptor<ActivitySessionModel>(predicate: #Predicate { $0.isSampleData == false }))
            var sessionsByID: [String: ActivitySessionModel] = [:]
            for s in existingSessions {
                sessionsByID[s.sessionID] = s
            }

            var touched: [DateInterval] = []
            for dto in bundle.sessions {
                if let match = sessionsByID[dto.sessionID] {
                    if SyncOrder.replaces(
                        incoming: dto.updatedAt, incomingKey: dto.orderKey, isFromOwner: dto.deviceID == bundle.senderDeviceID,
                        existing: match.updatedAt, existingKey: match.orderKey, isEntry: dto.bundleID == FocusEntry.bundleID
                    ) {
                        match.deviceID = dto.deviceID
                        match.deviceKindRaw = dto.deviceKind.rawValue
                        touched.append(Self.span(match.startDate, match.endDate))
                        touched.append(Self.span(dto.startDate, dto.endDate))
                        match.deviceName = dto.deviceName
                        match.bundleID = dto.bundleID
                        match.appName = dto.appName
                        match.windowTitle = dto.windowTitle
                        match.domain = dto.domain
                        match.categoryID = dto.categoryID
                        match.startDate = dto.startDate
                        match.endDate = max(dto.startDate, dto.endDate)
                        match.sourceRaw = dto.source.rawValue
                        match.isFocusSession = dto.isFocusSession
                        match.pickups = dto.pickups
                        match.notifications = dto.notifications
                        match.notes = dto.notes
                        match.taskName = dto.taskName
                        match.projectID = dto.projectID
                        match.labelledByHand = dto.labelledByHand
                        match.notWatching = dto.notWatching
                        match.learningApps = dto.learningApps
                        match.learnedInEntry = dto.learnedInEntry
                        match.offScreenConfirmed = dto.offScreenConfirmed
                        match.updatedAt = dto.updatedAt
                        sessionsUpdated += 1
                        if dto.bundleID == FocusEntry.bundleID { focusEntriesChanged = true }
                    }
                } else {
                    let model = ActivitySessionModel(
                        sessionID: dto.sessionID,
                        deviceID: dto.deviceID,
                        deviceName: dto.deviceName,
                        deviceKind: dto.deviceKind,
                        bundleID: dto.bundleID,
                        appName: dto.appName,
                        windowTitle: dto.windowTitle,
                        domain: dto.domain,
                        categoryID: dto.categoryID,
                        startDate: dto.startDate,
                        endDate: dto.endDate,
                        source: dto.source,
                        isFocusSession: dto.isFocusSession,
                        isSampleData: false,
                        pickups: dto.pickups,
                        notifications: dto.notifications,
                        notes: dto.notes,
                        taskName: dto.taskName,
                        projectID: dto.projectID
                    )
                    model.labelledByHand = dto.labelledByHand
                    model.notWatching = dto.notWatching
                    model.learningApps = dto.learningApps
                    model.learnedInEntry = dto.learnedInEntry
                    model.offScreenConfirmed = dto.offScreenConfirmed
                    model.updatedAt = dto.updatedAt
                    context.insert(model)
                    sessionsByID[dto.sessionID] = model
                    sessionsAdded += 1
                    touched.append(Self.span(dto.startDate, dto.endDate))
                    if dto.bundleID == FocusEntry.bundleID { focusEntriesChanged = true }
                }
            }

            try context.save()
            noteFirstLiveDay()
            didChange(touched)
            if focusEntriesChanged { FocusEntryStore.shared.entriesDidChange() }

            // 5. Merge Projects (Last-Write-Wins), from bundles that carry them
            if let projects = bundle.projects { FocusEntryStore.shared.merge(projects) }
        } catch {
            Self.logger.error("Merge sync bundle failed: \(error.localizedDescription, privacy: .public)")
        }

        return SyncMergeReport(
            sessionsAdded: sessionsAdded,
            sessionsUpdated: sessionsUpdated,
            devicesMerged: devicesMerged
        )
    }

    public func importJSON(_ data: Data) throws -> Int {
        let envelope = try DataExporter.decodeJSON(data)
        let context = container.mainContext

        let existingCats = Set(((try? context.fetch(FetchDescriptor<WorkCategoryModel>())) ?? []).map(\.categoryID))
        for cat in envelope.categories where !existingCats.contains(cat.id) {
            context.insert(WorkCategoryModel(descriptor: cat))
        }

        let existingRules = Set(((try? context.fetch(FetchDescriptor<CategorizationRuleModel>())) ?? []).map(\.ruleID))
        for rule in envelope.rules where !existingRules.contains(rule.id) {
            context.insert(CategorizationRuleModel(descriptor: rule))
        }
        try context.save()

        upsertSessionsBatch(envelope.sessions)
        return envelope.sessions.count
    }

    // MARK: - Shortcuts / App Intents Open-Session Handshake

    private struct PendingShortcutSession: Codable {
        var sessionID: String
        var appName: String
        var bundleID: String
        var categoryID: String
        var startDate: Date
    }

    public func refreshShortcutTelemetry() {
        lastShortcutEventAt = UserDefaults.standard.object(forKey: Self.lastShortcutEventAtKey) as? Date
        lastShortcutEventSummary = UserDefaults.standard.string(forKey: Self.lastShortcutEventSummaryKey)

        if let data = UserDefaults.standard.data(forKey: Self.openShortcutSessionKey),
           let pending = try? JSONDecoder().decode(PendingShortcutSession.self, from: data) {
            // Auto-expire abandoned open sessions older than 4 hours
            if Date().timeIntervalSince(pending.startDate) > 4 * 3600 {
                _ = finalizePendingShortcutSession(matchingAppName: nil, endedAt: pending.startDate.addingTimeInterval(3 * 3600))
                return
            }
            activeShortcutAppName = pending.appName
            activeShortcutBundleID = pending.bundleID
            activeShortcutCategoryID = pending.categoryID
            activeShortcutStartDate = pending.startDate
        } else {
            activeShortcutAppName = nil
            activeShortcutBundleID = nil
            activeShortcutCategoryID = nil
            activeShortcutStartDate = nil
        }
    }

    private func recordShortcutTelemetry(summary: String, at date: Date = Date()) {
        UserDefaults.standard.set(date, forKey: Self.lastShortcutEventAtKey)
        UserDefaults.standard.set(summary, forKey: Self.lastShortcutEventSummaryKey)
        lastShortcutEventAt = date
        lastShortcutEventSummary = summary
    }

    public func handleShortcutAppOpened(
        appName: String,
        bundleID: String?,
        categoryHint: String?
    ) {
        let now = Date()
        let appName = ScreenAppNames.clean(appName)
        finalizePendingShortcutSession(endedAt: now)

        let engine = currentRuleEngine()
        let resolvedBundle = bundleID?.isEmpty == false ? bundleID! : CategorizationEngine.shortcutBundleID(appName)
        let resolvedCategory: String
        if let hint = categoryHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            let cats = allCategoryDescriptors()
            resolvedCategory = cats.first(where: { $0.name.localizedCaseInsensitiveCompare(hint) == .orderedSame || $0.id.localizedCaseInsensitiveCompare(hint) == .orderedSame })?.id
                ?? engine.categorize(bundleID: resolvedBundle, appName: appName, inWorkBlock: isInWorkBlock)
        } else {
            resolvedCategory = engine.categorize(bundleID: resolvedBundle, appName: appName, inWorkBlock: isInWorkBlock)
        }

        let pending = PendingShortcutSession(
            sessionID: UUID().uuidString,
            appName: appName,
            bundleID: resolvedBundle,
            categoryID: resolvedCategory,
            startDate: now
        )
        if let data = try? JSONEncoder().encode(pending) {
            UserDefaults.standard.set(data, forKey: Self.openShortcutSessionKey)
        }
        activeShortcutAppName = pending.appName
        activeShortcutBundleID = pending.bundleID
        activeShortcutCategoryID = pending.categoryID
        activeShortcutStartDate = pending.startDate
        recordShortcutTelemetry(summary: "Opened \(appName)", at: now)
        let catKind = allCategoryDescriptors().first(where: { $0.id == resolvedCategory })?.kind
        if catKind?.isProductive == true {
            FocusTimerController.shared.noteMobileWorkActivity(at: now)
        }
        registerCurrentDevice()
    }

    @discardableResult
    public func finalizePendingShortcutSession(
        matchingAppName: String? = nil,
        endedAt: Date = Date()
    ) -> TimeInterval? {
        guard let data = UserDefaults.standard.data(forKey: Self.openShortcutSessionKey),
              let pending = try? JSONDecoder().decode(PendingShortcutSession.self, from: data) else {
            return nil
        }
        if let matchingAppName, !matchingAppName.isEmpty,
           pending.appName.localizedCaseInsensitiveCompare(ScreenAppNames.clean(matchingAppName)) != .orderedSame {
            guard endedAt.timeIntervalSince(pending.startDate) > 4 * 3600 else { return nil }
        }
        UserDefaults.standard.removeObject(forKey: Self.openShortcutSessionKey)
        activeShortcutAppName = nil
        activeShortcutBundleID = nil
        activeShortcutCategoryID = nil
        activeShortcutStartDate = nil

        // Without its "closed", an app would run on until the next one. Music is the likeliest to be left behind, so it
        // gets 10 minutes; Apple's log sets the real time later.
        let longest: TimeInterval = pending.categoryID == DefaultCatalog.breakID ? 10 * 60 : 3 * 3600
        let clampedEnd = min(endedAt, pending.startDate.addingTimeInterval(longest))
        let duration = clampedEnd.timeIntervalSince(pending.startDate)
        guard duration >= 3 else {
            recordShortcutTelemetry(summary: "Ignored brief \(pending.appName) (<3s)", at: endedAt)
            return nil
        }

        let category = currentRuleEngine().settled(pending.categoryID, lasting: duration, inWorkBlock: isInWorkBlock)
        let isLearned = isLearnedNow(category, appName: pending.appName)
        let record = ActivityRecord(
            id: pending.sessionID,
            deviceID: DeviceIdentity.currentID,
            deviceName: DeviceIdentity.currentName,
            deviceKind: DeviceIdentity.currentKind,
            bundleID: pending.bundleID,
            appName: pending.appName,
            categoryID: isLearned ? DefaultCatalog.researchID : category,
            startDate: pending.startDate,
            endDate: clampedEnd,
            source: .iosShortcut,
            learnedInEntry: isLearned ? true : nil
        )
        upsertSession(record)
        let catKind = allCategoryDescriptors().first(where: { $0.id == record.categoryID })?.kind
        if catKind?.isProductive == true {
            FocusTimerController.shared.noteMobileWorkActivity(at: clampedEnd)
        }
        recordShortcutTelemetry(summary: "Logged \(pending.appName) (\(DurationFormatting.compact(duration)))", at: endedAt)
        return duration
    }
}
