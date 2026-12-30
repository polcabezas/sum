import CryptoKit
import Foundation
import SumCore
import SwiftUI

#if os(macOS)
import AppKit
public typealias SumPlatformImage = NSImage
#else
import UIKit
public typealias SumPlatformImage = UIImage
#endif

/// App and website icons, the same picture on every device.
///
/// The hub keeps one icon per app or site (`IconIdentity`), and every device shows that one. Whichever device needs an
/// icon the hub lacks finds it and shares it: a Mac from the app itself, otherwise from the App Store or the site. A
/// Mac's own icon replaces one found online (`IconSource`). Away from the hub, a device shows what it has or finds,
/// and takes up the hub's as soon as it syncs.
///
/// The main thread only ever reads the memory cache: files, app bundles, the network and drawing run in the background.
@MainActor
@Observable
public final class ActivityIconStore {
    public static let shared = ActivityIconStore()

    /// Goes up when the hub's icons replaced some shown here, so views load them again.
    public private(set) var revision = 0

    /// Every icon is 192 px square (about 150 KB), so this holds at most about 18 MB.
    @ObservationIgnored private let memoryCache = NSCache<NSString, SumPlatformImage>()
    @ObservationIgnored private var inFlightTasks: [String: Task<SumPlatformImage?, Never>] = [:]
    /// Lookups that found nothing, so rows don't refetch them; retried after a while.
    @ObservationIgnored private var misses: [String: Date] = [:]
    @ObservationIgnored private var memoryPressure: DispatchSourceMemoryPressure?
    @ObservationIgnored private let library = IconLibrary()
    @ObservationIgnored private var isRefreshing = false
    #if os(macOS)
    /// Apps already looked for on this Mac since launch, and how far the history was read for them.
    @ObservationIgnored private var lookedFor: Set<String> = []
    @ObservationIgnored private var readUpTo = Date.distantPast
    #endif

