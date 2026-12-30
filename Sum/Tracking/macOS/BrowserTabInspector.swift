#if os(macOS)
import AppKit
import Foundation
import OSLog
import SumCore

public struct ActiveBrowserTab: Sendable, Equatable {
    public var urlString: String?
    public var domain: String?
    public var title: String?
    public var spaceOrProfile: String?
}

public enum BrowserAutomationState: Equatable, Sendable {
    case unknown
    case granted
    case denied
    case unsupported
}

/// Ultra-minimal, zero-extension macOS browser active-tab reader using native Apple Events (`NSAppleScript`).
/// First-class support for Search by Office Commun (`com.officecommun.search`), Safari, Arc, Chrome, Brave, Edge, Orion, Vivaldi, and Opera.
@MainActor
public final class BrowserTabInspector {
    public static let shared = BrowserTabInspector()

    private static let logger = Logger(subsystem: "com.polcabezas.sum", category: "BrowserInspector")

    public enum BrowserDialect: Sendable {
        /// Uses Safari's terminology: `current tab of front window` -> `URL`, `name`
        case safariCompatible(bundleID: String, supportsSpace: Bool)
        /// Uses Chromium's terminology: `active tab of front window` -> `URL`, `title`
        case chromiumCompatible(bundleID: String)
        /// Fallback to AX window title only (e.g. Firefox)
        case titleOnly
    }

    public static let supportedBrowsers: [String: BrowserDialect] = [
        "com.officecommun.search": .safariCompatible(bundleID: "com.officecommun.search", supportsSpace: true),
        "com.apple.Safari": .safariCompatible(bundleID: "com.apple.Safari", supportsSpace: false),
        "com.apple.SafariTechnologyPreview": .safariCompatible(bundleID: "com.apple.SafariTechnologyPreview", supportsSpace: false),
        "com.kagi.kagimacOS": .safariCompatible(bundleID: "com.kagi.kagimacOS", supportsSpace: false),
        "company.thebrowser.Browser": .chromiumCompatible(bundleID: "company.thebrowser.Browser"),
        "com.google.Chrome": .chromiumCompatible(bundleID: "com.google.Chrome"),
        "com.google.Chrome.canary": .chromiumCompatible(bundleID: "com.google.Chrome.canary"),
        "com.brave.Browser": .chromiumCompatible(bundleID: "com.brave.Browser"),
        "com.microsoft.edgemac": .chromiumCompatible(bundleID: "com.microsoft.edgemac"),
        "com.vivaldi.Vivaldi": .chromiumCompatible(bundleID: "com.vivaldi.Vivaldi"),
        "com.operasoftware.Opera": .chromiumCompatible(bundleID: "com.operasoftware.Opera"),
        "org.mozilla.firefox": .titleOnly
    ]

    public private(set) var automationStatusByBundleID: [String: BrowserAutomationState] = [:]
    /// The read running for each browser, if any. Kept only while it runs.
    private var reads: [String: Task<ActiveBrowserTab?, Never>] = [:]

    private init() {}

    public func isSupportedBrowser(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return Self.supportedBrowsers[bundleID] != nil
    }

    public func status(for bundleID: String) -> BrowserAutomationState {
        automationStatusByBundleID[bundleID] ?? .unknown
    }

    /// Whether sum. may send Apple Events to a running browser, checked without asking the user:
    /// granted, denied, unknown (not asked yet), or nil when the browser isn't running.
    public func automationAccess(bundleID: String) async -> BrowserAutomationState? {
        await AppleEvents.shared.automationAccess(bundleID: bundleID)
    }

    /// Whether a read of this browser's tab is still running (a slow browser): a poll then skips its turn.
    public func isReading(bundleID: String) -> Bool {
        reads[bundleID] != nil
    }

    public func resetDeniedState(for bundleID: String) {
        automationStatusByBundleID[bundleID] = .unknown
    }

    public func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Queries the frontmost browser's active tab URL and page title via native Apple Events, off the main thread.
    /// Respects private browsing tabs (Search & Safari return `missing value` for private tabs).
    /// `forceRetryIfDenied` is the explicit Test in Settings: it also waits long enough to answer macOS's Automation prompt.
    public func readActiveTab(bundleID: String, forceRetryIfDenied: Bool = false) async -> ActiveBrowserTab? {
        guard let dialect = Self.supportedBrowsers[bundleID] else { return nil }

        if !forceRetryIfDenied && automationStatusByBundleID[bundleID] == .denied {
            return nil
        }

        // One read per browser at a time: whoever asks while one runs shares its answer instead of queueing another.
        if let running = reads[bundleID] {
            return await running.value
        }

        let source: String
        switch dialect {
        case .safariCompatible(let bid, let supportsSpace):
            if supportsSpace {
                // Uses Search.sdef exact terminology (Search by Office Commun)
                source = """
                tell application id "\(bid)"
                    if (count of windows) > 0 then
                        set w to front window
                        set t to current tab of w
                        if t is not missing value then
                            set tabURL to ""
                            set tabName to ""
                            set winSpace to ""
                            try
                                set tabURL to URL of t
                            end try
                            try
                                set tabName to name of t
                            end try
                            try
                                set s to space of w
                                if s is not missing value then set winSpace to s
                            end try
                            return tabURL & linefeed & tabName & linefeed & winSpace
                        end if
                    end if
                end tell
                """
            } else {
                source = """
                tell application id "\(bid)"
                    if (count of windows) > 0 then
                        set t to current tab of front window
                        if t is not missing value then
                            set tabURL to ""
                            set tabName to ""
                            try
                                set tabURL to URL of t
                            end try
                            try
                                set tabName to name of t
                            end try
                            return tabURL & linefeed & tabName
                        end if
                    end if
                end tell
                """
            }
        case .chromiumCompatible(let bid):
            source = """
            tell application id "\(bid)"
                if (count of windows) > 0 then
                    set t to active tab of front window
                    if t is not missing value then
                        set tabURL to ""
                        set tabName to ""
                        try
                            set tabURL to URL of t
                        end try
                        try
                            set tabName to title of t
                        end try
                        return tabURL & linefeed & tabName
                    end if
                end if
            end tell
            """
        case .titleOnly:
            automationStatusByBundleID[bundleID] = .unsupported
            return nil
        }

        // The 4 s poll reuses one compiled script per browser; the rare Test compiles its own, with a long timeout.
        let read = Task {
            let result = await AppleEvents.shared.run(
                source, in: bundleID, timeout: forceRetryIfDenied ? 60 : 2, cacheKey: forceRetryIfDenied ? nil : bundleID
            )
            return self.applyRead(result, bundleID: bundleID)
        }
        reads[bundleID] = read
        let tab = await read.value
        reads[bundleID] = nil
        return tab
    }

