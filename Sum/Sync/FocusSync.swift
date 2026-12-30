import Foundation
import SumCore

/// Focus blocking shared through the hub, so every device knows when a block is on: the schedules (edited on a
/// Mac, followed by every Mac), each device's running block, and the last Emergency Exit. The iPhone and iPad
/// can't block apps themselves (that needs a paid developer account): their "Is sum. Focus On" Shortcuts action
/// reads this to send you back to the Home Screen. Only sessions that block count: a timer with blocking off
/// tracks time and nothing else. Kept in UserDefaults; nothing runs on its own.
@MainActor
enum FocusSync {
    private static let schedulesKey = "io.sum.focusSchedules"
    private static let schedulesDateKey = "io.sum.focusSchedulesUpdatedAt"
    private static let overrideKey = "io.sum.focusScheduleOverride"
    private static let remoteKey = "io.sum.focusRemoteBlocks"
    private static let remoteOpenKey = "io.sum.focusRemoteOpenBlocks"
    private static var defaults: UserDefaults { .standard }

    /// How long another device's block with no end counts after its last upload. A device with a running timer
    /// uploads every few minutes, so this only lapses for one that went quiet.
    static let openEndedLease: TimeInterval = 12 * 3600

    /// A block that is on: until a time, or with no end (a timer that runs until stopped).
    enum Block: Equatable {
        case until(Date)
        case openEnded
    }

    static var schedules: [FocusSchedule] {
        defaults.data(forKey: schedulesKey).flatMap { try? JSONDecoder().decode([FocusSchedule].self, from: $0) } ?? []
    }

    private static var schedulesUpdatedAt: Date? {
        defaults.object(forKey: schedulesDateKey) as? Date
    }

    /// Saves schedules edited here and sends them to the other devices.
    static func setSchedules(_ schedules: [FocusSchedule]) {
        store(schedules, at: Date())
        NotificationManager.shared.reschedulePlannedAndScheduleNotifications()
        HubSyncEngine.shared.scheduleDebouncedSync()
    }

    /// After an Emergency Exit, scheduled blocks stay off until then, on every device.
    static var overrideUntil: Date? {
        get { defaults.object(forKey: overrideKey) as? Date }
        set {
            defaults.set(newValue, forKey: overrideKey)
            HubSyncEngine.shared.scheduleDebouncedSync()
        }
    }

    /// When other devices' running blocks end, by device ID, as of the last sync.
    private static var remoteBlocks: [String: Date] {
        get { (defaults.dictionary(forKey: remoteKey) as? [String: Date]) ?? [:] }
        set { defaults.set(newValue, forKey: remoteKey) }
    }

    /// Other devices' blocks with no end, by device ID: until when they still count (see `openEndedLease`).
    private static var remoteOpenBlocks: [String: Date] {
        get { (defaults.dictionary(forKey: remoteOpenKey) as? [String: Date]) ?? [:] }
        set { defaults.set(newValue, forKey: remoteOpenKey) }
    }

    /// This device's part of its upload. A block with no end goes out as one that lasts `openEndedLease` from
    /// now, which devices on older versions read as an ordinary block, and newer ones as a lease.
    static func payload(now: Date = .now) -> SyncedFocusDTO {
        let local = localBlock
        let until: Date? = switch local {
        case .until(let end)?: end
        case .openEnded?: now.addingTimeInterval(openEndedLease)
        case nil: nil
        }
        return SyncedFocusDTO(
            blockingUntil: until,
            schedules: schedules,
            schedulesUpdatedAt: schedulesUpdatedAt,
            overrideUntil: overrideUntil,
            blockingOpenEnded: local == .openEnded ? true : nil
        )
    }

    /// Takes in other devices' parts after a download. The newest schedules win, except while this device is
    /// blocking: a running block can't be talked out of from another device. Returns whether the schedules
    /// or the Emergency Exit override changed.
    @discardableResult
    static func merge(_ bundles: [SyncBundle], now: Date = .now) -> Bool {
        var changed = false
        var remote: [String: Date] = [:]
        var remoteOpen: [String: Date] = [:]
        for bundle in bundles {
            guard let focus = bundle.focus else { continue }
            if focus.blockingOpenEnded == true {
                let lease = min(focus.blockingUntil ?? .distantFuture, bundle.generatedAt.addingTimeInterval(openEndedLease))
                if lease > now { remoteOpen[bundle.senderDeviceID] = lease }
            } else if let until = focus.blockingUntil, until > now {
                remote[bundle.senderDeviceID] = until
            }
            if let theirs = focus.overrideUntil, theirs > now, theirs > (overrideUntil ?? .distantPast) {
                defaults.set(theirs, forKey: overrideKey)
                changed = true
            }
            if let date = focus.schedulesUpdatedAt, date > (schedulesUpdatedAt ?? .distantPast), localBlock == nil {
                store(focus.schedules, at: date)
                changed = true
            }
        }
        remoteBlocks = remote
        remoteOpenBlocks = remoteOpen
        if changed { NotificationManager.shared.reschedulePlannedAndScheduleNotifications() }
        return changed
    }

    /// The block that is on now: this device's, another device's (as of the last sync), or a scheduled one.
    /// One with no end anywhere wins; otherwise the latest end. nil when none is on.
    static func activeBlock(now: Date = .now) -> Block? {
        let local = localBlock
        if local == .openEnded || remoteOpenBlocks.values.contains(where: { $0 > now }) { return .openEnded }
        var ends = remoteBlocks.values.filter { $0 > now }
        if case .until(let end)? = local, end > now { ends.append(end) }
        if (overrideUntil ?? .distantPast) <= now, let block = FocusScheduling.activeBlock(schedules, at: now) {
            ends.append(block.end)
        }
        // A planned session with Block on blocks wherever you are, as a scheduled block does.
        if let end = PlannedScheduling.blockingEnd(PlannedSessionStore.shared.sessions, at: now) { ends.append(end) }
        return ends.max().map { .until($0) }
    }

    /// True while any block is on, for "Is sum. Focus On".
    static func isBlockOn(now: Date = .now) -> Bool {
        activeBlock(now: now) != nil
    }

    /// This device's block, if its running session blocks.
    private static var localBlock: Block? {
        let focus = FocusTimerController.shared
        guard focus.isBlocking else { return nil }
        return focus.blockingUntil.map { .until($0) } ?? .openEnded
    }

    private static func store(_ schedules: [FocusSchedule], at date: Date) {
        defaults.set(try? JSONEncoder().encode(schedules), forKey: schedulesKey)
        defaults.set(date, forKey: schedulesDateKey)
    }
}
