import AppIntents
import Foundation
import SwiftData
import SumCore

// MARK: - 1. Silent Shortcuts Personal Automation: App Opened

public struct LogAppOpenedIntent: AppIntent {
    public static let title: LocalizedStringResource = "Log App Opened"
    public static let description = IntentDescription(
        "Starts tracking an app session silently on this device and syncs via iCloud. Connect to an iOS Shortcuts Personal Automation ('When App Is Opened -> Run Immediately')."
    )
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "App Name")
    public var appName: String

    @Parameter(title: "Bundle ID", default: nil)
    public var bundleID: String?

    @Parameter(title: "Category", default: nil)
    public var categoryName: String?

    public init() {}

    public init(appName: String, bundleID: String? = nil, categoryName: String? = nil) {
        self.appName = appName
        self.bundleID = bundleID
        self.categoryName = categoryName
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        SumStore.shared.handleShortcutAppOpened(
            appName: appName,
            bundleID: bundleID,
            categoryHint: categoryName
        )
        return .result(dialog: "Started tracking \(appName).")
    }
}

// MARK: - 2. Silent Shortcuts Personal Automation: App Closed

public struct LogAppClosedIntent: AppIntent {
    public static let title: LocalizedStringResource = "Log App Closed"
    public static let description = IntentDescription(
        "Stops tracking the active app session on this device and saves the duration to sum. & iCloud. Connect to an iOS Shortcuts Personal Automation ('When App Is Closed -> Run Immediately')."
    )
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "App Name", default: nil)
    public var appName: String?

    public init() {}

    public init(appName: String? = nil) {
        self.appName = appName
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        if let duration = SumStore.shared.finalizePendingShortcutSession(matchingAppName: appName) {
            await HubSyncEngine.shared.flushOutboundSnapshotNow()
            let assessment = FocusTimerController.shared.checkStaleTimer(force: true)
            NotificationManager.shared.evaluateOffTaskMobileNudge(assessment: assessment)
            #if os(iOS)
            await LiveActivityManager.shared.syncAndWait()
            #endif
            return .result(dialog: "Logged \(DurationFormatting.compact(duration)) on \(DeviceIdentity.currentName).")
        }
        return .result(dialog: "No active app session to close.")
    }
}

// MARK: - 3. Direct Usage Log Intent (Shortcuts / Siri / Quick Capture)

public struct LogTimeEntryIntent: AppIntent {
    public static let title: LocalizedStringResource = "Log App Usage"
    public static let description = IntentDescription(
        "Logs a completed app or activity duration directly to sum. and syncs across all your Apple devices."
    )
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "App or Activity")
    public var appName: String

    @Parameter(title: "Minutes")
    public var minutes: Double

    @Parameter(title: "Website Domain", default: nil)
    public var domain: String?

    @Parameter(title: "Category", default: nil)
    public var categoryName: String?

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let clampedMinutes = max(1, min(720, minutes))
        let end = Date()
        let start = end.addingTimeInterval(-clampedMinutes * 60)

        let store = SumStore.shared
        let engine = store.currentRuleEngine()
        let bundleID = "logged.\(appName.lowercased().replacingOccurrences(of: " ", with: "."))"
        let resolvedDomain = DomainExtractor.normalizeDomain(domain)

        let resolvedCategory: String
        if let categoryName, !categoryName.isEmpty,
           let matched = store.allCategoryDescriptors().first(where: {
               $0.name.localizedCaseInsensitiveCompare(categoryName) == .orderedSame
           }) {
            resolvedCategory = matched.id
        } else {
            resolvedCategory = engine.categorize(bundleID: bundleID, appName: appName, domain: resolvedDomain, inWorkBlock: store.isInWorkBlock)
        }

        let record = ActivityRecord(
            deviceID: DeviceIdentity.currentID,
            deviceName: DeviceIdentity.currentName,
            deviceKind: DeviceIdentity.currentKind,
            bundleID: bundleID,
            appName: appName,
            domain: resolvedDomain,
            categoryID: resolvedCategory,
            startDate: start,
            endDate: end,
            source: .iosShortcut
        )
        store.upsertSession(record)
        await HubSyncEngine.shared.flushOutboundSnapshotNow()

        return .result(dialog: "Logged \(DurationFormatting.compact(clampedMinutes * 60)) of \(appName).")
    }
}

