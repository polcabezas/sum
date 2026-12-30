#if os(macOS)
import AppKit
#endif
import Foundation
import OSLog
import SumCore

/// Syncs every device through a self-hosted hub (see Server/sum_hub.py), reached over a private network such as Tailscale.
/// Each device uploads only its own sessions and downloads everyone else's, so no device depends on another.
@MainActor
@Observable
public final class HubSyncEngine {
    public static let shared = HubSyncEngine()

    public static let defaultHubURL = ""
    private static let hubURLKey = "io.sum.sync.hubURL"
    private static let logger = Logger(subsystem: "com.polcabezas.sum", category: "HubSync")

    public var hubURL: String {
        didSet { UserDefaults.standard.set(hubURL, forKey: Self.hubURLKey) }
    }
    public private(set) var isSyncing = false
    public private(set) var lastSyncedAt: Date?
    public private(set) var lastStatusMessage = "Not synced yet"
    /// Why the last sync failed; nil once the hub answers again.
    public private(set) var lastError: String?
    public private(set) var remoteDeviceCount = 0

    private var debounceTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?

    private init() {
        hubURL = UserDefaults.standard.string(forKey: Self.hubURLKey) ?? Self.defaultHubURL
    }

    /// Syncs now, then every minute while sum. is in front, so what you look at is current, and every 5 minutes
    /// otherwise (the Mac menu bar app runs all day).
    public func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.syncNow()
                for minute in 1...5 {
                    try? await Task.sleep(for: .seconds(60), tolerance: .seconds(10))
                    #if os(macOS)
                    if NSApplication.shared.isActive || minute == 5 || Task.isCancelled { break }
                    #else
                    if minute >= 1 { break }
                    #endif
                }
            }
        }
    }

    public func scheduleDebouncedSync() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await self?.pushOwnSessions()
        }
    }

    /// Upload only, for short-lived App Intents on iOS.
    public func flushOutboundSnapshotNow() async {
        await pushOwnSessions()
    }

    /// A sync asked for by pulling a page down: joins one already running, and lasts long enough to be seen.
    /// In its own task, so the page redrawing under the gesture doesn't cancel it.
    public func refresh() async {
        await Task {
            async let shown: Void? = try? await Task.sleep(for: .milliseconds(600))
            if isSyncing {
                while isSyncing { try? await Task.sleep(for: .milliseconds(100)) }
            } else {
                await syncNow()
            }
            _ = await shown
        }.value
    }

    public func syncNow() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        guard await pushOwnSessions() else { return }
        do {
            let bundles = try await fetchOtherDevices()
            var changes = 0
            for bundle in bundles {
                changes += SumStore.shared.mergeSyncBundle(bundle).totalSessionChanges
            }
            SumStore.shared.checkEntryLabels()
            FocusTimerController.shared.checkStaleTimer()
            NotificationManager.shared.rescheduleTimerNotifications()
            NotificationManager.shared.refreshDailyAndGoalNotifications()
            #if os(iOS)
            LiveActivityManager.shared.sync()
            #endif
            // Edits made here to other devices' sessions, and sessions only this device has, go up at once.
            if SumStore.shared.noteUnshared(against: bundles) { await pushOwnSessions() }
            BlockedAttemptsStore.shared.merge(bundles)
            PlannedSessionStore.shared.merge(bundles)
            FocusGoalStore.shared.merge(bundles)
            if FocusSync.merge(bundles) {
                #if os(macOS)
                FocusScheduler.shared.followSync()
                #endif
            }
            remoteDeviceCount = bundles.count
            lastSyncedAt = Date()
            lastStatusMessage = "Synced with \(bundles.count) other device\(bundles.count == 1 ? "" : "s")" + (changes > 0 ? ", \(changes) changes" : "")
            #if os(macOS)
            await uploadBrief(await Self.currentBrief())
            #endif
            // On its own, so a first sync's many icons don't hold up the next one.
            Task { await ActivityIconStore.shared.refresh() }
        } catch {
            fail(error)
        }
    }

    /// Uploads the one-page brief to the hub for local scripts or AI assistants.
    public func uploadBrief(_ markdown: String) async {
        guard let url = endpoint("/v1/brief") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("text/markdown; charset=utf-8", forHTTPHeaderField: "Content-Type")
        _ = try? await URLSession.shared.upload(for: request, from: Data(markdown.utf8))
    }

    /// Today's and this week's brief, from every device's data merged on this Mac.
    /// Built in the background from only the sessions those periods touch; sample data is left out.
    private static func currentBrief() async -> String {
        let categories = SumStore.shared.allCategoryDescriptors()
        let loader = await BriefLoader.make()
        var briefs: [String] = []
        for period in [BriefPeriod.today, .thisWeek] {
            if let report = try? await loader.report(for: period, categories: categories, includeSampleData: false) {
                briefs.append(report.markdown)
            }
        }
        return briefs.joined(separator: "\n\n---\n\n")
    }

    // MARK: - Transport

    @discardableResult
    private func pushOwnSessions() async -> Bool {
        let trimmed = hubURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !trimmed.isEmpty else {
            lastStatusMessage = "Set your sync hub URL in Settings"
            lastError = nil
            return false
        }
        guard let url = endpoint("/v1/devices/\(DeviceIdentity.currentID)") else {
            lastStatusMessage = "Invalid hub address"
            lastError = lastStatusMessage
            return false
        }
        do {
            var bundle = SumStore.shared.buildSyncBundle(onlyCurrentDeviceSessions: true)
            bundle.focus = FocusSync.payload()
            bundle.blocked = BlockedAttemptsStore.shared.payload
            bundle.planned = PlannedSessionStore.shared.syncPayload()
            bundle.goals = FocusGoalStore.shared.payload
            let body = try bundle.encodeJSON()
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let (_, response) = try await URLSession.shared.upload(for: request, from: body)
            try Self.check(response)
            lastSyncedAt = Date()
            lastError = nil
            return true
        } catch {
            fail(error)
            return false
        }
    }

    private func fetchOtherDevices() async throws -> [SyncBundle] {
        guard let url = endpoint("/v1/devices?exclude=\(DeviceIdentity.currentID)") else { return [] }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 60))
        try Self.check(response)
        return try await Task.detached(priority: .utility) {
            // Decode each device on its own so one bad file can't block the others.
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let devices = object?["devices"] as? [Any] ?? []
            return devices.compactMap { item in
                (try? JSONSerialization.data(withJSONObject: item)).flatMap { try? SyncBundle.decodeJSON($0) }
            }
        }.value
    }

    func endpoint(_ path: String) -> URL? {
        let base = hubURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !base.isEmpty else { return nil }
        return URL(string: base + path)
    }

    private static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }

    private func fail(_ error: Error) {
        lastStatusMessage = "Hub unreachable. Is Tailscale on? (\(error.localizedDescription))"
        lastError = lastStatusMessage
        Self.logger.error("Hub sync failed: \(error.localizedDescription, privacy: .public)")
    }
}
