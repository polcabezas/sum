#if os(macOS)
import AppKit
import Foundation
import SumCore

/// Apps (bundle IDs or app names) and website domains blocked while a work block runs.
struct BlockList: Codable, Equatable {
    var apps: [String]
    var domains: [String]

    /// Everything the default rules file under Entertainment.
    static var defaults: BlockList {
        let rules = DefaultCatalog.rules.filter { $0.categoryID == DefaultCatalog.entertainmentID }
        return BlockList(
            apps: rules.filter { $0.field == .bundleID || $0.field == .appName }.map(\.pattern),
            domains: rules.filter { $0.field == .domain }.map { $0.pattern.lowercased() }
        )
    }
}

/// Blocks apps and websites while a focus session runs (started by you or by a schedule), as the Focus app did.
/// Apps: force-quit on block start, launch and activation.
/// Websites, in order: the browser extension blocks them before they load (`BrowserBridge`); else the front tab is
/// sent to the blocked page over Apple Events; else (Search, whose tabs can't be redirected) the tab is closed.
/// Browsers sum. can't see into at all are quit while a block runs, so no browser is a way around it.
/// Each of these is counted as a blocked attempt (`BlockedAttemptsStore`), as are the extension's own blocks.
@MainActor
@Observable
final class Blocker {
    static let shared = Blocker()

    private static let listKey = "io.sum.blockList"
    private let protected: Set<String> = [Bundle.main.bundleIdentifier?.lowercased() ?? "", "com.apple.finder"]

    /// Every browser sum. knows of. Those it can't read tabs from are quit during a block unless the extension runs in them.
    static let knownBrowsers: Set<String> = [
        "com.officecommun.search", "com.apple.Safari", "com.apple.SafariTechnologyPreview", "company.thebrowser.Browser",
        "company.thebrowser.dia", "com.google.Chrome", "com.google.Chrome.canary", "org.chromium.Chromium",
        "com.brave.Browser", "com.microsoft.edgemac", "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition",
        "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "com.kagi.kagimacOS", "app.zen-browser.zen", "ai.perplexity.comet",
    ]

    private(set) var isActive = false
    /// When the running block ends; nil while active means it has no end (a timer that runs until stopped).
    private(set) var until: Date?
    /// Apps and sites the running entry uses for learning, let through for it (keys, see `LearningApps`).
    private(set) var allowed: Set<String> = []
    /// Apps and sites to block. While a block runs entries can be added but not removed.
    private(set) var list: BlockList {
        didSet { Self.save(list); pushRules() }
    }

    @ObservationIgnored private var tokens: [NSObjectProtocol] = []