// MARK: - 4. Focus Session Intents

/// What a focus intent adds after stopping the timer while committed blocking runs on.
@MainActor
private func blockingNote(_ focus: FocusTimerController) -> String {
    guard let until = focus.lockedUntil else { return "" }
    return " Blocking stays on until \(EndTime.text(until)); only Emergency Exit in sum. ends it sooner."
}

public struct StartFocusSessionIntent: AppIntent {
    public static let title: LocalizedStringResource = "Start Focus Session"
    public static let description = IntentDescription(
        "Starts a sum. focus timer, on a task and project if given. With no minutes it runs until you stop it. With Block apps on, your block list is blocked on the Mac and other devices count it as a block. If a session is running, switches it to the task instead."
    )
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "Task", description: "What you're working on.", default: nil)
    public var task: String?

    @Parameter(title: "Project", description: "A project's name; a new name creates it.", default: nil)
    public var project: String?

    @Parameter(title: "Duration (Minutes)", description: "Leave empty to run until you stop it.", default: nil)
    public var minutes: Int?

    @Parameter(title: "Block apps", description: "Leave empty to use your last choice in sum.", default: nil)
    public var blockApps: Bool?

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let focus = FocusTimerController.shared
        let projectID = project.flatMap { FocusEntryStore.shared.createProject(named: $0)?.id }
        let label = FocusEntry.cleanTask(task) ?? project.flatMap(ProjectDescriptor.cleanName)
        let dialog: IntentDialog
        if focus.isRunning {
            guard label != nil else { return .result(dialog: "A focus session is already running.") }
            focus.switchTask(to: task, projectID: projectID ?? (task == nil ? nil : focus.projectID))
            dialog = "Switched to \(label ?? "")."
        } else {
            let blocks = blockApps ?? FocusTimerController.rememberedBlocksApps
            if let minutes {
                let minutes = max(5, min(1435, minutes))
                focus.start(minutes: minutes, task: task, projectID: projectID, blocksApps: blocks)
                let until = Date().addingTimeInterval(TimeInterval(minutes) * 60).formatted(date: .omitted, time: .shortened)
                dialog = blocks
                    ? "Focus on, blocking locked until \(until). You can stop the timer; blocking holds until then."
                    : "Focus on for \(minutes) minutes, not blocking."
            } else {
                focus.start(task: task, projectID: projectID, blocksApps: blocks)
                dialog = "Focus on\(label.map { ": \($0)" } ?? "") until you stop it\(blocks ? "" : ", not blocking")."
            }
        }
        await HubSyncEngine.shared.flushOutboundSnapshotNow()
        #if os(iOS)
        await LiveActivityManager.shared.syncAndWait()
        #endif
        return .result(dialog: dialog)
    }
}

public struct StopFocusSessionIntent: AppIntent {
    public static let title: LocalizedStringResource = "Stop Focus Session"
    public static let description = IntentDescription(
        "Stops the running sum. focus timer and saves it. Blocking you committed to (a planned session, a timer locked until a time, or a scheduled block) stays on until its end: only Emergency Exit in sum. ends it sooner."
    )
    public static let openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let focus = FocusTimerController.shared
        // The timer stops; committed blocking runs on to its end.
        if let elapsed = focus.stopSession() {
            await HubSyncEngine.shared.flushOutboundSnapshotNow()
            #if os(iOS)
            await LiveActivityManager.shared.syncAndWait()
            #endif
            return .result(dialog: "Saved \(DurationFormatting.compact(elapsed)) of focus.\(blockingNote(focus))")
        }
        return .result(dialog: "No active focus session.")
    }
}

// MARK: - 5. Today Summary Intent (Siri / Spotlight / Widgets / Shortcuts)

/// For a Shortcuts automation on iPhone or iPad, "When Instagram is opened": true while a focus block is on,
/// whether started on this device, started on a Mac, or scheduled. Only sessions that block count: a timer
/// with blocking off doesn't. Follow it with If true → Go to Home Screen.
/// Answers from what this device knows (schedules work offline; a Mac's block arrives with the last sync).
public struct IsFocusOnIntent: AppIntent {
    public static let title: LocalizedStringResource = "Is sum. Focus On"
    public static let description = IntentDescription(
        "True while a focus block is on: a timer with Block apps on, started here or on your Mac (with or without an end), or a scheduled block. Timers with blocking off don't count. In an automation 'When an app is opened', follow it with If true → Go to Home Screen."
    )
    public static let openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value: FocusSync.isBlockOn())
    }
}

