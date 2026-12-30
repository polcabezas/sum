#if os(macOS)
import AppKit
import Combine
import SwiftData
import SwiftUI
import SumCore

/// The menu bar icon: the sum. mark, with the minutes left next to it while an entry with a deadline runs (a length,
/// an Until time or a planned session), or the time so far ("0:42") while one runs until stopped, as Toggl shows it.
/// Blocking shows inside the popover, not here.
/// It updates at most once a minute, and never while no timer runs.
public struct MenuBarLabelView: View {
    /// Moves on only when the shown minute changes.
    @State private var minuteTick = Date()

    public init() {}

    private struct Clock: Equatable {
        var start: Date
        var end: Date?
    }

    public var body: some View {
        // Touching the timer first also restores a block that was running when sum. last quit.
        let focus = FocusTimerController.shared
        let clock = focus.isRunning ? focus.startDate.map { Clock(start: focus.entryStart ?? $0, end: focus.entryDeadline) } : nil
        let _ = minuteTick
        let time = clock.map { $0.end.map { Self.minutesLeft(until: $0, now: Date()) } ?? Self.elapsed(since: $0.start, now: Date()) }
        Image(nsImage: MenuBarMark.image(time: time))
            .accessibilityLabel(time.map { "sum., \($0)" } ?? "sum.")
            // Reads only the session's start and end, never a per-second counter, and sleeps until the next minute.
            .task(id: clock) {
                guard let clock else { return }
                while !Task.isCancelled {
                    minuteTick = Date()
                    let seconds: TimeInterval
                    if let end = clock.end {
                        let remaining = end.timeIntervalSince(minuteTick)
                        guard remaining > 0 else { return }
                        seconds = remaining.truncatingRemainder(dividingBy: 60)
                    } else {
                        seconds = 60 - minuteTick.timeIntervalSince(clock.start).truncatingRemainder(dividingBy: 60)
                    }
                    try? await Task.sleep(for: .seconds((seconds <= 0 ? 60 : seconds) + 0.05))
                }
            }
    }

    /// Whole minutes so far: "0:42", "2:05".
    static func elapsed(since start: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(start) / 60))
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    /// Rounded up to the minute: "24m", "1h 05m".
    static func minutesLeft(until end: Date, now: Date) -> String {
        let minutes = max(0, Int((end.timeIntervalSince(now) / 60).rounded(.up)))
        return minutes >= 60 ? String(format: "%dh %02dm", minutes / 60, minutes % 60) : "\(minutes)m"
    }
}

/// The menu bar item as one template image: the mark, and the time with its digits centred on it. Given an image and
/// a title, the menu bar lays them out itself: it drops a stack's spacing and frames, and sets the digits higher
/// than the mark's middle. Built once per change (a minute at most); AppKit draws it at the screen's scale.
enum MenuBarMark {
    /// The mark's ink (its "s.") on the 20 × 18 pt page of `MenuBarLogo`.
    private static let ink = CGRect(x: 1.68, y: 2.5, width: 16.64, height: 13)
    /// The ink's height in the menu bar, a step under the page's 13 pt.
    private static let markHeight: CGFloat = 11
    /// The menu bar centres the image in its 22 pt button.
    private static let height: CGFloat = 18
    private static let gap: CGFloat = 3

    static func image(time: String?) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        let text = time.map { NSAttributedString(string: $0, attributes: [.font: font]) }
        let image = draw(logo: NSImage(named: "MenuBarLogo"), text: text, capHeight: font.capHeight)
        image.isTemplate = true
        image.accessibilityDescription = time.map { "sum., \($0)" } ?? "sum."
        return image
    }

    /// AppKit may call the drawing on any thread: it touches only what it's given.
    private static func draw(logo: NSImage?, text: NSAttributedString?, capHeight: CGFloat) -> NSImage {
        let scale = markHeight / ink.height
        let markWidth = ink.width * scale
        let size = NSSize(width: ceil(markWidth + (text.map { gap + $0.size().width } ?? 0)), height: height)
        return NSImage(size: size, flipped: false) { _ in
            // The mark's foot and the digits' baseline on whole pixels, so both stay sharp at 1x and 2x.
            let pixels = abs(NSGraphicsContext.current?.cgContext.userSpaceToDeviceSpaceTransform.d ?? 2)
            func snap(_ value: CGFloat) -> CGFloat { (value * pixels).rounded() / pixels }
            if let logo {
                let foot = snap((height - markHeight) / 2)
                logo.draw(in: CGRect(x: -ink.minX * scale, y: foot - ink.minY * scale,
                                     width: logo.size.width * scale, height: logo.size.height * scale))
            }
            // Without `.usesLineFragmentOrigin` the rect's origin is the baseline.
            text?.draw(with: CGRect(x: markWidth + gap, y: snap((height - capHeight) / 2), width: size.width, height: height))
            return true
        }
    }
}

