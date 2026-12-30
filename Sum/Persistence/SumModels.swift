import Foundation
import SwiftData
import SumCore

@Model
public final class ActivitySessionModel {
    public var sessionID: String = UUID().uuidString
    public var deviceID: String = ""
    public var deviceName: String = ""
    public var deviceKindRaw: String = DeviceKind.mac.rawValue
    public var bundleID: String = ""
    public var appName: String = ""
    public var windowTitle: String?
    public var domain: String?
    public var categoryID: String = DefaultCatalog.uncategorizedID
    public var startDate: Date = Date()
    public var endDate: Date = Date()
    public var sourceRaw: String = SessionSource.macAutomatic.rawValue
    public var isFocusSession: Bool = false
    public var isSampleData: Bool = false
    public var pickups: Int = 0
    public var notifications: Int = 0
    public var notes: String?
    public var updatedAt: Date = Date()
    /// Focus entries only: the task typed for it and its project (`ProjectModel.projectID`).
    public var taskName: String?
    public var projectID: String?
    /// See `ActivityRecord`: a category picked by hand, and entertainment nobody watched.
    public var labelledByHand: Bool?
    public var notWatching: Bool?
    /// Focus entries only: the apps it uses for learning, one per line (`LearningApps.stored`).
    public var learningApps: String?
    /// Learning because its entry says so (see `ActivityRecord.learnedInEntry`).
    public var learnedInEntry: Bool?
    /// Focus entries only: whether screen-off gaps inside the entry were declared/confirmed as off-screen focus.
    public var offScreenConfirmed: Bool?

    public init(
        sessionID: String = UUID().uuidString,
        deviceID: String,
        deviceName: String,
        deviceKind: DeviceKind,
        bundleID: String,
        appName: String,
        windowTitle: String? = nil,
        domain: String? = nil,
        categoryID: String = DefaultCatalog.uncategorizedID,
        startDate: Date,
        endDate: Date,
        source: SessionSource,
        isFocusSession: Bool = false,
        isSampleData: Bool = false,
        pickups: Int = 0,
        notifications: Int = 0,
        notes: String? = nil,
        taskName: String? = nil,
        projectID: String? = nil
    ) {
        self.sessionID = sessionID
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.deviceKindRaw = deviceKind.rawValue
        self.bundleID = bundleID
        self.appName = appName
        self.windowTitle = windowTitle
        self.domain = domain
        self.categoryID = categoryID
        self.startDate = startDate.wholeSecond
        self.endDate = max(startDate, endDate).wholeSecond
        self.sourceRaw = source.rawValue
        self.isFocusSession = isFocusSession
        self.isSampleData = isSampleData
        self.pickups = pickups
        self.notifications = notifications
        self.notes = notes
        self.taskName = taskName
        self.projectID = projectID
        self.updatedAt = Date()
    }

    public convenience init(record: ActivityRecord) {
        self.init(
            sessionID: record.id,
            deviceID: record.deviceID,
            deviceName: record.deviceName,
            deviceKind: record.deviceKind,
            bundleID: record.bundleID,
            appName: record.appName,
            windowTitle: record.windowTitle,
            domain: record.domain,
            categoryID: record.categoryID,
            startDate: record.startDate,
            endDate: record.endDate,
            source: record.source,
            isFocusSession: record.isFocusSession,
            isSampleData: record.isSampleData,
            pickups: record.pickups,
            notifications: record.notifications,
            taskName: record.taskName,
            projectID: record.projectID
        )
        labelledByHand = record.labelledByHand
        notWatching = record.notWatching
        learningApps = LearningApps.stored(record.learning)
        learnedInEntry = record.learnedInEntry
        offScreenConfirmed = record.offScreenConfirmed
    }

    public var deviceKind: DeviceKind {
        DeviceKind(rawValue: deviceKindRaw) ?? .mac
    }

    public var source: SessionSource {
        SessionSource(rawValue: sourceRaw) ?? .manual
    }

    public var duration: TimeInterval {
        max(0, endDate.timeIntervalSince(startDate))
    }

    public func toRecord() -> ActivityRecord {
        ActivityRecord(
            id: sessionID,
            deviceID: deviceID,
            deviceName: deviceName,
            deviceKind: deviceKind,
            bundleID: bundleID,
            appName: appName,
            windowTitle: windowTitle,
            domain: domain,
            categoryID: categoryID,
            startDate: startDate,
            endDate: endDate,
            source: source,
            isFocusSession: isFocusSession,
            isSampleData: isSampleData,
            pickups: pickups,
            notifications: notifications,
            taskName: taskName,
            projectID: projectID,
            labelledByHand: labelledByHand,
            notWatching: notWatching,
            learning: LearningApps.names(stored: learningApps),
            learnedInEntry: learnedInEntry,
            offScreenConfirmed: offScreenConfirmed
        )
    }
}

@Model
public final class WorkCategoryModel {
    public var categoryID: String = UUID().uuidString
    public var name: String = ""
    public var symbol: String = "circle"
    public var colorHex: String = "#64748B"
    public var kindRaw: String = CategoryKind.neutral.rawValue
    public var sortOrder: Int = 0
    public var isSystem: Bool = false
    public var updatedAt: Date = Date()

    public init(descriptor: CategoryDescriptor) {
        self.categoryID = descriptor.id
        self.name = descriptor.name
        self.symbol = descriptor.symbol
        self.colorHex = descriptor.colorHex
        self.kindRaw = descriptor.kind.rawValue
        self.sortOrder = descriptor.sortOrder
        self.isSystem = descriptor.isSystem
        self.updatedAt = Date()
    }