    private init() {
        memoryCache.countLimit = 200
        memoryCache.totalCostLimit = 18 * 1024 * 1024

        // Drop every icon when the system is short of memory; they come back from disk on demand.
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.memoryCache.removeAllObjects()
                self?.misses.removeAll()
            }
        }
        source.resume()
        memoryPressure = source
    }

    /// Memory cache only: cheap enough to call while building a view.
    public func cachedImage(appName: String, bundleID: String, domain: String?, isWebsite: Bool) -> SumPlatformImage? {
        IconIdentity(appName: appName, bundleID: bundleID, domain: domain, isWebsite: isWebsite)
            .flatMap { memoryCache.object(forKey: $0.key as NSString) }
    }

    /// True when there is no icon to find, or a recent lookup found none, so the view can show its fallback straight away.
    public func isKnownMiss(appName: String, bundleID: String, domain: String?, isWebsite: Bool) -> Bool {
        guard let identity = IconIdentity(appName: appName, bundleID: bundleID, domain: domain, isWebsite: isWebsite) else { return true }
        return isMiss(identity.key)
    }

    private func isMiss(_ key: String) -> Bool {
        misses[key].map { Date().timeIntervalSince($0) < 600 } ?? false
    }

    public func loadImage(appName: String, bundleID: String, domain: String?, isWebsite: Bool) async -> SumPlatformImage? {
        guard let identity = IconIdentity(appName: appName, bundleID: bundleID, domain: domain, isWebsite: isWebsite) else { return nil }
        let key = identity.key
        if let image = memoryCache.object(forKey: key as NSString) { return image }
        if isMiss(key) { return nil }
        if let task = inFlightTasks[key] { return await task.value }

        let library = library
        let hub = HubSyncEngine.shared.endpoint("/v1/icons")
        let task = Task.detached(priority: .utility) { () -> SumPlatformImage? in
            await library.icon(for: identity, bundleID: bundleID, hub: hub).flatMap(Self.decode)
        }
        inFlightTasks[key] = task
        let image = await task.value
        inFlightTasks[key] = nil
        if let image {
            remember(image, key)
        } else {
            if misses.count > 500 { misses.removeAll() }
            misses[key] = Date()
        }
        return image
    }

    private func remember(_ image: SumPlatformImage, _ key: String) {
        memoryCache.setObject(image, forKey: key as NSString, cost: IconDrawing.pixels * IconDrawing.pixels * 4)
    }

    /// After each sync: takes up the hub's icons where they differ from the ones here, shares the ones it lacks, and
    /// on a Mac shares the icons of the apps it has, whichever device logged them.
    func refresh() async {
        guard !isRefreshing, let hub = HubSyncEngine.shared.endpoint("/v1/icons") else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        guard var changed = await library.reconcile(hub: hub) else { return }
        #if os(macOS)
        changed.formUnion(await shareInstalledApps(hub: hub))
        #endif
        misses = misses.filter { !changed.contains($0.key) }
        guard !changed.isEmpty else { return }
        for key in changed { memoryCache.removeObject(forKey: key as NSString) }
        revision += 1
    }

    #if os(macOS)
    private func shareInstalledApps(hub: URL) async -> Set<String> {
        let since = readUpTo
        let now = Date()
        let logged = try? await SumStore.shared.inBackground { container -> [IconIdentity: String] in
            var apps: [IconIdentity: String] = [:]
            try SumStore.forEachSession(in: container, matching: #Predicate { $0.updatedAt >= since && $0.isSampleData == false }) {
                guard let identity = IconIdentity(appName: $0.appName, bundleID: $0.bundleID, domain: nil, isWebsite: false) else { return }
                // A Mac's bundle ID finds the app wherever it is; an iPhone's says nothing here.
                if apps[identity] == nil || $0.sourceRaw == SessionSource.macAutomatic.rawValue { apps[identity] = $0.bundleID }
            }
            return apps
        }
        guard let logged else { return [] }
        readUpTo = now.addingTimeInterval(-60)
        var changed: Set<String> = []
        for (identity, bundleID) in logged where !lookedFor.contains(identity.key) {
            switch await library.shareInstalled(identity, bundleID: bundleID, hub: hub) {
            case .shared: changed.insert(identity.key); lookedFor.insert(identity.key)
            case .nothingToShare: lookedFor.insert(identity.key)
            case .failed: readUpTo = since
            }
        }
        return changed
    }
    #endif

    /// Decodes fully in the background, so the first draw on the main thread does no decoding.
    private nonisolated static func decode(_ data: Data) -> SumPlatformImage? {
        #if os(macOS)
        guard let rep = NSBitmapImageRep(data: data) else { return nil }
        let image = NSImage(size: NSSize(width: rep.pixelsWide / 2, height: rep.pixelsHigh / 2))
        image.addRepresentation(rep)
        return image
        #else
        return UIImage(data: data)?.preparingForDisplay()
        #endif
    }
}