/// The menu bar popover, laid out like Focus's (Control Center style modules), plus sum.'s own day module. It wears
/// the main window's look: cards on the opaque canvas, the same type, chips and rows.
public struct MenuBarPopoverView: View {
    @Environment(\.openWindow) private var openWindow
    @State private var browsers: [BrowserRow] = []

    /// When to check browsers again: the popover opening (its window becomes key) and browsers launching or quitting.
    private let browserChanges = Publishers.Merge3(
        NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification),
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification),
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
    )

    public init() {}

    /// Committed blocking (a planned session, a locked timer, a scheduled block): only Emergency Exit ends it, and
    /// sum. can't quit. The timer itself stops any time.
    private var isLocked: Bool { FocusTimerController.shared.isLocked }

    public var body: some View {
        VStack(spacing: 8) {
            StatusModule()
            EntryModule(unconnected: browsers.filter(\.isUnconnected).map(\.name))
            TodayModule()
            if !browsers.isEmpty {
                browsersModule
            }
            footer
        }
        .padding(10)
        .frame(width: 300)
        .font(SumType.body)
        .tooltipLayer()
        .animation(.default, value: isLocked)
        // The canvas, opaque, in place of the panel's see-through material.
        .background(SumTheme.canvasBackground)
        .containerBackground(SumTheme.canvasBackground, for: .window)
        .task(id: DemoMode.shared.isActive) { await BrowserRow.load(into: $browsers) }
        .onReceive(browserChanges) { note in
            // Other apps launching or quitting don't change anything here.
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               !BrowserTabInspector.shared.isSupportedBrowser(bundleID: app.bundleIdentifier) { return }
            Task { await BrowserRow.load(into: $browsers) }
        }
    }

    private var browsersModule: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Browsers")
                .font(SumType.caption)
                .foregroundStyle(.secondary)
            ForEach(browsers) { browser in
                HStack(spacing: 6) {
                    Text(browser.name)
                    Spacer(minLength: 8)
                    Circle()
                        .fill(browser.status.color)
                        .frame(width: 6, height: 6)
                    Text(browser.status.text)
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .menuCard()
    }

    /// Plain rows on the canvas under a hairline, as a menu's last section, their words in line with the cards'.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .padding(.bottom, 4)
            // Committed blocking has Emergency Exit as its only way out.
            if isLocked {
                MenuRow(title: "Emergency Exit…") { show(EmergencyExitView.windowID) }
            }
            MenuRow(title: "Open sum.") { openMainWindow() }
            MenuRow(title: "Settings…", key: ",") { openMainWindow(on: .settings) }
            MenuRow(title: "Quit sum.", key: "q", disabled: isLocked) { NSApp.terminate(nil) }
        }
    }

    /// Brings the main window forward, or opens it when it's closed, optionally on a section.
    private func openMainWindow(on section: SumSection? = nil) {
        if let section { section == .settings ? DashboardState.shared.jumpToSettings() : DashboardState.shared.select(section) }
        let main = NSApp.windows.first {
            ($0.isVisible || $0.isMiniaturized) && $0.identifier?.rawValue.hasPrefix("main-dashboard") == true
        }
        guard let main else { return show("main-dashboard") }
        if main.isMiniaturized { main.deminiaturize(nil) }
        main.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func show(_ windowID: String) {
        openWindow(id: windowID)
        NSApp.activate()
    }
}

// MARK: - Status

/// Blocking or not, what blocks until when, and while blocking the big countdown. Committed blocking says so, with
/// where the timer stands: it can be stopped while blocking holds.
private struct StatusModule: View {
    @State private var isOpen = true

    /// When the next scheduled block starts, if there is one this week.
    private var nextScheduled: String {
        guard let next = FocusScheduling.nextStart(FocusScheduler.shared.schedules, after: .now) else { return "No session is active." }
        let day = Calendar.current.isDateInToday(next) ? "" : next.formatted(.dateTime.weekday(.abbreviated)) + " "
        return "Next block \(day)\(next.formatted(date: .omitted, time: .shortened))"
    }