    private func applyRead(_ result: AppleEvents.Result, bundleID: String) -> ActiveBrowserTab? {
        if let errorNumber = result.error {
            if errorNumber == -1743 {
                // errAEEventNotPermitted — user denied or hasn't granted Automation permission
                automationStatusByBundleID[bundleID] = .denied
                Self.logger.warning("Automation permission denied for \(bundleID, privacy: .public) (-1743).")
            }
            return nil
        }

        automationStatusByBundleID[bundleID] = .granted

        guard let raw = result.text, !raw.isEmpty else {
            return nil
        }

        let lines = raw.components(separatedBy: "\n")
        let urlString = lines.indices.contains(0) ? lines[0].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let title = lines.indices.contains(1) ? lines[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let space = lines.indices.contains(2) ? lines[2].trimmingCharacters(in: .whitespacesAndNewlines) : ""

        let cleanURL = urlString.isEmpty ? nil : urlString
        let cleanTitle = title.isEmpty ? nil : title
        let cleanSpace = space.isEmpty ? nil : space
        let domain = DomainExtractor.inferDomain(urlString: cleanURL, windowTitle: cleanTitle)

        return ActiveBrowserTab(
            urlString: cleanURL,
            domain: domain,
            title: cleanTitle,
            spaceOrProfile: cleanSpace
        )
    }

    /// Installed browsers whose tabs sum. can read and redirect, for Settings and the menu bar.
    public func installedBrowsers() -> [(bundleID: String, name: String)] {
        let ordered: [(String, String)] = [
            ("com.officecommun.search", "Search"),
            ("com.apple.Safari", "Safari"),
            ("com.apple.SafariTechnologyPreview", "Safari Technology Preview"),
            ("company.thebrowser.Browser", "Arc"),
            ("com.google.Chrome", "Google Chrome"),
            ("com.google.Chrome.canary", "Chrome Canary"),
            ("com.brave.Browser", "Brave"),
            ("com.microsoft.edgemac", "Microsoft Edge"),
            ("com.kagi.kagimacOS", "Orion"),
            ("com.vivaldi.Vivaldi", "Vivaldi"),
            ("com.operasoftware.Opera", "Opera")
        ]
        return ordered.filter { bundleID, _ in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
        }
    }
}

/// Every Apple Event sum. sends (tab reads, blocked-tab redirects, permission checks) runs here: one serial
/// background queue, so a slow or hung browser never blocks the UI and NSAppleScript is never used concurrently.
/// Idle unless asked; keeps only the compiled read script of each browser it polls.
actor AppleEvents {
    static let shared = AppleEvents()

    typealias Result = (text: String?, error: Int?)

    private let queue = DispatchSerialQueue(label: "com.polcabezas.sum.apple-events", qos: .utility)
    private var compiled: [String: NSAppleScript] = [:]

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    /// Runs `source` (which talks to `bundleID`), each event giving up after `timeout` seconds so a hung browser
    /// can't stall the queue. Returns the script's text, or its error number. Pass `cacheKey` for scripts run over and over.
    func run(_ source: String, in bundleID: String, timeout: Int = 2, cacheKey: String? = nil) -> Result {
        // The browser may have quit while this waited its turn: telling it anything would launch it again.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
            return (nil, Int(procNotFound))
        }
        let script: NSAppleScript
        if let cacheKey, let cached = compiled[cacheKey] {
            script = cached
        } else if let created = NSAppleScript(source: "with timeout of \(timeout) seconds\n\(source)\nend timeout") {
            if let cacheKey { compiled[cacheKey] = created }
            script = created
        } else {
            return (nil, 0)
        }
        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            return (nil, (errorInfo[NSAppleScript.errorNumber] as? Int) ?? 0)
        }
        return (descriptor.stringValue, nil)
    }

    /// See `BrowserTabInspector.automationAccess(bundleID:)`.
    func automationAccess(bundleID: String) -> BrowserAutomationState? {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        switch AEDeterminePermissionToAutomateTarget(target.aeDesc, AEEventClass(typeWildCard), AEEventID(typeWildCard), false) {
        case noErr: return .granted
        case OSStatus(procNotFound): return nil
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .unknown
        }
    }
}
#endif
