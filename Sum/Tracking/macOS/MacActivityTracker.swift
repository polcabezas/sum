#if os(macOS)
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import OSLog
import ServiceManagement
import SumCore

/// Ultra-lightweight, event-driven macOS background activity tracker.
/// Zero aggressive polling: responds immediately to NSWorkspace app activation & sleep/lock notifications,
/// with a gentle 15s leeway heartbeat solely for idle checks, window title refresh, and crash-safe checkpointing.
@MainActor
@Observable
public final class MacActivityTracker {
    public static let shared = MacActivityTracker()

    private static let logger = Logger(subsystem: "com.polcabezas.sum", category: "MacTracker")
    private static let idleThresholdKey = "io.sum.mac.idleThresholdSeconds"
    private static let pausedKey = "io.sum.mac.isPaused"

    public private(set) var isTracking: Bool = false
    public private(set) var isPaused: Bool
    public private(set) var isIdle: Bool = false
    public private(set) var isScreenLocked: Bool = false
    public private(set) var hasAccessibilityAccess: Bool = false

    public private(set) var currentSessionID: String?
    public private(set) var currentAppName: String = "—"
    public private(set) var currentBundleID: String = ""
    public private(set) var currentWindowTitle: String?
    public private(set) var currentDomain: String?
    public private(set) var currentURLString: String?
    public private(set) var currentCategoryID: String = DefaultCatalog.uncategorizedID
    public private(set) var currentSessionStart: Date?
    public private(set) var browserAutomationStatus: BrowserAutomationState = .unknown

    public var idleThresholdSeconds: TimeInterval {
        didSet {
            UserDefaults.standard.set(idleThresholdSeconds, forKey: Self.idleThresholdKey)
        }
    }

    public var launchAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    private struct ActiveSession {
        var id: String
        var bundleID: String
        var appName: String
        var windowTitle: String?
        var domain: String?
        var categoryID: String
        var startDate: Date
        var lastCheckpoint: Date
    }

    private var activeSession: ActiveSession?
    /// Bumped by every app switch and system suspend: a browser's answer that arrives after either is stale and dropped.
    private var contextEpoch = 0
    private var heartbeatTimer: Timer?
    private var browserPollTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    private init() {
        let storedIdle = UserDefaults.standard.double(forKey: Self.idleThresholdKey)
        self.idleThresholdSeconds = storedIdle > 0 ? storedIdle : 10 * 60
        self.isPaused = UserDefaults.standard.bool(forKey: Self.pausedKey)
        self.hasAccessibilityAccess = AXIsProcessTrusted()
    }

    // MARK: - Lifecycle

    public func start() {
        guard !isTracking else { return }
        isTracking = true
        refreshAccessibilityStatus()
        installObservers()

        if !isPaused {
            startHeartbeat()
            captureFrontmostApplication(reason: "startup")
        }
        Self.logger.info("MacActivityTracker started (paused=\(self.isPaused)).")
    }

    public func stop(yieldTimerToOtherDevices: Bool = false) {
        guard isTracking else { return }
        let lastInputAt = Date().addingTimeInterval(-currentSystemIdleSeconds())
        commitActiveSession(endDate: lastInputAt)
        SumStore.shared.cutTracking(after: lastInputAt)
        if yieldTimerToOtherDevices {
            FocusTimerController.shared.yieldOwnershipOnAway(at: lastInputAt, flushSync: true)
        }
        removeObservers()
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        stopBrowserTabTimer()
        isTracking = false
    }

    public func togglePaused() {
        setPaused(!isPaused)
    }

    public func setPaused(_ paused: Bool) {
        isPaused = paused
        UserDefaults.standard.set(paused, forKey: Self.pausedKey)
        if paused {
            // Paused means no work at all: no heartbeat, no browser polling.
            heartbeatTimer?.invalidate()
            heartbeatTimer = nil
            stopBrowserTabTimer()
            commitActiveSession(endDate: Date())
            clearCurrentDisplayState()
            IdlePrompt.shared.forget()
        } else if isTracking {
            startHeartbeat()
            captureFrontmostApplication(reason: "resumed")
        }
    }

    public func refreshAccessibilityStatus() {
        hasAccessibilityAccess = AXIsProcessTrusted()
    }

