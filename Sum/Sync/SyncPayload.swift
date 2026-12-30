import Foundation
import SumCore

public struct SyncedSessionDTO: Codable, Sendable, Hashable {
    public var sessionID: String
    public var deviceID: String
    public var deviceName: String
    public var deviceKind: DeviceKind
    public var bundleID: String
    public var appName: String
    public var windowTitle: String?
    public var domain: String?
    public var categoryID: String
    public var startDate: Date
    public var endDate: Date
    public var source: SessionSource
    public var isFocusSession: Bool
    public var pickups: Int
    public var notifications: Int
    public var notes: String?
    public var updatedAt: Date
    /// Focus entries' task and project. Missing in bundles from before tasks existed.
    public var taskName: String? = nil
    public var projectID: String? = nil
    /// Missing in bundles from before they existed, and while unset.
    public var labelledByHand: Bool? = nil
    public var notWatching: Bool? = nil
    public var learningApps: String? = nil
    public var learnedInEntry: Bool? = nil
    public var offScreenConfirmed: Bool? = nil

    /// Everything that counts in the numbers, to settle two copies edited in the same second.
    var orderKey: String {
        sessionOrderKey(deviceID, deviceName, deviceKind.rawValue, categoryID, startDate, endDate, isFocusSession, taskName, projectID, domain, pickups, notifications, labelledByHand, notWatching, learningApps, learnedInEntry, offScreenConfirmed)
    }
}

extension ActivitySessionModel {
    var orderKey: String {
        sessionOrderKey(deviceID, deviceName, deviceKindRaw, categoryID, startDate, endDate, isFocusSession, taskName, projectID, domain, pickups, notifications, labelledByHand, notWatching, learningApps, learnedInEntry, offScreenConfirmed)
    }
}

private func sessionOrderKey(
    _ deviceID: String, _ deviceName: String, _ kind: String, _ category: String, _ start: Date, _ end: Date, _ focus: Bool,
    _ task: String?, _ project: String?, _ domain: String?, _ pickups: Int, _ notifications: Int,
    _ byHand: Bool?, _ notWatching: Bool?, _ learning: String?, _ learned: Bool?, _ offScreen: Bool?
) -> String {
    // The trailing fields only when set, so older versions work out the same key for everything else.
    [deviceID, deviceName, kind, category, "\(Int(start.wholeSecond.timeIntervalSinceReferenceDate))", "\(Int(end.wholeSecond.timeIntervalSinceReferenceDate))",
     "\(focus)", task ?? "", project ?? "", domain ?? "", "\(pickups)", "\(notifications)"].joined(separator: "\u{1F}")
        + (byHand == true ? "\u{1F}hand" : "") + (notWatching == true ? "\u{1F}unwatched" : "")
        + (learning.map { "\u{1F}learning:\($0)" } ?? "") + (learned == true ? "\u{1F}learned" : "")
        + (offScreen.map { "\u{1F}off:\($0 ? 1 : 0)" } ?? "")
}

public struct SyncedCategoryDTO: Codable, Sendable, Hashable {
    public var descriptor: CategoryDescriptor
    public var updatedAt: Date
}

public struct SyncedRuleDTO: Codable, Sendable, Hashable {
    public var descriptor: CategorizationRuleDescriptor
    public var updatedAt: Date
}

public struct SyncedDeviceDTO: Codable, Sendable, Hashable {
    public var deviceID: String
    public var deviceName: String
    public var deviceKind: DeviceKind
    public var osVersion: String
    public var lastSeenAt: Date
}

/// A device's focus blocking, so the others know when a block is on (see `FocusSync`).
public struct SyncedFocusDTO: Codable, Sendable, Hashable {
    /// When this device's running block ends; nil when none runs. For an open-ended block, a lease: the upload
    /// time plus a few hours, renewed with every upload, so a device that went quiet stops counting.
    public var blockingUntil: Date?
    /// The focus schedules as this device last saw them, and when they last changed.
    public var schedules: [FocusSchedule]
    public var schedulesUpdatedAt: Date?
    /// After an Emergency Exit, scheduled blocks stay off until then.
    public var overrideUntil: Date?
    /// The running block has no end (a timer that runs until stopped). Missing in older bundles.
    public var blockingOpenEnded: Bool? = nil
}

public struct SyncBundle: Codable, Sendable {
    public var schemaVersion: Int
    public var senderDeviceID: String
    public var senderDeviceName: String
    public var senderDeviceKind: DeviceKind
    public var generatedAt: Date
    public var devices: [SyncedDeviceDTO]
    public var categories: [SyncedCategoryDTO]
    public var rules: [SyncedRuleDTO]
    public var sessions: [SyncedSessionDTO]
    /// Missing in bundles from before schedules synced.
    public var focus: SyncedFocusDTO?
    /// Every project this device knows, archived ones included. Missing in bundles from before projects existed.
    public var projects: [ProjectDescriptor]?
    /// What this Mac's Blocker stopped, per day. Missing in bundles from before it was counted, and from devices
    /// that never blocked anything.
    public var blocked: BlockedAttemptsLog?
    /// Planned sessions from the Calendar, tombstones included; every device sends all it knows. Missing in bundles
    /// from before the Calendar existed.
    public var planned: [PlannedSession]?
    /// The daily focus goal, for the same score everywhere. Missing until one is set, and in older bundles.
    public var goals: FocusGoals?

    public init(
        schemaVersion: Int = 1,
        senderDeviceID: String,
        senderDeviceName: String,
        senderDeviceKind: DeviceKind,
        generatedAt: Date = Date(),
        devices: [SyncedDeviceDTO],
        categories: [SyncedCategoryDTO],
        rules: [SyncedRuleDTO],
        sessions: [SyncedSessionDTO],
        focus: SyncedFocusDTO? = nil,
        projects: [ProjectDescriptor]? = nil,
        blocked: BlockedAttemptsLog? = nil,
        planned: [PlannedSession]? = nil,
        goals: FocusGoals? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.senderDeviceID = senderDeviceID
        self.senderDeviceName = senderDeviceName
        self.senderDeviceKind = senderDeviceKind
        self.generatedAt = generatedAt
        self.devices = devices
        self.categories = categories
        self.rules = rules
        self.sessions = sessions
        self.focus = focus
        self.projects = projects
        self.blocked = blocked
        self.planned = planned
        self.goals = goals
    }

    public func encodeJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    public static func decodeJSON(_ data: Data) throws -> SyncBundle {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(SyncBundle.self, from: data)
    }

    public func encodeCompressed() throws -> Data {
        let raw = try encodeJSON()
        return try (raw as NSData).compressed(using: .lzfse) as Data
    }

    public static func decodeCompressed(_ data: Data) throws -> SyncBundle {
        let decompressed = try (data as NSData).decompressed(using: .lzfse) as Data
        return try decodeJSON(decompressed)
    }
}

public struct SyncMergeReport: Sendable, Equatable {
    public var sessionsAdded: Int
    public var sessionsUpdated: Int
    public var devicesMerged: Int

    public var totalSessionChanges: Int { sessionsAdded + sessionsUpdated }
}