    private init() {
        list = Self.load()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // Delivered on the main queue; sweep() returns at once when no block is running.
                MainActor.assumeIsolated { self?.sweep() }
            })
        }
    }

    // MARK: - Block lifecycle

    func setActive(_ active: Bool, until end: Date?, allowing apps: Set<String>) {
        let end = active ? end : nil
        let apps = active ? apps : []
        guard active != isActive || end != until || apps != allowed else { return }
        let starting = active && !isActive
        // An entry that used an app ended, or another began: it is blocked again.
        let closing = active && !allowed.isSubset(of: apps)
        isActive = active
        until = end
        allowed = apps
        pushRules()
        guard starting || closing else { return }
        if starting { BlockedAttemptsStore.shared.blockStarted() }
        sweep()
        guard let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return }
        Task {
            if let tab = await BrowserTabInspector.shared.readActiveTab(bundleID: front) {
                check(tab, bundleID: front)
            }
        }
    }

    private func pushRules() {
        BrowserBridge.shared.update(isActive ? .init(domains: blockedDomains, until: until, openEnded: until == nil) : .none)
    }

    private var blockedDomains: [String] {
        allowed.isEmpty ? list.domains : list.domains.filter { domain in LearningApps.key(domain).map { !allowed.contains($0) } ?? true }
    }

    func sweep() {
        guard isActive else { return }
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            guard let entry = blockedEntry(for: app) ?? (isBlind(app) ? app.bundleIdentifier : nil) else { continue }
            if app.forceTerminate() { BlockedAttemptsStore.shared.record(.app(entry)) }
        }
    }

    /// The block list entry (bundle ID or name) that blocks this app.
    private func blockedEntry(for app: NSRunningApplication) -> String? {
        guard app.activationPolicy == .regular,
              let bid = app.bundleIdentifier?.lowercased(), !protected.contains(bid) else { return nil }
        let name = app.localizedName?.lowercased()
        if !allowed.isEmpty, let key = app.localizedName.flatMap(LearningApps.key), allowed.contains(key) { return nil }
        return list.apps.first { $0.lowercased() == bid || $0.lowercased() == name }
    }

    /// A browser whose sites sum. can't check: no extension, and no Apple Events (unsupported, or access denied).
    private func isBlind(_ app: NSRunningApplication) -> Bool {
        guard !list.domains.isEmpty, let bid = app.bundleIdentifier, Self.knownBrowsers.contains(bid),
              !BrowserBridge.shared.covers(bid) else { return false }
        let inspector = BrowserTabInspector.shared
        return !inspector.isSupportedBrowser(bundleID: bid) || inspector.status(for: bid) == .denied
    }

    // MARK: - Websites

    /// Called with the active tab whenever the tracker reads it (app switch, 4 s browser poll, heartbeat).
    func check(_ tab: ActiveBrowserTab, bundleID: String) {
        guard isActive,
              let host = (tab.urlString.flatMap { URL(string: $0)?.host } ?? tab.domain)?.lowercased(),
              let domain = listDomain(for: host), blockedDomains.contains(domain),
              !BrowserBridge.shared.covers(bundleID) else { return }
        BlockedAttemptsStore.shared.record(.site(domain))
        Task {
            if await redirect(bundleID: bundleID, to: Self.blockedPageURL) { return }
            if await redirect(bundleID: bundleID, to: Self.blockedDataURL) { return }
            closeFrontTab(of: bundleID)
        }
    }

    /// A site the browser extension blocked at `date`, as it reported it: counted under the block list's domain.
    func extensionBlocked(host: String, at date: Date) {
        let host = host.lowercased()
        guard !host.isEmpty else { return }
        BlockedAttemptsStore.shared.record(.site(listDomain(for: host) ?? host), at: date)
    }

    /// The block list domain `host` falls under.
    private func listDomain(for host: String) -> String? {
        list.domains.first { host == $0 || host.hasSuffix("." + $0) }
    }

    /// For browsers whose tabs can't be redirected (Search): ⌘W closes the tab, which needs Accessibility access.
    /// Without it, the browser is hidden.
    private func closeFrontTab(of bundleID: String) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return }
        guard AXIsProcessTrusted() else {
            app.hide()
            return
        }
        let w: CGKeyCode = 13
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: w, keyDown: down)
            event?.flags = .maskCommand
            event?.postToPid(app.processIdentifier)
        }
    }

    /// Sends the browser's front tab to `url`, off the main thread (see `AppleEvents`).
    private func redirect(bundleID: String, to url: String) async -> Bool {
        // Search's tab URL is read-only to Apple Events.
        guard bundleID != "com.officecommun.search" else { return false }
        let tab: String
        switch BrowserTabInspector.supportedBrowsers[bundleID] {
        case .safariCompatible?: tab = "current tab of front window"
        case .chromiumCompatible?: tab = "active tab of front window"
        default: return false
        }
        let source = "tell application id \"\(bundleID)\" to set URL of \(tab) to \"\(url)\""
        return await AppleEvents.shared.run(source, in: bundleID).error == nil
    }

    private static let blockedPageURL: String =
        Bundle.main.url(forResource: "blocked", withExtension: "html")?.absoluteString ?? "about:blank"

    private static let blockedDataURL: String = {
        guard let url = Bundle.main.url(forResource: "blocked", withExtension: "html"),
              let html = try? String(contentsOf: url, encoding: .utf8),
              let encoded = html.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return "about:blank" }
        return "data:text/html;charset=utf-8," + encoded
    }()

    // MARK: - Editing

    func addApp(_ entry: String) {
        let entry = entry.trimmingCharacters(in: .whitespaces)
        guard !entry.isEmpty, !list.apps.contains(where: { $0.caseInsensitiveCompare(entry) == .orderedSame }) else { return }
        list.apps.append(entry)
        sweep()
    }

    func addDomain(_ input: String) {
        var text = input.trimmingCharacters(in: .whitespaces).lowercased()
        if !text.contains("://") { text = "https://" + text }
        guard var host = URL(string: text)?.host, host.contains(".") else { return }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard !list.domains.contains(host) else { return }
        list.domains.append(host)
    }

    /// Like Focus: nothing comes off the list while a block runs.
    func remove(app entry: String) {
        guard !isActive else { return }
        list.apps.removeAll { $0 == entry }
    }

    func remove(domain: String) {
        guard !isActive else { return }
        list.domains.removeAll { $0 == domain }
    }

    // MARK: - Persistence

    private static func load() -> BlockList {
        if let data = UserDefaults.standard.data(forKey: listKey),
           let list = try? JSONDecoder().decode(BlockList.self, from: data) {
            return list
        }
        var list = BlockList.defaults
        if let focus = importFocusApp() {
            list.apps = unique(list.apps + focus.apps)
            list.domains = unique(list.domains + focus.domains)
        }
        save(list)
        return list
    }

    private static func save(_ list: BlockList) {
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: listKey)
    }

    /// One-time import from the retired Focus app (~/Library/Application Support/Focus/state.json): every mode's lists.
    private static func importFocusApp() -> BlockList? {
        struct FocusState: Decodable {
            struct Mode: Decodable { var domains: [String]?; var appBundleIDs: [String]? }
            var modes: [Mode]?
        }
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/state.json")
        guard let data = try? Data(contentsOf: url),
              let modes = (try? JSONDecoder().decode(FocusState.self, from: data))?.modes else { return nil }
        return BlockList(
            apps: modes.flatMap { $0.appBundleIDs ?? [] },
            domains: modes.flatMap { $0.domains ?? [] }.map { $0.lowercased() }
        )
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Readable name for a bundle ID entry; app-name entries are returned as-is.
    static func displayName(_ entry: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry) else { return entry }
        return FileManager.default.displayName(atPath: url.path)
    }
}
#endif