    public func requestAccessibilityPermission() {
        // Use the exact literal key to stay Swift 6 strict-concurrency clean without global non-Sendable CFString issues
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshAccessibilityStatus()
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            Self.logger.error("SMAppService launchAtLogin toggle failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Observers

    private func installObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter

        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let bundleID = app?.bundleIdentifier
                let appName = app?.localizedName
                let pid = app?.processIdentifier
                Task { @MainActor [weak self] in
                    await self?.handleActivatedApp(bundleID: bundleID, appName: appName, pid: pid)
                }
            }
        )

        let suspendNames: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.willPowerOffNotification
        ]
        for name in suspendNames {
            workspaceObservers.append(
                wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.handleSystemSuspend()
                    }
                }
            )
        }

        let wakeNames: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification
        ]
        for name in wakeNames {
            workspaceObservers.append(
                wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.handleSystemWake()
                    }
                }
            )
        }

        let distCenter = DistributedNotificationCenter.default()
        distributedObservers.append(
            distCenter.addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isScreenLocked = true
                    self?.handleSystemSuspend()
                }
            }
        )
        distributedObservers.append(
            distCenter.addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isScreenLocked = false
                    self?.handleSystemWake()
                }
            }
        )
    }

    private func removeObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { wsCenter.removeObserver(obs) }
        workspaceObservers.removeAll()

        let distCenter = DistributedNotificationCenter.default()
        for obs in distributedObservers { distCenter.removeObserver(obs) }
        distributedObservers.removeAll()
    }

    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        let timer = Timer(timeInterval: 15.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.performHeartbeat()
            }
        }
        // Generous 5s leeway allows macOS App Nap & Timer Coalescing to save battery!
        timer.tolerance = 5.0
        RunLoop.main.add(timer, forMode: .common)
        self.heartbeatTimer = timer
    }

    // MARK: - Event Handling

    private func handleSystemSuspend() {
        contextEpoch += 1
        stopBrowserTabTimer()
        // Sleep, screen lock, or shutdown never shows a Mac idle prompt on wake: instead, automatic app tracking stops
        // at last input while the focus timer yields ownership so another active Mac or iPhone can take over (and off-screen
        // reading keeps running cleanly).
        IdlePrompt.shared.forget()
        let lastInputAt = Date().addingTimeInterval(-currentSystemIdleSeconds())
        if !isPaused {
            commitActiveSession(endDate: lastInputAt)
            SumStore.shared.cutTracking(after: lastInputAt)
        }
        FocusTimerController.shared.yieldOwnershipOnAway(at: lastInputAt, flushSync: true)
    }

    /// You went idle at `date` while the Mac stayed awake: nothing is tracked after it, and any normal screen-work
    /// focus session still owned by this Mac stops at `date` (off-screen timers or timers claimed by another device
    /// continue untouched). `IdlePrompt` lets you opt-in to keep/recover the absence on return.
    private func leave(at date: Date, askOnReturn: Bool) {
        let record = activeSession.map { self.record($0, endDate: max($0.startDate, date)) }
        commitActiveSession(endDate: date)
        SumStore.shared.cutTracking(after: date)
        let stopped = FocusTimerController.shared.autoStopForAbsence(at: date)
        if askOnReturn {
            IdlePrompt.shared.wentIdle(since: date, leaving: record, stoppedSession: stopped)
        }
    }

    private func handleSystemWake() {
        guard !isPaused && !isScreenLocked else { return }
        // Ignore non-interactive wakes (Dark Wake / Power Nap): wait for real input before tracking again.
        guard currentSystemIdleSeconds() < idleThresholdSeconds else {
            isIdle = true
            return
        }
        isIdle = false
        // Re-check for stale/overnight timer before blindly claiming ownership.
        if FocusTimerController.shared.checkStaleTimer(force: true) == nil {
            FocusTimerController.shared.claimOwnershipIfActive()
        }
        captureFrontmostApplication(reason: "wake")
    }

    private func captureFrontmostApplication(reason: String) {
        guard !isPaused && !isScreenLocked else { return }
        guard let front = NSWorkspace.shared.frontmostApplication else { return }
        let bundleID = front.bundleIdentifier, appName = front.localizedName, pid = front.processIdentifier
        Task { await handleActivatedApp(bundleID: bundleID, appName: appName, pid: pid) }
    }

    public func testBrowserTracking(bundleID: String) async -> String {
        let inspector = BrowserTabInspector.shared
        inspector.resetDeniedState(for: bundleID)
        guard NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty == false else {
            return "Open the browser first, then tap Test so macOS can ask for Automation permission."
        }
        if let tab = await inspector.readActiveTab(bundleID: bundleID, forceRetryIfDenied: true) {
            browserAutomationStatus = inspector.status(for: bundleID)
            let site = tab.domain ?? tab.urlString ?? "Private or empty tab"
            return "Connected! Active tab: \(site)\(tab.title.map { " — \($0)" } ?? "")"
        }
        let st = inspector.status(for: bundleID)
        browserAutomationStatus = st
        if st == .denied {
            return "Permission denied. Enable sum. under System Settings → Privacy & Security → Automation."
        }
        return "Connected (no active non-private tab detected right now)."
    }

    private func startBrowserTabTimer() {
        guard browserPollTimer == nil else { return }
        // Runs ONLY while a browser is frontmost (4s cadence, 2s tolerance) to catch tab switches rapidly at near-zero CPU.
        let timer = Timer(timeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshActiveBrowserTabIfNeeded()
            }
        }
        timer.tolerance = 2.0
        RunLoop.main.add(timer, forMode: .common)
        self.browserPollTimer = timer
    }

    private func stopBrowserTabTimer() {
        browserPollTimer?.invalidate()
        browserPollTimer = nil
    }

    /// Whether an answer to a read started at `epoch` still applies: no app switch or suspend since, and still tracking.
    private func isCurrent(_ epoch: Int) -> Bool {
        epoch == contextEpoch && isTracking && !isPaused && !isScreenLocked
    }

    /// The app's window title and, for a browser, its tab (read off the main thread, so this can take a moment).
    private func inspectAppContext(bundleID: String, pid: pid_t?) async -> (windowTitle: String?, domain: String?, urlString: String?) {
        let inspector = BrowserTabInspector.shared
        if inspector.isSupportedBrowser(bundleID: bundleID),
           let tab = await inspector.readActiveTab(bundleID: bundleID) {
            browserAutomationStatus = inspector.status(for: bundleID)
            Blocker.shared.check(tab, bundleID: bundleID)
            let fallbackTitle = tab.title ?? pid.flatMap { readFocusedWindowTitle(pid: $0) }
            let domain = tab.domain ?? DomainExtractor.inferDomain(urlString: tab.urlString, windowTitle: fallbackTitle)
            return (fallbackTitle, domain, tab.urlString)
        }
        if inspector.isSupportedBrowser(bundleID: bundleID) {
            browserAutomationStatus = inspector.status(for: bundleID)
        }
        let axTitle = pid.flatMap { readFocusedWindowTitle(pid: $0) }
        let domain = DomainExtractor.inferDomain(urlString: nil, windowTitle: axTitle)
        return (axTitle, domain, nil)
    }

    private func refreshActiveBrowserTabIfNeeded() async {
        guard !isPaused && !isScreenLocked && !isIdle else {
            stopBrowserTabTimer()
            return
        }
        guard let front = NSWorkspace.shared.frontmostApplication,
              let bundleID = front.bundleIdentifier,
              BrowserTabInspector.shared.isSupportedBrowser(bundleID: bundleID) else {
            stopBrowserTabTimer()
            return
        }
        // The last read hasn't answered yet (a slow browser): skip this turn rather than pile up.
        guard !BrowserTabInspector.shared.isReading(bundleID: bundleID) else { return }

        let epoch = contextEpoch
        let context = await inspectAppContext(bundleID: bundleID, pid: front.processIdentifier)
        guard isCurrent(epoch), !isIdle else { return }
        currentURLString = context.urlString

        guard let active = activeSession, active.bundleID == bundleID else {
            await handleActivatedApp(bundleID: bundleID, appName: front.localizedName, pid: front.processIdentifier)
            return
        }

        if active.domain != context.domain {
            let now = Date()
            commitActiveSession(endDate: now)
            beginSession(
                bundleID: active.bundleID,
                appName: active.appName,
                windowTitle: context.windowTitle,
                domain: context.domain,
                startDate: now
            )
        } else if let newTitle = context.windowTitle, !newTitle.isEmpty {
            activeSession?.windowTitle = newTitle
            currentWindowTitle = newTitle
        }
    }

    private func handleActivatedApp(bundleID: String?, appName: String?, pid: pid_t?) async {
        guard !isPaused && !isScreenLocked else { return }
        if isIdle {
            // An app that opens on its own while you're away isn't you. If it was you, you're back.
            guard currentSystemIdleSeconds() < idleThresholdSeconds else { return }
            isIdle = false
            IdlePrompt.shared.cameBack()
        }
        FocusTimerController.shared.claimOwnershipIfActive()

        let resolvedName = (appName?.isEmpty == false ? appName : nil) ?? bundleID ?? "Unknown App"
        let resolvedBundle = bundleID ?? "mac.\(resolvedName.lowercased())"

        if BrowserTabInspector.shared.isSupportedBrowser(bundleID: resolvedBundle) {
            startBrowserTabTimer()
        } else {
            stopBrowserTabTimer()
        }

        // The switch happened now, even if a slow browser takes a moment to say which tab is open.
        contextEpoch += 1
        let epoch = contextEpoch
        let now = Date()
        let context = await inspectAppContext(bundleID: resolvedBundle, pid: pid)
        // Another switch (or a pause, lock or sleep) came in meanwhile: that one wins.
        guard isCurrent(epoch) else { return }
        let windowTitle = context.windowTitle
        let domain = context.domain
        currentURLString = context.urlString

        // If continuing the exact same app & domain, just keep extending the current session
        if let active = activeSession,
           active.bundleID == resolvedBundle,
           active.domain == domain {
            if let windowTitle, !windowTitle.isEmpty {
                activeSession?.windowTitle = windowTitle
                currentWindowTitle = windowTitle
            }
            return
        }

        // Otherwise finalize previous session and start the new one
        commitActiveSession(endDate: now)
        beginSession(
            bundleID: resolvedBundle,
            appName: resolvedName,
            windowTitle: windowTitle,
            domain: domain,
            startDate: now
        )
    }

    private func performHeartbeat() async {
        refreshAccessibilityStatus()
        guard !isPaused && !isScreenLocked else { return }

        let idleSeconds = currentSystemIdleSeconds()
        if idleSeconds >= idleThresholdSeconds {
            if !isIdle {
                isIdle = true
                stopBrowserTabTimer()
                // End the active session cleanly at the moment user actually became idle!
                let effectiveEnd = Date().addingTimeInterval(-idleSeconds)
                contextEpoch += 1
                leave(at: effectiveEnd, askOnReturn: true)
                Self.logger.debug("User entered idle state (idle=\(Int(idleSeconds))s).")
            }
            return
        }

        if isIdle {
            isIdle = false
            IdlePrompt.shared.cameBack()
            FocusTimerController.shared.claimOwnershipIfActive()
            captureFrontmostApplication(reason: "idle-end")
            return
        }

        FocusTimerController.shared.claimOwnershipIfActive()

        // Refresh active window title / browser domain in case user switched browser tabs without switching apps
        if let front = NSWorkspace.shared.frontmostApplication {
            let resolvedBundle = front.bundleIdentifier ?? activeSession?.bundleID ?? ""
            // A frontmost browser's tab is kept current by its 4 s poll: reading it here too would only add Apple Events.
            let polled = browserPollTimer != nil && BrowserTabInspector.shared.isSupportedBrowser(bundleID: resolvedBundle)
            let epoch = contextEpoch
            let context = polled ? nil : await inspectAppContext(bundleID: resolvedBundle, pid: front.processIdentifier)
            guard isCurrent(epoch), !isIdle else { return }
            let newTitle = context?.windowTitle
            if let context { currentURLString = context.urlString }

            if let active = activeSession {
                if let context, active.bundleID == resolvedBundle,
                   active.domain != context.domain {
                    // Tab/site switched inside the same browser -> split session accurately!
                    let now = Date()
                    commitActiveSession(endDate: now)
                    beginSession(
                        bundleID: active.bundleID,
                        appName: active.appName,
                        windowTitle: newTitle,
                        domain: context.domain,
                        startDate: now
                    )
                    return
                }
                if let newTitle, !newTitle.isEmpty {
                    activeSession?.windowTitle = newTitle
                    currentWindowTitle = newTitle
                }
                // Crash-safe periodic checkpoint every 30s so active work shows up live in dashboard & survives sudden power-off
                let now = Date()
                if now.timeIntervalSince(active.lastCheckpoint) >= 30 {
                    checkpointActiveSession(at: now)
                }
            } else {
                captureFrontmostApplication(reason: "heartbeat-recover")
            }
        }
    }

    // MARK: - Session Persistence

    private func beginSession(
        bundleID: String,
        appName: String,
        windowTitle: String?,
        domain: String?,
        startDate: Date
    ) {
        let engine = SumStore.shared.currentRuleEngine()
        let categoryID = engine.categorize(
            bundleID: bundleID,
            appName: appName,
            windowTitle: windowTitle,
            domain: domain,
            inWorkBlock: SumStore.shared.isInWorkBlock
        )

        let newID = UUID().uuidString
        activeSession = ActiveSession(
            id: newID,
            bundleID: bundleID,
            appName: appName,
            windowTitle: windowTitle,
            domain: domain,
            categoryID: categoryID,
            startDate: startDate,
            lastCheckpoint: startDate
        )

        currentSessionID = newID
        currentAppName = appName
        currentBundleID = bundleID
        currentWindowTitle = windowTitle
        currentDomain = domain
        currentCategoryID = SumStore.shared.isLearnedNow(categoryID, appName: appName, windowTitle: windowTitle, domain: domain) ? DefaultCatalog.researchID : categoryID
        currentSessionStart = startDate
    }

    private func checkpointActiveSession(at now: Date) {
        guard var active = activeSession else { return }
        guard now.timeIntervalSince(active.startDate) >= 5 else { return }
        active.lastCheckpoint = now
        activeSession = active
        persist(active, endDate: now)
    }

    private func commitActiveSession(endDate: Date) {
        guard let active = activeSession else { return }
        activeSession = nil
        currentSessionID = nil
        let effectiveEnd = max(active.startDate, endDate)
        // Ignore ultra-brief (< 3s) accidental Cmd-Tab pass-through switches
        guard effectiveEnd.timeIntervalSince(active.startDate) >= 3 else { return }
        persist(active, endDate: effectiveEnd)
    }

    private func persist(_ session: ActiveSession, endDate: Date) {
        SumStore.shared.upsertSession(record(session, endDate: endDate))
    }

    private func record(_ session: ActiveSession, endDate: Date) -> ActivityRecord {
        let category = settledCategory(session, endDate: endDate)
        let isLearned = SumStore.shared.isLearnedNow(category, appName: session.appName, windowTitle: session.windowTitle, domain: session.domain)
        return ActivityRecord(
            id: session.id,
            deviceID: DeviceIdentity.currentID,
            deviceName: DeviceIdentity.currentName,
            deviceKind: .mac,
            bundleID: session.bundleID,
            appName: session.appName,
            windowTitle: session.windowTitle,
            domain: session.domain,
            categoryID: isLearned ? DefaultCatalog.researchID : category,
            startDate: session.startDate,
            endDate: endDate,
            source: .macAutomatic,
            isFocusSession: FocusTimerController.shared.isRunning,
            learnedInEntry: isLearned ? true : nil
        )
    }

    /// Music is Rest until it has been in front for two minutes.
    private func settledCategory(_ session: ActiveSession, endDate: Date) -> String {
        guard session.categoryID == DefaultCatalog.breakID else { return session.categoryID }
        let store = SumStore.shared
        return store.currentRuleEngine().settled(session.categoryID, lasting: endDate.timeIntervalSince(session.startDate), inWorkBlock: store.isInWorkBlock)
    }

    private func clearCurrentDisplayState() {
        currentSessionID = nil
        currentAppName = "Paused"
        currentBundleID = ""
        currentWindowTitle = nil
        currentDomain = nil
        currentSessionStart = nil
    }

    // MARK: - Low-Level Official macOS Helpers

    /// Since the keyboard, mouse or trackpad was last touched. Only the hardware's own events count: clicks and keys
    /// another app makes up (an agent working while you're at lunch) aren't you.
    private func currentSystemIdleSeconds() -> TimeInterval {
        let eventTypes: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        let minimumIdle = eventTypes
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }
            .filter { $0 >= 0 && $0.isFinite }
            .min()
        return minimumIdle ?? 0
    }

    private func readFocusedWindowTitle(pid: pid_t) -> String? {
        guard hasAccessibilityAccess else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        // A hung app must not stall the main thread: give up after half a second (the default is about 6 s).
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        var focusedWindowRef: CFTypeRef?
        let winStatus = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindowRef)
        guard winStatus == .success, let windowObj = focusedWindowRef else { return nil }
        guard CFGetTypeID(windowObj) == AXUIElementGetTypeID() else { return nil }
        let windowElement = windowObj as! AXUIElement

        var titleRef: CFTypeRef?
        let titleStatus = AXUIElementCopyAttributeValue(windowElement, kAXTitleAttribute as CFString, &titleRef)
        guard titleStatus == .success, let title = titleRef as? String, !title.isEmpty else {
            return nil
        }
        return title
    }
}
#endif