/// The icons on this device's disk, and the hub's they follow.
actor IconLibrary {
    /// What the hub, or this device, knows of one icon.
    private struct Entry: Codable, Equatable {
        var source: Int
        var hash: String
    }

    private struct Index: Decodable {
        var icons: [String: Entry]
    }

    enum Sharing { case shared, nothingToShare, failed }

    private let directory: URL
    /// The icons here, by key.
    private var local: [String: Entry]
    /// The hub's icons by ID, as of the last sync; nil before the first.
    private var remote: [String: Entry]?
    /// The hub didn't answer: don't make every icon wait for it.
    private var hubDownUntil = Date.distantPast

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        // Icons from before they were shared.
        try? FileManager.default.removeItem(at: caches.appendingPathComponent("SumIcons", isDirectory: true))
        directory = caches.appendingPathComponent("SumSharedIcons", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        local = (try? Data(contentsOf: directory.appendingPathComponent("index.json")))
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    /// The icon as PNG: this device's copy, else the hub's, else found here and shared.
    func icon(for identity: IconIdentity, bundleID: String, hub: URL?) async -> Data? {
        let key = identity.key
        if let data = saved(key) { return data }
        if let hub, let data = await download(key, hub: hub) { return data }
        #if os(macOS)
        if let data = InstalledIcons.png(for: identity, bundleID: bundleID) {
            return await keep(data, key, .installedApp, hub: hub)
        }
        #endif
        guard let found = await OnlineIcons.data(for: identity, bundleID: bundleID), let data = IconDrawing.png(from: found) else { return nil }
        return await keep(data, key, .online, hub: hub)
    }

    /// Brings this device's icons in line with the hub's. The keys whose icon changed here; nil without the hub.
    func reconcile(hub: URL) async -> Set<String>? {
        var request = URLRequest(url: hub, timeoutInterval: 15)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let index = try? JSONDecoder().decode(Index.self, from: data) else { return nil }
        remote = index.icons
        hubDownUntil = .distantPast
        var changed: Set<String> = []
        for (key, mine) in local {
            let theirs = index.icons[Self.id(key)]
            if theirs?.hash == mine.hash { continue }
            if let theirs, theirs.source >= mine.source {
                if await download(key, hub: hub) != nil { changed.insert(key) }
            } else if let data = saved(key), let source = IconSource(rawValue: mine.source) {
                if await keep(data, key, source, hub: hub) != data { changed.insert(key) }
            }
        }
        return changed
    }

    #if os(macOS)
    /// Shares this Mac's icon of an app, unless the hub has one from a Mac already.
    func shareInstalled(_ identity: IconIdentity, bundleID: String, hub: URL) async -> Sharing {
        let id = Self.id(identity.key)
        if let theirs = remote?[id], theirs.source >= IconSource.installedApp.rawValue { return .nothingToShare }
        guard let data = InstalledIcons.png(for: identity, bundleID: bundleID) else { return .nothingToShare }
        _ = await keep(data, identity.key, .installedApp, hub: hub)
        return remote?[id] == nil ? .failed : .shared
    }
    #endif

    // MARK: - Disk

    private func saved(_ key: String) -> Data? {
        guard local[key] != nil else { return nil }
        // The system may have emptied the caches folder.
        return try? Data(contentsOf: file(key))
    }

    private func save(_ data: Data, _ key: String, _ entry: Entry) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard (try? data.write(to: file(key), options: .atomic)) != nil else { return }
        local[key] = entry
        try? JSONEncoder().encode(local).write(to: directory.appendingPathComponent("index.json"), options: .atomic)
    }

    private func file(_ key: String) -> URL {
        directory.appendingPathComponent("\(Self.id(key)).png")
    }

    /// Its name on the hub and on disk: names can hold anything, so a hash of the key.
    private static func id(_ key: String) -> String { String(hash(Data(key.utf8)).prefix(32)) }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Hub

    private func download(_ key: String, hub: URL) async -> Data? {
        let id = Self.id(key)
        if let remote, remote[id] == nil { return nil }
        guard Date() > hubDownUntil else { return nil }
        var request = URLRequest(url: hub.appendingPathComponent(id), timeoutInterval: 6)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request), let http = response as? HTTPURLResponse else {
            hubDownUntil = Date().addingTimeInterval(60)
            return nil
        }
        guard http.statusCode == 200, IconDrawing.isImage(data) else { return nil }
        let source = http.value(forHTTPHeaderField: "X-Icon-Source").flatMap(Int.init) ?? IconSource.online.rawValue
        let entry = Entry(source: source, hash: Self.hash(data))
        remote?[id] = entry
        save(data, key, entry)
        return data
    }

    /// Saves an icon found here and shares it. The one to show: the hub's, when another device was first.
    private func keep(_ data: Data, _ key: String, _ source: IconSource, hub: URL?) async -> Data {
        let entry = Entry(source: source.rawValue, hash: Self.hash(data))
        save(data, key, entry)
        guard let hub, Date() > hubDownUntil,
              let url = URL(string: hub.appendingPathComponent(Self.id(key)).absoluteString + "?source=\(source.rawValue)") else { return data }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "PUT"
        request.setValue("image/png", forHTTPHeaderField: "Content-Type")
        guard let (_, response) = try? await URLSession.shared.upload(for: request, from: data) else {
            hubDownUntil = Date().addingTimeInterval(60)
            return data
        }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 204:
            remote?[Self.id(key)] = entry
            return data
        case 409:
            // Already there, from as good a source. Forget that it wasn't.
            remote?[Self.id(key)] = entry
            return await download(key, hub: hub) ?? data
        default:
            return data
        }
    }
}
