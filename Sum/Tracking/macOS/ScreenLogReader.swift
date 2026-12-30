#if os(macOS)
import AppKit
import OSLog
import SQLite3
import SumCore
import SwiftData

/// Brings in exact iPhone and iPad times from the log Apple keeps on this Mac of every device's apps on screen. Both
/// Macs read it, whole, every few minutes; `ScreenLogUpdate` says what may change. Without access to it, or if Apple
/// changes it, the live estimates from Shortcuts simply stay.
@MainActor
@Observable
final class ScreenLogReader {
    static let shared = ScreenLogReader()

    enum Status: Equatable {
        case starting
        /// Full Disk Access is off for sum.
        case needsAccess
        /// Apple changed the log, or it's damaged.
        case unreadable
        /// Nothing from an iPhone or iPad in it.
        case empty
        case reading
    }

    struct Device: Identifiable, Equatable {
        var id: String
        var name: String
        var kind: DeviceKind
        /// Everything before this is exact.
        var until: Date
    }

    private(set) var status: Status = .starting
    private(set) var devices: [Device] = []

    private static let logger = Logger(subsystem: "com.polcabezas.sum", category: "ScreenLog")
    /// Which device each log belongs to, by the log's own ID, and the App Store's titles for bundle IDs.
    private static let devicesKey = "io.sum.screenLog.devices"
    private static let titlesKey = "io.sum.screenLog.titles"
    private static let historyKey = "io.sum.screenLog.macHistoryImported"
    private var loop: Task<Void, Never>?

