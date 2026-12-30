import SwiftData
import SwiftUI
import SumCore

@main
public struct SumApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(SumAppDelegate.self) private var appDelegate
    #endif
    @Environment(\.scenePhase) private var scenePhase
    private let store = SumStore.shared

    public init() {
        #if os(macOS)
        MacActivityTracker.shared.start()
        // Restores a session that was running at quit, then blocking, the extension's connection and schedules.
        _ = FocusTimerController.shared
        BrowserBridge.shared.start()
        FocusScheduler.shared.start()
        PlannedSessionRunner.shared.start()
        ScreenLogReader.shared.start()
        #endif
        HubSyncEngine.shared.start()
        // The one timer every device shares: a Mac follows it all day, the iPhone and iPad while on screen.
        SharedTimerSync.shared.start()
        // Planned sessions changed while sum. was closed reach Google; coming to the front reads Google's edits back.
        GoogleCalendarService.shared.start()
        NotificationManager.shared.start()
        #if os(iOS)
        LiveActivityManager.shared.sync()
        #endif
        Task { await SumStore.shared.refreshSampleDataIfNeeded() }
    }

    public var body: some Scene {
        WindowGroup("sum.", id: "main-dashboard") {
            RootNavigationView()
                .modelContainer(store.container)
                #if os(macOS)
                .frame(minWidth: 880, minHeight: 600)
                #endif
                .onChange(of: scenePhase) { _, newPhase in
                    #if os(iOS)
                    // The iPhone and iPad follow the shared timer while sum. is on screen.
                    if newPhase == .active { SharedTimerSync.shared.start() } else if newPhase == .background { SharedTimerSync.shared.stop() }
                    #endif
                    if newPhase == .active {
                        SumStore.shared.refreshShortcutTelemetry()
                        FocusTimerController.shared.resetStaleDismissal()
                        #if os(iOS)
                        LiveActivityManager.shared.sync()
                        #endif
                        Task {
                            await NotificationManager.shared.refreshAuthorizationStatus()
                            await HubSyncEngine.shared.syncNow()
                            FocusTimerController.shared.checkStaleTimer()
                            NotificationManager.shared.rescheduleTimerNotifications()
                            #if os(iOS)
                            LiveActivityManager.shared.sync()
                            #endif
                        }
                    }
                }
        }
        #if os(macOS)
        .defaultSize(width: 1120, height: 740)
        .windowStyle(.titleBar)
        .commands {
            AppSettingsCommands()
        }
        #endif

        #if os(macOS)
        MenuBarExtra {
            MenuBarPopoverView()
        } label: {
            MenuBarLabelView()
                .presentsIdlePrompt()
        }
        .menuBarExtraStyle(.window)

        Window("Emergency Exit", id: EmergencyExitView.windowID) {
            EmergencyExitView()
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Window("Idle Time", id: IdlePromptWindow.windowID) {
            IdlePromptWindow()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .windowLevel(.floating)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)
        .commandsRemoved()
        #endif
    }
}

#if os(macOS)
extension Notification.Name {
    static let toggleSumSidebar = Notification.Name("sum.toggleSidebar")
}

/// Standard macOS "Settings…" (⌘,) and "Toggle Sidebar" (⌘\ / ⌃⌘S) menu items.
private struct AppSettingsCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                DashboardState.shared.jumpToSettings()
                let main = NSApp.windows.first {
                    ($0.isVisible || $0.isMiniaturized) && $0.identifier?.rawValue.hasPrefix("main-dashboard") == true
                }
                if let main {
                    if main.isMiniaturized { main.deminiaturize(nil) }
                    main.makeKeyAndOrderFront(nil)
                } else {
                    openWindow(id: "main-dashboard")
                }
                NSApp.activate()
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(replacing: .sidebar) {
            Button("Toggle Sidebar") {
                NotificationCenter.default.post(name: .toggleSumSidebar, object: nil)
            }
            .keyboardShortcut("\\", modifiers: .command)
        }
    }
}

/// Like Focus: sum. can't be quit while a locked block runs (a timed session that blocks, or a scheduled one),
/// except to log out, restart or shut down. A timer that runs until stopped doesn't hold it. A quit asked for in
/// sum. itself (⌘Q, its menus) is confirmed first. Saves the tracked app on quit.
@MainActor
final class SumAppDelegate: NSObject, NSApplicationDelegate {
    static let confirmsQuitKey = "confirmsQuit"
    private var handledTimerOnQuit = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let event = NSAppleEventManager.shared().currentAppleEvent
        // macOS says why it asks apps to quit ('why?') only when logging out, restarting or shutting down.
        let quitReason = event?.attributeDescriptor(forKeyword: AEKeyword(0x7768_793F))
        if FocusTimerController.shared.isLocked { return quitReason == nil ? .terminateCancel : .terminateNow }
        // On manual quit (⌘Q / menu) with an active timer, always let the user decide what happens to the timer.
        if event == nil, FocusTimerController.shared.isRunning {
            return confirmQuitWithActiveTimer() ? .terminateNow : .terminateCancel
        }
        // The Dock, scripts and the system send an Apple Event: they quit without asking.
        guard event == nil, UserDefaults.standard.object(forKey: Self.confirmsQuitKey) as? Bool ?? true else { return .terminateNow }
        return confirmQuit() ? .terminateNow : .terminateCancel
    }

    private func confirmQuitWithActiveTimer() -> Bool {
        let focus = FocusTimerController.shared
        let task = focus.taskName ?? "Untitled entry"
        let elapsed = focus.entryStart.map { DurationFormatting.compact(Date().timeIntervalSince($0)) } ?? ""
        let alert = NSAlert()
        alert.messageText = "You have an active timer"
        alert.informativeText = "“\(task)”\(elapsed.isEmpty ? "" : " (\(elapsed))") is still running. Stop it before quitting, or keep it running off-screen / on your other devices?"
        alert.addButton(withTitle: "Stop timer & Quit")
        alert.addButton(withTitle: "Keep running & Quit")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            handledTimerOnQuit = true
            focus.stopSession(flushSync: true)
            return true
        case .alertSecondButtonReturn:
            handledTimerOnQuit = true
            focus.setOffScreen(true)
            focus.yieldOwnershipOnAway(at: Date(), flushSync: true)
            return true
        default:
            return false
        }
    }

    private func confirmQuit() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Quit sum.?"
        alert.informativeText = FocusTimerController.shared.isBlocking
            ? "Screen time isn't tracked, and apps aren't blocked, until you open sum. again."
            : "Screen time isn't tracked until you open sum. again."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't ask again"
        NSApp.activate()
        let quits = alert.runModal() == .alertFirstButtonReturn
        if quits, alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(false, forKey: Self.confirmsQuitKey)
        }
        return quits
    }

    func applicationWillTerminate(_ notification: Notification) {
        MacActivityTracker.shared.stop(yieldTimerToOtherDevices: !handledTimerOnQuit)
        BlockedAttemptsStore.shared.flush()
    }
}
#endif