    var body: some View {
        let focus = FocusTimerController.shared
        let blocking = DemoMode.shared.isActive ? true : Blocker.shared.isActive
        let locked = focus.isLocked
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: locked ? "lock.fill" : (blocking ? "hand.raised.fill" : "checkmark"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(blocking ? Color.primary : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(blocking ? SumTheme.selectedFill : SumTheme.subtleFill))
                VStack(alignment: .leading, spacing: 2) {
                    Text(locked ? "Blocking · locked" : (blocking ? "Blocking" : "Not Blocking"))
                        .font(SumType.headline)
                    Text(detail(focus))
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if blocking, let end = focus.blockingUntil {
                // Counts down every second only while the popover is open.
                SwiftUI.TimelineView(.periodic(from: end, by: isOpen ? 1 : 3600)) { context in
                    let remaining = max(0, end.timeIntervalSince(context.date).rounded())
                    Text(DurationFormatting.timer(remaining))
                        .font(SumType.display.monospacedDigit())
                        .tracking(-1.5)
                        .contentTransition(.numericText(countsDown: true))
                        .animation(SumMotion.snappy, value: Int(remaining))
                }
            }
            if locked {
                VStack(alignment: .leading, spacing: 6) {
                    Text(BlockingStatus.timerLine)
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if BlockingStatus.canTrackAgain {
                        Button("Start tracking again") { focus.trackCommitmentAgain() }
                            .buttonStyle(.borderless)
                            .font(SumType.caption.weight(.semibold))
                    }
                }
            }
        }
        .menuCard()
        .trackingOnScreen($isOpen)
    }

    /// What blocks and until when: "Planned session · until 17:00", "Timer · until you stop it", "Timer · tracking
    /// only".
    private func detail(_ focus: FocusTimerController) -> String {
        if let until = focus.lockedUntil { return "\(BlockingStatus.kind) · until \(EndTime.text(until))" }
        guard focus.isRunning else { return nextScheduled }
        if !focus.isBlocking { return "Timer · tracking only" }
        guard let end = focus.blockingUntil else { return "Timer · until you stop it" }
        return "Timer · until \(EndTime.text(end))"
    }
}

// MARK: - Today (sum.)

/// Today against yesterday by this time, what is tracked right now, and sync.
private struct TodayModule: View {
    @State private var trends: [MetricTrend] = []
    @State private var categories: [CategoryDescriptor] = []
    @State private var isOpen = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(trends) { trend in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(trend.title)
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(trend.format(trend.current))
                                .font(SumType.title.monospacedDigit())
                                .contentTransition(.numericText(value: trend.current))
                            Text(trend.changeLabel)
                                .font(SumType.caption.weight(.medium))
                                .foregroundStyle(trend.changeColor)
                                .contentTransition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .animation(SumMotion.smooth, value: trends)
            Hairline()
            trackingRow
            syncRow
        }
        .menuCard()
        .trackingOnScreen($isOpen)
        // Reloads on store changes only while the popover is open; opening it catches up.
        .task(id: isOpen ? SumStore.shared.lastMutationAt : nil) {
            if isOpen { reload() }
        }
    }