/// For an NFC tag (a Shortcuts automation "When NFC tag is scanned"), like Brick: starts a focus session,
/// or stops the one running. Committed blocking still runs to its end: only Emergency Exit ends it sooner.
public struct ToggleFocusIntent: AppIntent {
    public static let title: LocalizedStringResource = "Toggle sum. Focus"
    public static let description = IntentDescription(
        "Starts a focus session, or ends the one running. Minutes 0 runs until you toggle it off. Made for an NFC tag automation."
    )
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "Minutes", description: "0 runs until you toggle it off.", default: 60)
    public var minutes: Int

    @Parameter(title: "Block apps", description: "Leave empty to use your last choice in sum.", default: nil)
    public var blockApps: Bool?

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let focus = FocusTimerController.shared
        let dialog: IntentDialog
        if focus.isRunning {
            focus.stopSession()
            dialog = "Timer stopped.\(blockingNote(focus))"
        } else if minutes <= 0 {
            focus.start(blocksApps: blockApps)
            dialog = "Focus on until you toggle it off."
        } else {
            let minutes = max(5, min(1435, minutes))
            focus.start(minutes: minutes, blocksApps: blockApps)
            dialog = "Focus on for \(minutes) minutes."
        }
        // Shortcuts may suspend sum. right after this returns: tell the other devices now.
        await HubSyncEngine.shared.flushOutboundSnapshotNow()
        #if os(iOS)
        await LiveActivityManager.shared.syncAndWait()
        #endif
        return .result(dialog: dialog)
    }
}

public struct GetTodayFocusSummaryIntent: AppIntent {
    public static let title: LocalizedStringResource = "Get Today's sum. Summary"
    public static let description = IntentDescription("Returns today's aggregated time across Mac, iPhone, and iPad along with your Focus Score.")
    public static let openAppWhenRun: Bool = false

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let store = SumStore.shared
        let context = store.container.mainContext
        // Only what today touches, and only real data: never the whole history.
        let start = Calendar.current.startOfDay(for: Date())
        let sessions = (try? context.fetch(FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.endDate > start && $0.isSampleData == false }
        ))) ?? []
        let records = sessions.map { $0.toRecord() }
        let categories = store.allCategoryDescriptors()
        let snapshot = AnalyticsEngine.compute(
            records: records,
            categories: categories,
            filter: .preset(.today),
            goals: FocusGoalStore.saved
        )

        let summary: String
        if snapshot.isEmpty {
            summary = "No time tracked yet today."
        } else {
            let deviceParts = snapshot.byDeviceKind.map {
                "\($0.kind.displayName) \(DurationFormatting.compact($0.duration))"
            }.joined(separator: ", ")
            summary = "Today: \(DurationFormatting.compact(snapshot.wallClockDuration)) active (\(deviceParts)), \(DurationFormatting.compact(snapshot.attention.focus)) of focus. " + (snapshot.score == nil ? "Day off." : "Focus Score \(snapshot.focusScore)/100.")
        }
        return .result(value: summary, dialog: "\(summary)")
    }
}

// MARK: - App Shortcuts Discovery

public struct SumShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetTodayFocusSummaryIntent(),
            phrases: [
                "Get my focus summary in \(.applicationName)",
                "How focused was I today in \(.applicationName)"
            ],
            shortTitle: "Today's Focus",
            systemImageName: "chart.bar.xaxis"
        )
        AppShortcut(
            intent: StartFocusSessionIntent(),
            phrases: [
                "Start focus session in \(.applicationName)",
                "Start deep work in \(.applicationName)"
            ],
            shortTitle: "Start Focus",
            systemImageName: "bolt.fill"
        )
        AppShortcut(
            intent: StopFocusSessionIntent(),
            phrases: [
                "Stop focus session in \(.applicationName)"
            ],
            shortTitle: "Stop Focus",
            systemImageName: "stop.circle"
        )
    }
}