    private init() {}

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            // Let the app open and the first sync arrive.
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                await self?.read()
                let waiting = self?.status == .needsAccess
                try? await Task.sleep(for: .seconds(waiting ? 30 : 300))
            }
        }
    }

    func openAccessSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }

    private var isReading = false

    func read() async {
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }
        let logs: [String: ScreenLog]
        do {
            logs = try await Task.detached(priority: .utility) { try ScreenLogFiles.logs() }.value
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            status = .needsAccess
            return
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            status = .empty
            return
        } catch {
            Self.logger.error("The screen log can't be read: \(String(describing: error), privacy: .public)")
            status = .unreadable
            return
        }

        do {
            var found: [Device] = []
            for (peer, log) in logs.sorted(by: { $0.key < $1.key }) {
                if let device = try await bring(in: log, peer: peer) { found.append(device) }
            }
            devices = found.sorted { ($0.kind.sortOrder, $0.name) < ($1.kind.sortOrder, $1.name) }
            status = found.isEmpty ? .empty : .reading
            try await importMacHistoryIfNeeded()
            try SumStore.shared.emptyEstimatesOfCountedDays()
        } catch {
            Self.logger.error("Bringing in the screen log failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - iPhone and iPad

    private struct Stored: Sendable {
        var sessions: [ActivityRecord]
        var estimates: [ActivityRecord]
        var older: Bool
        var blocks: WorkBlocks
        var deviceName: String
        var deviceKind: DeviceKind
    }

    private func bring(in log: ScreenLog, peer: String) async throws -> Device? {
        guard let start = log.start?.wholeSecond, let until = log.settledUntil else { return nil }
        var known = UserDefaults.standard.dictionary(forKey: Self.devicesKey) as? [String: String] ?? [:]
        let remembered = known[peer]
        let shortcut = SessionSource.iosShortcut.rawValue, fromLog = SessionSource.iosScreenTime.rawValue
        let mac = DeviceKind.mac.rawValue

        let match = try await SumStore.shared.inBackground { container -> (String, Stored)? in
            let context = ModelContext(container)
            let estimates = try context.fetch(FetchDescriptor<ActivitySessionModel>(
                predicate: #Predicate { $0.sourceRaw == shortcut && $0.deviceKindRaw != mac && $0.isSampleData == false }
            )).map { $0.toRecord() }.filter(ScreenLogUpdate.isEstimate)
            let byDevice = Dictionary(grouping: estimates, by: \.deviceID)
            guard let deviceID = remembered ?? ScreenLogUpdate.device(of: log, among: byDevice.mapValues { $0.map(\.startDate) }) else { return nil }
            let sessions = try context.fetch(FetchDescriptor<ActivitySessionModel>(
                predicate: #Predicate { $0.deviceID == deviceID && $0.endDate >= start && $0.isSampleData == false }
            )).map { $0.toRecord() }
            let older = try context.fetchCount(FetchDescriptor<ActivitySessionModel>(
                predicate: #Predicate { $0.deviceID == deviceID && $0.sourceRaw == fromLog && $0.startDate < start }
            )) > 0
            let profile = try context.fetch(FetchDescriptor<DeviceProfileModel>(predicate: #Predicate { $0.deviceID == deviceID })).first
            guard let name = profile?.deviceName ?? sessions.last?.deviceName, let kind = profile?.deviceKind ?? sessions.last?.deviceKind, kind != .mac else { return nil }
            return (deviceID, Stored(sessions: sessions, estimates: byDevice[deviceID] ?? [], older: older,
                                     blocks: try SumStore.workBlocks(in: context), deviceName: name, deviceKind: kind))
        }
        guard let (deviceID, stored) = match else { return nil }
        if remembered == nil {
            known[peer] = deviceID
            UserDefaults.standard.set(known, forKey: Self.devicesKey)
        }

        // Names for apps not met before. Offline, they wait for the next read.
        let learned = ScreenAppNames(log: log, estimates: stored.estimates, stored: stored.sessions)
        guard let titles = await titles(for: Set(log.spans.map(\.bundleID)).filter { learned.known($0) == nil }) else { return nil }
        let engine = SumStore.shared.currentRuleEngine()
        let update = await Task.detached(priority: .utility) {
            ScreenLogUpdate(
                log: log, deviceID: deviceID, deviceName: stored.deviceName, deviceKind: stored.deviceKind,
                stored: stored.sessions, older: stored.older,
                name: { learned.name($0, title: titles[$0]) },
                category: { engine.categorize($0, in: stored.blocks) }
            )
        }.value
        if !update.isEmpty {
            try SumStore.shared.apply(added: update.added, estimates: update.estimates, labels: update.labels)
            Self.logger.info("\(stored.deviceName, privacy: .public): \(update.added.count) sessions in, \(update.estimates.count) estimates replaced")
        }
        return Device(id: deviceID, name: stored.deviceName, kind: stored.deviceKind, until: until)
    }

    /// App Store titles for bundle IDs, kept once looked up. nil when the App Store can't be reached.
    private func titles(for bundleIDs: Set<String>) async -> [String: String]? {
        // Empty for apps it doesn't have, so they aren't asked for again.
        var titles = UserDefaults.standard.dictionary(forKey: Self.titlesKey) as? [String: String] ?? [:]
        let missing = bundleIDs.filter { titles[$0] == nil }
        if !missing.isEmpty {
            guard let found = await OnlineIcons.storeNames(for: missing.sorted()) else { return nil }
            for id in missing { titles[id] = found[id] ?? "" }
            UserDefaults.standard.set(titles, forKey: Self.titlesKey)
        }
        return titles.filter { !$0.value.isEmpty }
    }

    // MARK: - This Mac before sum.

    /// Once: the days before sum. tracked this Mac, from what macOS remembers of its apps and sites. Estimates (its
    /// clock runs on while nobody's there), marked so, and without a score (`FocusGoals.scoresFrom`).
    private func importMacHistoryIfNeeded() async throws {
        guard !UserDefaults.standard.bool(forKey: Self.historyKey) else { return }
        let deviceID = DeviceIdentity.currentID
        let source = SessionSource.macAutomatic.rawValue
        let stored = try await SumStore.shared.inBackground { container -> (first: Date, names: [String: String], blocks: WorkBlocks)? in
            let context = ModelContext(container)
            let sessions = try context.fetch(FetchDescriptor<ActivitySessionModel>(
                predicate: #Predicate { $0.sourceRaw == source && $0.isSampleData == false }, sortBy: [SortDescriptor(\.startDate)]
            ))
            // Never a day with a score: those hold only what was tracked live, even on a Mac that began later.
            guard let own = sessions.first(where: { $0.deviceID == deviceID })?.startDate, let any = sessions.first?.startDate else { return nil }
            let first = min(own, Calendar.current.startOfDay(for: any))
            return (first, Dictionary(sessions.map { ($0.bundleID, $0.appName) }, uniquingKeysWith: { _, last in last }), try SumStore.workBlocks(in: context))
        }
        guard let stored else { return }
        let spans = try await Task.detached(priority: .utility) { try MacHistory.spans(before: stored.first) }.value

        var names = stored.names
        var unknown: Set<String> = []
        for id in Set(spans.map(\.bundleID)) where names[id] == nil {
            names[id] = Self.installedName(id)
            if names[id] == nil { unknown.insert(id) }
        }
        guard let titles = await titles(for: unknown) else { return }
        let engine = SumStore.shared.currentRuleEngine()
        let records = spans.map { span -> ActivityRecord in
            var record = ActivityRecord(
                id: "mac-" + ScreenLogUpdate.id(deviceID: deviceID, span: span),
                deviceID: deviceID, deviceName: DeviceIdentity.currentName, deviceKind: .mac,
                bundleID: span.bundleID, appName: names[span.bundleID] ?? titles[span.bundleID].map(ScreenAppNames.short) ?? ScreenAppNames.guess(span.bundleID),
                domain: span.domain, startDate: span.start.wholeSecond, endDate: span.end.wholeSecond, source: .imported
            )
            record.categoryID = engine.categorize(record, in: stored.blocks)
            return record
        }
        try SumStore.shared.apply(added: records)
        UserDefaults.standard.set(true, forKey: Self.historyKey)
        Self.logger.info("This Mac before sum.: \(records.count) sessions in")
    }

    private static func installedName(_ bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

// MARK: - Files

private enum ScreenLogFiles {
    /// Every other device's log, by the ID Apple gives it here.
    static func logs() throws -> [String: ScreenLog] {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Biome/streams/restricted/App.InFocus/remote")
        let files = FileManager.default
        var logs: [String: ScreenLog] = [:]
        for peer in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) where peer.hasDirectoryPath {
            var events: [ScreenEvent] = []
            // Its files have numbers for names; what's in folders was deleted.
            for file in try files.contentsOfDirectory(at: peer, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) where !file.hasDirectoryPath {
                events += try ScreenLogFile.events(in: Data(contentsOf: file))
            }
            if !events.isEmpty { logs[peer.lastPathComponent] = ScreenLog(events: events) }
        }
        return logs
    }
}

private enum MacHistory {
    struct DatabaseError: Error {}

    /// This Mac's apps and the sites in its browsers before `date`, from macOS's usage database. Read from a copy,
    /// deleted right after, so the system's own is never touched.
    static func spans(before date: Date) throws -> [ScreenSpan] {
        let files = FileManager.default
        let folder = files.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Knowledge")
        let copy = files.temporaryDirectory.appending(path: "sum-usage-\(UUID().uuidString)")
        try files.createDirectory(at: copy, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: copy) }
        for name in ["knowledgeC.db", "knowledgeC.db-wal"] {
            let file = folder.appending(path: name)
            // A Mac without the database has no such days to bring in.
            guard files.fileExists(atPath: file.path) else { if name.hasSuffix(".db") { return [] } else { continue } }
            try files.copyItem(at: file, to: copy.appending(path: name))
        }
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open(copy.appending(path: "knowledgeC.db").path, &database) == SQLITE_OK else { throw DatabaseError() }

        func rows(_ stream: String, site: String, join: String) throws -> [ScreenSpan] {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let query = """
            SELECT o.ZVALUESTRING, o.ZSTARTDATE, o.ZENDDATE, \(site) FROM ZOBJECT o LEFT JOIN ZSOURCE s ON o.ZSOURCE = s.Z_PK \(join)
            WHERE o.ZSTREAMNAME = '\(stream)' AND s.ZDEVICEID IS NULL AND o.ZSTARTDATE < ? AND o.ZVALUESTRING IS NOT NULL ORDER BY o.ZSTARTDATE
            """
            guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { throw DatabaseError() }
            sqlite3_bind_double(statement, 1, date.timeIntervalSinceReferenceDate)
            var spans: [ScreenSpan] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let bundle = sqlite3_column_text(statement, 0) else { continue }
                let end = min(date.timeIntervalSinceReferenceDate, sqlite3_column_double(statement, 2))
                spans.append(ScreenSpan(
                    bundleID: String(cString: bundle), domain: DomainExtractor.normalizeDomain(sqlite3_column_text(statement, 3).map { String(cString: $0) }),
                    start: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, 1)), end: Date(timeIntervalSinceReferenceDate: end)
                ))
            }
            return spans
        }
        let apps = try rows("/app/usage", site: "NULL", join: "")
        let sites = try rows("/app/webUsage", site: "m.Z_DKDIGITALHEALTHMETADATAKEY__WEBDOMAIN", join: "LEFT JOIN ZSTRUCTUREDMETADATA m ON o.ZSTRUCTUREDMETADATA = m.Z_PK")
        let byBrowser = Dictionary(grouping: sites, by: \.bundleID)
        return ScreenLog.joined(apps.filter { !ScreenLog.isSystem($0.bundleID) }.flatMap { ScreenLog.split($0, by: byBrowser[$0.bundleID] ?? []) })
    }
}
#endif
