import Foundation
import SumCore

/// What the Blocker stopped during blocks (see `BlockedAttemptsLog`): this Mac's own, kept in UserDefaults and sent
/// with its sync bundle, and other Macs' as of the last sync. Read on first use, never before; a count is written
/// a few seconds after the last one, so a burst of them is one write.
@MainActor
final class BlockedAttemptsStore {
    static let shared = BlockedAttemptsStore()

    private static let localKey = "io.sum.blockedAttempts"
    private static let remoteKey = "io.sum.blockedAttemptsRemote"
    /// The same app or site again within this long is the same attempt: a launch seen as launch and activation,
    /// a page the extension catches twice, a tab the tracker reads again before it is redirected.
    static let sameAttemptWindow: TimeInterval = 5

    private lazy var local: BlockedAttemptsLog = Self.read(Self.localKey) ?? BlockedAttemptsLog()
    private lazy var remote: [String: BlockedAttemptsLog] = Self.read(Self.remoteKey) ?? [:]
    private var lastSeen: [BlockedTarget: Date] = [:]
    private var saveTask: Task<Void, Never>?

    private init() {}

    /// A block began: from today on, a day without attempts has none, rather than none counted.
    func blockStarted(at date: Date = .now) {
        if local.begin(on: date) { scheduleSave() }
    }

    /// Something was blocked at `date`: counted unless it is the same attempt as one just counted.
    func record(_ target: BlockedTarget, at date: Date = .now) {
        lastSeen = lastSeen.filter { abs(date.timeIntervalSince($0.value)) < Self.sameAttemptWindow }
        let repeated = lastSeen[target] != nil
        lastSeen[target] = max(lastSeen[target] ?? date, date)
        guard !repeated else { return }
        local.record(target, at: date)
        scheduleSave()
    }

    /// Every Mac's attempts together, for the metrics.
    var combined: BlockedAttemptsLog? {
        if DemoMode.shared.isActive {
            return DemoData.blockedAttempts(referenceDate: .now)
        }
        let log = BlockedAttemptsLog.combined([local] + remote.values)
        return log.isEmpty ? nil : log
    }

    // MARK: - Sync

    /// This device's part of its upload; nil on a device that has never blocked anything.
    var payload: BlockedAttemptsLog? { local.isEmpty ? nil : local }

    /// Takes in other devices' logs after a download; bundles without one (other devices, older versions) drop theirs.
    func merge(_ bundles: [SyncBundle]) {
        var logs: [String: BlockedAttemptsLog] = [:]
        for bundle in bundles {
            if let log = bundle.blocked, !log.isEmpty { logs[bundle.senderDeviceID] = log }
        }
        guard logs != remote else { return }
        remote = logs
        Self.write(logs, Self.remoteKey)
    }

    // MARK: - Saving

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Writes a pending count now (on quit).
    func flush() {
        guard saveTask != nil else { return }
        saveTask?.cancel()
        saveTask = nil
        Self.write(local, Self.localKey)
    }

    private static func read<Value: Decodable>(_ key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private static func write(_ value: some Encodable, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