    public var kind: CategoryKind {
        get { CategoryKind(storedValue: kindRaw) }
        set { kindRaw = newValue.rawValue }
    }

    public func toDescriptor() -> CategoryDescriptor {
        CategoryDescriptor(
            id: categoryID,
            name: name,
            symbol: symbol,
            colorHex: colorHex,
            kind: kind,
            sortOrder: sortOrder,
            isSystem: isSystem
        )
    }
}

@Model
public final class CategorizationRuleModel {
    public var ruleID: String = UUID().uuidString
    public var name: String = ""
    public var fieldRaw: String = RuleMatchField.appName.rawValue
    public var matchTypeRaw: String = RuleMatchType.contains.rawValue
    public var pattern: String = ""
    public var categoryID: String = DefaultCatalog.uncategorizedID
    public var priority: Int = 50
    public var isEnabled: Bool = true
    public var updatedAt: Date = Date()

    public init(descriptor: CategorizationRuleDescriptor) {
        self.ruleID = descriptor.id
        self.name = descriptor.name
        self.fieldRaw = descriptor.field.rawValue
        self.matchTypeRaw = descriptor.matchType.rawValue
        self.pattern = descriptor.pattern
        self.categoryID = descriptor.categoryID
        self.priority = descriptor.priority
        self.isEnabled = descriptor.isEnabled
        self.updatedAt = Date()
    }

    public var field: RuleMatchField {
        get { RuleMatchField(rawValue: fieldRaw) ?? .appName }
        set { fieldRaw = newValue.rawValue }
    }

    public var matchType: RuleMatchType {
        get { RuleMatchType(rawValue: matchTypeRaw) ?? .contains }
        set { matchTypeRaw = newValue.rawValue }
    }

    public func toDescriptor() -> CategorizationRuleDescriptor {
        CategorizationRuleDescriptor(
            id: ruleID,
            name: name,
            field: field,
            matchType: matchType,
            pattern: pattern,
            categoryID: categoryID,
            priority: priority,
            isEnabled: isEnabled
        )
    }
}

@Model
public final class DeviceProfileModel {
    public var deviceID: String = ""
    public var deviceName: String = ""
    public var deviceKindRaw: String = DeviceKind.mac.rawValue
    public var osVersion: String = ""
    public var lastSeenAt: Date = Date()
    public var isTrackingEnabled: Bool = true

    public init(
        deviceID: String,
        deviceName: String,
        deviceKind: DeviceKind,
        osVersion: String,
        lastSeenAt: Date = Date(),
        isTrackingEnabled: Bool = true
    ) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.deviceKindRaw = deviceKind.rawValue
        self.osVersion = osVersion
        self.lastSeenAt = lastSeenAt
        self.isTrackingEnabled = isTrackingEnabled
    }

    public var deviceKind: DeviceKind {
        DeviceKind(rawValue: deviceKindRaw) ?? .mac
    }
}

@Model
public final class FocusSessionStateModel {
    public var focusID: String = UUID().uuidString
    public var title: String = "Deep Work"
    public var categoryID: String = DefaultCatalog.engineeringID
    public var deviceID: String = ""
    public var deviceName: String = ""
    public var startDate: Date = Date()
    public var targetDuration: TimeInterval = 50 * 60
    public var isActive: Bool = true
    public var isBreak: Bool = false
    public var endedAt: Date?
    /// Open-ended sessions run until stopped; `targetDuration` means nothing for them.
    public var isOpenEnded: Bool = false
    /// Whether the session blocks apps and sites (on the Mac) and counts as a block for other devices.
    public var blocksApps: Bool = true
    /// The entry the session is on: it changes when the task is switched mid-session.
    public var entryID: String?
    public var entryStartDate: Date?
    public var taskName: String?
    public var projectID: String?
    /// The apps the entry uses for learning, and those the session's own blocking lets through.
    public var learningApps: String?
    public var allowedApps: String?
    /// Whether the running entry is declared off-screen work (reading, paper, whiteboard).
    public var offScreen: Bool = false

    public init(
        focusID: String = UUID().uuidString,
        title: String,
        categoryID: String,
        deviceID: String,
        deviceName: String,
        startDate: Date = Date(),
        targetDuration: TimeInterval,
        isActive: Bool = true,
        isBreak: Bool = false
    ) {
        self.focusID = focusID
        self.title = title
        self.categoryID = categoryID
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.startDate = startDate
        self.targetDuration = targetDuration
        self.isActive = isActive
        self.isBreak = isBreak
    }
}

/// A personal project for focus entries (see `ProjectDescriptor`). Synced through the hub; the newest edit wins.
@Model
public final class ProjectModel {
    public var projectID: String = UUID().uuidString
    public var name: String = ""
    public var colorHex: String = "#2E80E0"
    public var isArchived: Bool = false
    public var defaultsOffScreen: Bool = false
    public var updatedAt: Date = Date()

    public init(descriptor: ProjectDescriptor) {
        self.projectID = descriptor.id
        self.name = descriptor.name
        self.colorHex = descriptor.colorHex
        self.isArchived = descriptor.isArchived
        self.defaultsOffScreen = descriptor.defaultsOffScreen
        self.updatedAt = descriptor.updatedAt
    }

    public func apply(_ descriptor: ProjectDescriptor) {
        name = descriptor.name
        colorHex = descriptor.colorHex
        isArchived = descriptor.isArchived
        defaultsOffScreen = descriptor.defaultsOffScreen
        updatedAt = descriptor.updatedAt
    }

    public func toDescriptor() -> ProjectDescriptor {
        ProjectDescriptor(id: projectID, name: name, colorHex: colorHex, isArchived: isArchived, defaultsOffScreen: defaultsOffScreen, updatedAt: updatedAt)
    }
}