    private var trackingRow: some View {
        let demo = DemoMode.shared.isActive
        let tracker = MacActivityTracker.shared
        let away = !demo && (tracker.isIdle || tracker.isScreenLocked)
        let kind: CategoryKind = demo ? .work : (categories.first { $0.id == tracker.currentCategoryID }?.kind ?? .neutral)
        let now = demo ? "Xcode" : (tracker.currentDomain.map { "\($0) · \(tracker.currentAppName)" } ?? tracker.currentAppName)
        return HStack(spacing: 8) {
            Circle()
                .fill((!demo && tracker.isPaused) || away ? SumTheme.faint : kind.tintColor)
                .frame(width: 6, height: 6)
            Text((!demo && tracker.isPaused) ? "Tracking paused" : (away ? "Idle" : now))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button(action: tracker.togglePaused) {
                Image(systemName: (!demo && tracker.isPaused) ? "play.fill" : "pause.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .rowIcon()
            }
            .buttonStyle(.sumRow)
            .help((!demo && tracker.isPaused) ? "Resume Tracking" : "Pause Tracking")
        }
    }

    private var syncRow: some View {
        let sync = HubSyncEngine.shared
        return HStack(spacing: 8) {
            // "Synced 3 min ago" moves on once a minute, and only while the popover is open.
            SwiftUI.TimelineView(.periodic(from: .now, by: isOpen ? 60 : 3600)) { _ in
                Text(syncStatus(sync))
                    .foregroundStyle(sync.lastError == nil ? Color.secondary : SumTheme.negative)
                    .contentTransition(.opacity)
            }
            .font(SumType.caption)
            .lineLimit(1)
            .help(sync.lastError ?? sync.lastStatusMessage)
            Spacer(minLength: 8)
            Button {
                Task { await sync.syncNow() }
            } label: {
                Group {
                    if sync.isSyncing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .rowIcon()
            }
            .buttonStyle(.sumRow)
            .help("Sync Now")
        }
        .animation(SumMotion.snappy, value: sync.isSyncing)
    }

    private func syncStatus(_ sync: HubSyncEngine) -> String {
        if DemoMode.shared.isActive { return "Synced just now" }
        if sync.isSyncing { return "Syncing…" }
        if let error = sync.lastError { return error }
        if let at = sync.lastSyncedAt {
            return "Synced \(at.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))"
        }
        return sync.lastStatusMessage
    }

    /// Fetches only yesterday's and today's sessions (real or demo depending on DemoMode), not every session ever.
    private func reload() {
        let today = AnalyticsFilter.preset(.today)
        let yesterday = today.previousPeriod()
        let since = yesterday.dateInterval.start
        let wantSample = DemoMode.isEnabled
        let descriptor = FetchDescriptor<ActivitySessionModel>(
            predicate: #Predicate { $0.endDate > since && $0.isSampleData == wantSample }
        )
        let records = ((try? SumStore.shared.container.mainContext.fetch(descriptor)) ?? []).map { $0.toRecord() }
        categories = SumStore.shared.allCategoryDescriptors()
        // The first two trends are focus score and focus time; a day off without work has no score to show.
        let current = AnalyticsEngine.compute(records: records, categories: categories, filter: today, goals: FocusGoalStore.saved)
        let previous = AnalyticsEngine.compute(records: records, categories: categories, filter: yesterday, goals: FocusGoalStore.saved)
        trends = Array(AnalyticsEngine.trends(current: current, previous: previous).prefix(2).dropFirst(current.score == nil ? 1 : 0))
    }
}

// MARK: - Entry

/// The compact entry bar: type a task, Enter or play, and a timer runs (as in Toggl). While one runs: its task,
/// the time so far, and stop (locked while a timed or scheduled block blocks). The suggestions open in line.
private struct EntryModule: View {
    /// Browsers that will be closed during a block, warned of only while Block is on.
    let unconnected: [String]

    @State private var isOpen = true

    var body: some View {
        FocusEntryBar(style: .compact, unconnectedBrowsers: unconnected)
            .menuCard()
            .trackingOnScreen($isOpen)
    }
}

// MARK: - Browsers

/// A supported browser and how sum. blocks sites in it: its extension, or Apple Events access to its tabs.
private struct BrowserRow: Identifiable {
    let id: String
    let name: String
    /// nil while the browser isn't running.
    let access: BrowserAutomationState?
    /// sum.'s browser extension is connected in it.
    let hasExtension: Bool

    var isUnconnected: Bool { access != nil && access != .granted && !hasExtension }

    var status: (text: String, color: Color) {
        if hasExtension { return ("Extension", SumTheme.positive) }
        switch access {
        case nil: return ("Idle", .secondary)
        case .granted?: return ("Connected", SumTheme.positive)
        default: return ("Not Connected", SumTheme.negative)
        }
    }

    /// Shows the installed browsers at once with their last known access, then what the check (Apple Events, off
    /// the main thread) answers.
    @MainActor
    static func load(into rows: Binding<[BrowserRow]>) async {
        if DemoMode.shared.isActive {
            rows.wrappedValue = [
                BrowserRow(id: "com.apple.Safari", name: "Safari", access: .granted, hasExtension: false),
                BrowserRow(id: "company.thebrowser.Browser", name: "Arc", access: nil, hasExtension: false),
                BrowserRow(id: "com.google.Chrome", name: "Google Chrome", access: nil, hasExtension: false)
            ]
            return
        }
        let inspector = BrowserTabInspector.shared
        let bridge = BrowserBridge.shared
        let installed = inspector.installedBrowsers()
        let known = Dictionary(rows.wrappedValue.map { ($0.id, $0.access) }, uniquingKeysWith: { first, _ in first })
        rows.wrappedValue = installed.map {
            BrowserRow(id: $0.bundleID, name: $0.name, access: known[$0.bundleID] ?? nil, hasExtension: bridge.covers($0.bundleID))
        }
        var checked: [BrowserRow] = []
        for browser in installed {
            let access = await inspector.automationAccess(bundleID: browser.bundleID)
            checked.append(BrowserRow(id: browser.bundleID, name: browser.name, access: access, hasExtension: bridge.covers(browser.bundleID)))
        }
        rows.wrappedValue = checked
    }
}

// MARK: - Building blocks

/// A menu row as the app's rows are: plain, full width, washed on hover and pressed in on click, its shortcut in
/// quiet grey.
private struct MenuRow: View {
    let title: String
    var key: KeyEquivalent?
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                Spacer(minLength: 12)
                if let key {
                    Text("⌘\(String(key.character).uppercased())")
                        .foregroundStyle(SumTheme.faint)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
        }
        .buttonStyle(.sumRow)
        .disabled(disabled)
        .keyboardShortcut(key.map { KeyboardShortcut($0, modifiers: .command) })
    }
}

/// A divider between a card's parts, as between the main window's rows.
private struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(SumTheme.hairline)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

private extension View {
    /// A module on the canvas: the main window's card, its padding sized for the panel.
    func menuCard() -> some View {
        SumCard(padding: 12) { self }
    }

    /// A small icon button's label on a card's row: quiet grey, 24 pt square.
    func rowIcon() -> some View {
        font(SumType.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
    }
}
#endif
