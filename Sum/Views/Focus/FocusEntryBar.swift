#if os(macOS)
import AppKit
#endif
import SwiftUI
import SumCore

// The Toggl-style entry bar: "What are you working on?", a project, a length, Block, and play. Enter or play
// starts a timer at once; typing a new task while one runs switches task without ending the session.
// On the Mac it floats at the foot of every screen (the dock) and sits in the menu bar (compact); on iPhone
// and iPad, at the top of Focus (full). All of them edit the same draft (`FocusComposer`).

/// What's typed in the entry bar, shared by the window, the menu bar and Focus, and what Enter, play and a
/// suggestion do with it.
@MainActor
@Observable
final class FocusComposer {
    static let shared = FocusComposer()

    var text = ""
    var projectID: String?
    /// Picked by hand since the last start, so a typed task that matches an earlier one keeps it.
    var projectChosen = false
    /// The apps and sites the next entry uses for learning ("@YouTube"), or the running one's, shown as tags.
    private(set) var learning: [String] = []
    /// Picked or removed by hand since the last start: else a task done before brings back its own.
    private(set) var learningChosen = false
    /// Whether the next entry is declared off-screen work (reading, paper, whiteboard).
    private(set) var offScreen = false
    private(set) var offScreenChosen = false
    /// Learning platforms currently written as inline `@Name` tokens in `text`.
    var inlineLearning: Set<String> = []
    var length = FocusLength()
    /// "Previously tracked", rebuilt off the main thread when the field gains focus after entries changed.
    @ObservationIgnored private(set) var index = TaskSuggestionIndex.empty
    /// What "@" offers beside the projects.
    private(set) var apps = LearningAppIndex()
    /// Moves on each time `index` is rebuilt.
    private(set) var indexBuilds = 0
    @ObservationIgnored private var indexVersion: Int?
    @ObservationIgnored private var isLoadingIndex = false

    private var focus: FocusTimerController { .shared }

    private init() {}

    func refreshIndex() {
        let version = FocusEntryStore.shared.version
        guard version != indexVersion, !isLoadingIndex else { return }
        isLoadingIndex = true
        Task {
            let built = await FocusEntryStore.shared.loadSuggestionIndex()
            index = built.tasks
            apps = built.apps
            indexVersion = version
            isLoadingIndex = false
            indexBuilds &+= 1
        }
    }

    /// Enter or play: starts a timer on what's typed, or switches the running one to it. A task typed exactly as
    /// before takes the project it last had, unless one was picked by hand.
    func commit(blocksApps: Bool) {
        let withoutLearning = Self.removingAllLearningMentions(from: text, learning: shownLearning)
        let task = FocusEntry.cleanTask(Self.removingMention(from: withoutLearning))
        var project = projectID
        let previous = previous(task)
        if !projectChosen, let previous { project = previous.projectID }
        let resolvedOffScreen: Bool? = offScreenChosen
            ? offScreen
            : ((previous?.offScreen ?? false) || (FocusEntryStore.shared.project(project)?.defaultsOffScreen ?? false))
        // Nothing picked: what the task used last time. nil leaves the running entry's while it stays the same work.
        go(task: task, projectID: project, learning: learningChosen ? learning : previous?.learning, offScreen: resolvedOffScreen, blocksApps: blocksApps)
    }

    private func previous(_ task: String?) -> TaskSuggestion? {
        guard let task else { return nil }
        return index.suggestions.first { $0.task?.caseInsensitiveCompare(task) == .orderedSame }
    }

    /// Typing something other than what the timer is on.
    private var isOnOtherTask: Bool {
        let stripped = Self.removingAllLearningMentions(from: text, learning: learning)
        guard focus.isRunning, let task = FocusEntry.cleanTask(Self.removingMention(from: stripped)) else { return false }
        return focus.taskName.map { $0.caseInsensitiveCompare(task) != .orderedSame } ?? false
    }

    /// The tags to show: those picked, else the running entry's, else what the typed task used last time.
    var shownLearning: [String] {
        if learningChosen { return learning }
        if focus.isRunning, !isOnOtherTask { return focus.learning ?? [] }
        _ = indexBuilds
        let stripped = Self.removingAllLearningMentions(from: text, learning: learning)
        return previous(FocusEntry.cleanTask(Self.removingMention(from: stripped)))?.learning ?? []
    }

    /// Whether Off-screen is on for the running entry or the draft being typed.
    var shownOffScreen: Bool {
        if offScreenChosen { return offScreen }
        if focus.isRunning, !isOnOtherTask { return focus.isOffScreen }
        _ = indexBuilds
        let stripped = Self.removingAllLearningMentions(from: text, learning: learning)
        if let prev = previous(FocusEntry.cleanTask(Self.removingMention(from: stripped))), prev.offScreen { return true }
        return FocusEntryStore.shared.project(projectID)?.defaultsOffScreen ?? false
    }

    func setOffScreen(_ on: Bool) {
        offScreen = on
        offScreenChosen = true
        if focus.isRunning, !isOnOtherTask { focus.setOffScreen(on) }
    }

    /// Sets them for the running entry at once, unless another task is being typed: then for that one.
    func setLearning(_ names: [String]) {
        learning = LearningApps.clean(names) ?? []
        learningChosen = true
        if focus.isRunning, !isOnOtherTask { focus.setLearning(learning) }
    }

    func addLearning(_ name: String) { setLearning(shownLearning + [name]) }
    func removeLearning(_ name: String) {
        inlineLearning.remove(name)
        setLearning(shownLearning.filter { $0 != name })
    }

    /// Starts (or switches to) a task and project: a suggestion, an entry's play button, or Enter.
    func go(task: String?, projectID: String?, learning: [String]? = nil, offScreen: Bool? = nil, blocksApps: Bool) {
        if focus.isRunning {
            if task != nil || projectID != focus.projectID {
                focus.switchTask(to: task, projectID: projectID, learning: learning, offScreen: offScreen)
            }
        } else {
            length.start(task: task, projectID: projectID, learning: learning, offScreen: offScreen, blocksApps: blocksApps)
        }
        mirrorTimer()
    }

    /// An entry's play button: the same task and project, now.
    func continueEntry(task: String?, projectID: String?, learning: [String]?, offScreen: Bool? = nil) {
        go(task: task, projectID: projectID, learning: learning ?? [], offScreen: offScreen, blocksApps: FocusTimerController.rememberedBlocksApps)
    }

    func pickProject(_ id: String?) {
        projectID = id
        projectChosen = true
        if focus.isRunning { focus.setProject(id) }
        if !offScreenChosen, let p = FocusEntryStore.shared.project(id), p.defaultsOffScreen {
            setOffScreen(true)
        }
    }

    /// Stops the timer, always: committed blocking runs on to its end whatever the timer does.
    func stop(saving: Bool = true) {
        focus.stopSession(saveRecord: saving)
        clear()
    }

    /// Shows what the timer is on (after a start, or a change made elsewhere).
    func mirrorTimer() {
        guard focus.isRunning else { return }
        let activeLearning = focus.learning ?? []
        text = Self.withLearningMentions(focus.taskName ?? "", learning: activeLearning)
        projectID = focus.projectID
        projectChosen = false
        learning = activeLearning
        learningChosen = false
        offScreen = focus.isOffScreen
        offScreenChosen = false
        inlineLearning = Set(activeLearning)
    }

    /// Ensures every learning platform in `learning` appears as an `@Name` token in `text`.
    static func withLearningMentions(_ text: String, learning: [String]) -> String {
        guard !learning.isEmpty else { return text }
        var result = text
        for name in learning where learningMentionRanges(in: result, learning: [name]).isEmpty {
            if !result.isEmpty, result.last?.isWhitespace == false { result += " " }
            result += "@\(name)"
        }
        return result
    }

    func clear() {
        text = ""
        projectID = nil
        projectChosen = false
        learning = []
        learningChosen = false
        offScreen = false
        offScreenChosen = false
        inlineLearning = []
    }

    // MARK: - "@" for an app or a project

    /// The app or project being typed after an "@" (at the start or after a space), to the end of the text.
    static func mention(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        if at > text.startIndex, !text[text.index(before: at)].isWhitespace { return nil }
        return String(text[text.index(after: at)...])
    }

    /// Like `mention(in:)`, but returns `nil` when the trailing `@Name` is already a completed learning mention.
    static func activeMention(in text: String, learning: [String]) -> String? {
        guard let query = mention(in: text) else { return nil }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, learning.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return nil
        }
        return query
    }

    static func removingMention(from text: String) -> String {
        guard mention(in: text) != nil, let at = text.lastIndex(of: "@") else { return text }
        return String(text[..<at])
    }

    /// Ranges of `@App` tokens in `text` that match an active learning platform name (case-insensitive,
    /// starting at index 0 or after whitespace, ending at end of string or before whitespace).
    static func learningMentionRanges(in text: String, learning: [String]) -> [Range<String.Index>] {
        guard !learning.isEmpty, text.contains("@") else { return [] }
        let sorted = learning.sorted { $0.count > $1.count }
        var ranges: [Range<String.Index>] = []
        var cursor = text.startIndex
        while let at = text[cursor...].firstIndex(of: "@") {
            let atBoundary = at == text.startIndex || text[text.index(before: at)].isWhitespace
            if atBoundary {
                let afterAt = text.index(after: at)
                var matchedEnd: String.Index?
                for name in sorted {
                    if text[afterAt...].lowercased().hasPrefix(name.lowercased()),
                       let end = text.index(afterAt, offsetBy: name.count, limitedBy: text.endIndex),
                       end == text.endIndex || text[end].isWhitespace {
                        matchedEnd = end
                        break
                    }
                }
                if let matchedEnd {
                    ranges.append(at..<matchedEnd)
                    cursor = matchedEnd
                    continue
                }
            }
            cursor = text.index(after: at)
        }
        return ranges
    }

    /// `text` with active `@App` learning mentions styled in blue.
    static func attributedText(_ text: String, learning: [String], baseColor: Color = .primary) -> AttributedString {
        var result = AttributedString(text)
        result.foregroundColor = baseColor
        for range in learningMentionRanges(in: text, learning: learning) {
            if let attrRange = Range(range, in: result) {
                result[attrRange].foregroundColor = .blue
            }
        }
        return result
    }

    /// Removes a specific `@App` token from `text` (used when removing a learning pill via ×).
    static func removingLearningMention(_ name: String, from text: String) -> String {
        let ranges = learningMentionRanges(in: text, learning: [name])
        guard !ranges.isEmpty else { return text }
        var result = text
        for range in ranges.reversed() {
            var end = range.upperBound
            if end < result.endIndex, result[end].isWhitespace {
                end = result.index(after: end)
            }
            result.removeSubrange(range.lowerBound..<end)
        }
        return result
    }

    /// Removes all active `@App` learning tokens from `text` (used when saving a task name).
    static func removingAllLearningMentions(from text: String, learning: [String]) -> String {
        let ranges = learningMentionRanges(in: text, learning: learning)
        guard !ranges.isEmpty else { return text }
        var result = text
        for range in ranges.reversed() {
            var end = range.upperBound
            if end < result.endIndex, result[end].isWhitespace {
                end = result.index(after: end)
            }
            result.removeSubrange(range.lowerBound..<end)
        }
        return result
    }

    /// Replaces the trailing `@...` mention in `text` with `@name ` and marks it as inline learning.
    func insertLearningMention(_ name: String) {
        let base = Self.removingMention(from: text)
        text = "\(base)@\(name) "
        inlineLearning.insert(name)
        addLearning(name)
    }

    /// Drops any inline learning platform whose `@Name` token is no longer intact in `text`.
    func syncInlineLearning() {
        let removed = inlineLearning.filter { Self.learningMentionRanges(in: text, learning: [$0]).isEmpty }
        guard !removed.isEmpty else { return }
        for name in removed {
            removeLearning(name)
        }
    }
}

// MARK: - The bar

struct FocusEntryBar: View {
    enum Style {
        /// Focus on iPhone and iPad: a card, the dropdown floating over what follows.
        case full
        /// The menu bar: two rows, the dropdown in line.
        case compact
        /// The Mac window's foot: one row in a tray, icon chips, the dropdown (opening upwards) and tips in a panel
        /// over the window.
        case dock
    }

    let style: Style
    /// Browsers sum. can't see into, closed during a block (menu bar only).
    var unconnectedBrowsers: [String] = []
    /// Log a past activity: a small "+" beside play (dock only).
    var onLog: (@MainActor () -> Void)?

    @State private var composer = FocusComposer.shared
    @AppStorage(FocusTimerController.blocksAppsKey) private var blocksApps = true
    @FocusState private var fieldFocused: Bool
    /// The field has focus, kept a moment after it goes so a click on a suggestion still lands.
    @State private var isEditing = false
    /// Typed since the field gained focus: matching suggestions show only then (an empty field lists recent ones).
    @State private var edited = false
    @State private var dismissed = false
    @State private var highlighted: Int?
    /// What the dropdown offers for the text as it is: worked out once per change, not on every redraw.
    @State private var items: [DropdownItem] = []
    /// The project list, length or start time being edited: a popover in the full bar and the dock, in line in
    /// the compact one (a popover would take the menu bar panel's focus).
    @State private var panel: Panel?
    /// The dock's field width, for its dropdown.
    @State private var fieldWidth: CGFloat = 0
    #if os(macOS)
    @State private var hasAutoFocused = false
    @State private var clickOutsideMonitor: Any?
    #endif
    @Environment(\.onScreen) private var onScreen
    private var isOnScreen: Bool { onScreen.isVisible }
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    /// Emergency Exit on iPhone and iPad: a sheet (the Mac opens its window).
    @State private var showsExit = false
    /// The lock badge's details.
    @State private var showsBlocking = false

    private var focus: FocusTimerController { .shared }
    private var store: FocusEntryStore { .shared }

    var body: some View {
        Group {
            switch style {
            case .full: fullBar
            case .compact: compactBar
            case .dock: dockBar
            }
        }
        .onAppear {
            if !fieldFocused { composer.mirrorTimer() }
            #if os(macOS)
            if style == .dock, !hasAutoFocused {
                hasAutoFocused = true
                Task { @MainActor in
                    // Wait a tick so the window finishes becoming key before claiming initial focus.
                    try? await Task.sleep(for: .milliseconds(50))
                    fieldFocused = true
                }
            }
            #endif
        }
        #if os(macOS)
        .onDisappear {
            removeClickOutsideMonitor()
        }
        #endif
        .onChange(of: focus.entry) {
            // Also while the field has focus but nothing was typed: a timer started on another device shows here.
            if !fieldFocused || !edited { composer.mirrorTimer() }
        }
        #if os(iOS)
        .sheet(isPresented: $showsExit) { EmergencyExitView().presentationDetents([.large]) }
        #endif
        .onChange(of: focus.isRunning) { wasRunning, running in
            if wasRunning && !running { composer.clear() }
            if panel == .start || panel == .length { panel = nil }
        }
        .onChange(of: fieldFocused) { _, focused in
            if focused {
                isEditing = true
                edited = false
                dismissed = false
                highlighted = nil
                composer.refreshIndex()
                #if os(macOS)
                installClickOutsideMonitor()
                #endif
            } else {
                #if os(macOS)
                removeClickOutsideMonitor()
                #endif
                Task {
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !fieldFocused else { return }
                    isEditing = false
                    // Leaving the field without Enter while a timer runs keeps the running task.
                    if focus.isRunning { composer.mirrorTimer() }
                }
            }
        }
        .onChange(of: composer.text) {
            guard fieldFocused else { return }
            composer.syncInlineLearning()
            edited = true
            dismissed = false
            highlighted = nil
            updateItems()
            pickTypedApp()
        }
        .onChange(of: isEditing) { updateItems() }
        // The index arrives a moment after the field gains focus; projects can change while typing "@".
        .onChange(of: composer.indexBuilds) { updateItems() }
        .onChange(of: store.projectsVersion) { updateItems() }
        #if os(iOS)
        .sensoryFeedback(trigger: focus.isRunning) { _, running in running ? .start : .stop }
        #endif
    }

    #if os(macOS)
    /// Drops focus whenever the user clicks anywhere in the window outside the text field itself.
    /// Clicks in the floating suggestions panel (a separate window) are left alone so selections still land.
    private func installClickOutsideMonitor() {
        guard clickOutsideMonitor == nil else { return }
        clickOutsideMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            guard let window = event.window,
                  let textView = window.firstResponder as? NSTextView else { return event }
            let hostView = (textView.delegate as? NSView) ?? textView
            let fieldRect = hostView.convert(hostView.bounds, to: nil)
            if !fieldRect.contains(event.locationInWindow) {
                window.makeFirstResponder(nil)
                fieldFocused = false
            }
            return event
        }
    }

    private func removeClickOutsideMonitor() {
        if let monitor = clickOutsideMonitor {
            NSEvent.removeMonitor(monitor)
            clickOutsideMonitor = nil
        }
    }
    #endif

    private enum Panel: Hashable {
        case projects
        case length
        case start
    }

    private func toggle(_ panel: Panel) {
        withAnimation(SumMotion.snappy) { self.panel = self.panel == panel ? nil : panel }
    }

    /// Shown as a popover in the full bar and the dock, in line in the compact one.
    private func popover(_ panel: Panel) -> Binding<Bool> {
        Binding {
            style != .compact && self.panel == panel
        } set: { shown in
            if !shown, self.panel == panel { self.panel = nil }
        }
    }

    @ViewBuilder
    private func panelContent(_ panel: Panel, width: CGFloat?) -> some View {
        switch panel {
        case .projects:
            ProjectPicker(selected: currentProjectID, width: width) { id in
                composer.pickProject(id)
                self.panel = nil
            }
        case .length:
            FocusLengthPicker(length: $composer.length, blocks: blocksApps, isOnScreen: isOnScreen)
                .padding(style == .compact ? 0 : 14)
                .frame(width: width)
        case .start:
            EntryStartEditor(width: width)
        }
    }

    // MARK: Layouts

    private var fullBar: some View {
        SumCard(padding: 14) {
            // As in Toggl: the field, timer and button on top, the project and the rest under the field.
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    field
                    timer
                    buttons
                }
                HStack(spacing: 6) {
                    chips
                    Spacer(minLength: 0)
                }
                status
                progress
            }
        }
        // Over the card, so the dropdown floats above the cards below instead of being covered by them.
        .overlayPreferenceValue(FieldAnchorKey.self) { anchor in
            GeometryReader { geo in
                if let anchor, showsDropdown {
                    let frame = geo[anchor]
                    dropdown
                        .frame(width: max(frame.width, 320), alignment: .leading)
                        .offset(x: frame.minX, y: frame.maxY + 6)
                        .transition(.opacity.combined(with: .offset(y: -4)))
                }
            }
        }
        .animation(SumMotion.snappy, value: showsDropdown)
        .animation(SumMotion.smooth, value: focus.isRunning)
    }

    private var compactBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                field
                if focus.isRunning { timer }
                buttons
            }
            if showsDropdown {
                dropdown
                    .transition(.opacity)
            }
            FlowLayout(spacing: 4, lineSpacing: 6) {
                chips
            }
            if let panel, panel != .length || !focus.isRunning, panel != .start || focus.isRunning {
                panelContent(panel, width: nil)
                    .padding(10)
                    .background(SumTheme.cardBackground, in: RoundedRectangle.sum(SumTheme.compactRadius + 2))
                    // Edged like the suggestions, so it reads as its own box on the menu bar's card.
                    .overlay(RoundedRectangle.sum(SumTheme.compactRadius + 2).strokeBorder(SumTheme.edge, lineWidth: 1))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            status
            if !focus.isRunning && blocksApps {
                ForEach(unconnectedBrowsers, id: \.self) { name in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("sum. can't see sites in \(name), so it will be closed during a block. Allow Automation access or add the extension.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(SumType.caption)
                    .foregroundStyle(SumTheme.negative)
                }
            }
        }
        .animation(SumMotion.snappy, value: showsDropdown)
        .animation(SumMotion.snappy, value: focus.isRunning)
        .animation(SumMotion.snappy, value: panel)
    }

    /// As Toggl's timer bar: the field takes what's left, the project, length and Block beside it, then the time,
    /// play and "+". One row in a card-level tray, lifted off the canvas it floats over.
    /// The dock's height; the back arrow beside it (on pages that have one) matches it.
    static let dockHeight: CGFloat = 40
    static let dockRadius: CGFloat = SumTheme.compactRadius + 3

    private var dockBar: some View {
        let shape = RoundedRectangle.sum(Self.dockRadius)
        let dropdownOpen = showsDropdown
        return HStack(spacing: 8) {
            field
                .frame(height: Self.dockHeight)
                .background {
                    ElevatedSurface(fill: SumTheme.floatingBackground, radius: Self.dockRadius, elevation: .low)
                }
                .overlay(shape.strokeBorder(SumTheme.inputBorder, lineWidth: 1))
                .overlay(shape.strokeBorder(Color.primary.opacity(fieldFocused ? 0.16 : 0), lineWidth: 1))
                .onGeometryChange(for: CGFloat?.self) { dropdownOpen ? $0.size.width.rounded() : nil } action: {
                    if let width = $0 { fieldWidth = width }
                }
                #if os(macOS)
                // The dropdown floats in a panel over the window, opening upwards from the foot, flush with the field.
                .overlayPanel(showsDropdown ? AnyView(dropdown.frame(width: max(fieldWidth, 320))) : nil) { anchor, _, _ in
                    CGPoint(x: anchor.minX, y: anchor.maxY + 8)
                }
                #endif
            #if os(iOS)
            if !focus.isRunning, let due = dueOccurrence {
                startPlannedButton(due)
            }
            #endif
            if focus.isLocked {
                lockBadge
            }
            HStack(spacing: 6) {
                chips
            }
            timer
            HStack(spacing: 6) {
                buttons
            }
        }
        .frame(height: Self.dockHeight)
        #if os(macOS)
        .tooltipPanelLayer()
        #endif
        .animation(SumMotion.snappy, value: fieldFocused)
        .animation(SumMotion.snappy, value: focus.isRunning)
    }

    // MARK: The field

    private var field: some View {
        let hasInlineLearning = !FocusComposer.learningMentionRanges(in: composer.text, learning: composer.shownLearning).isEmpty
        return TextField("What are you working on?", text: $composer.text)
            .textFieldStyle(.plain)
            .font(style == .full ? SumType.headline : SumType.body)
            .foregroundStyle(hasInlineLearning ? Color.clear : Color.primary)
            .focused($fieldFocused)
            .autocorrectionDisabled()
            #if os(iOS)
            .submitLabel(focus.isRunning ? .done : .go)
            #endif
            .onSubmit(submit)
            .onKeyPress(.downArrow) { moveHighlight(1) }
            .onKeyPress(.upArrow) { moveHighlight(-1) }
            .onKeyPress(.escape) { escape() }
            .onKeyPress(.tab) { complete() }
            .overlay(alignment: .leading) {
                if hasInlineLearning {
                    Text(FocusComposer.attributedText(composer.text, learning: composer.shownLearning))
                        .font(style == .full ? SumType.headline : SumType.body)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .leading) { prediction }
            .padding(.horizontal, style == .dock ? 10 : 12)
            .padding(.vertical, style == .full ? 10 : (style == .dock ? 6 : 7))
            // The dock's tray is the field's surface, and shows its focus.
            .background(style == .dock ? Color.clear : SumTheme.subtleFill, in: RoundedRectangle.sum(SumTheme.compactRadius))
            .overlay(
                RoundedRectangle.sum(SumTheme.compactRadius)
                    .strokeBorder(Color.primary.opacity(fieldFocused && style != .dock ? 0.16 : 0), lineWidth: 1)
            )
            .frame(minWidth: style == .full ? 200 : 120, maxWidth: .infinity)
            .anchorPreference(key: FieldAnchorKey.self, value: .bounds) { $0 }
            .accessibilityHint("Enter starts a timer. Type @ to pick an app used for learning, or a project.")
    }

    // MARK: Suggestions and "@" projects

    private enum DropdownItem: Hashable {
        case suggestion(TaskSuggestionMatch)
        case app(String)
        case project(ProjectDescriptor)
        case create(String)

        /// The heading it goes under.
        var group: String {
            switch self {
            case .suggestion: return "Previously tracked"
            case .app: return "Use for learning"
            case .project, .create: return "Projects"
            }
        }
    }

    private var mentionQuery: String? {
        FocusComposer.activeMention(in: composer.text, learning: composer.shownLearning)
    }

    private func updateItems() {
        let next = matchingItems()
        if next != items { items = next }
        if let index = highlighted, !items.indices.contains(index) { highlighted = nil }
    }

    private func matchingItems() -> [DropdownItem] {
        guard isEditing else { return [] }
        if let query = mentionQuery {
            let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
            var items = store.activeProjects
                .filter { project in words.allSatisfy { project.name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }
                .prefix(8)
                .map(DropdownItem.project)
            if let name = ProjectDescriptor.cleanName(query),
               !store.activeProjects.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                items.append(.create(name))
            }
            let apps = composer.apps.matches(query, excluding: composer.shownLearning, limit: 4)
            // Apps first, unless only a project begins with what's typed.
            let appsFirst = query.isEmpty || apps.first.map { LearningAppIndex.begins($0, with: query) } == true
            return appsFirst ? apps.map(DropdownItem.app) + items : items + apps.map(DropdownItem.app)
        }
        guard edited, FocusEntry.cleanTask(composer.text) != nil else { return [] }
        return composer.index.matches(composer.text, projectNames: store.projectNames, limit: 8).map(DropdownItem.suggestion)
    }

    private var showsDropdown: Bool {
        isEditing && !dismissed && (edited || mentionQuery != nil) && !items.isEmpty
    }

    private var dropdown: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                if index == 0 || items[index - 1].group != item.group {
                    Text(item.group)
                        .font(SumType.micro)
                        .tracking(0.8)
                        .textCase(.uppercase)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.top, index == 0 ? 4 : 8)
                        .padding(.bottom, 3)
                }
                Button {
                    pick(item)
                } label: {
                    dropdownRow(item)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(highlighted == index ? SumTheme.selectedFill : .clear, in: RoundedRectangle.sum(SumTheme.innerRadius(outer: 12, inset: 6)))
                        .contentShape(RoundedRectangle.sum(SumTheme.innerRadius(outer: 12, inset: 6)))
                }
                .buttonStyle(.sumPress)
                .onHover { if $0 { highlighted = index } }
            }
        }
        .padding(6)
        .background {
            // On the shape only, so the suggestions' words get no halo.
            if style == .compact {
                RoundedRectangle.sum(12).fill(SumTheme.cardBackground)
            } else {
                ElevatedSurface(fill: SumTheme.floatingBackground, radius: 12, elevation: .high)
            }
        }
        .overlay(RoundedRectangle.sum(12).strokeBorder(SumTheme.edge, lineWidth: 1))
    }

    @ViewBuilder
    private func dropdownRow(_ item: DropdownItem) -> some View {
        switch item {
        case .suggestion(let match):
            let project = store.project(match.suggestion.projectID)
            HStack(spacing: 6) {
                if let task = match.suggestion.task {
                    Self.highlighted(task, match.taskHighlights)
                        .foregroundStyle(Color.primary)
                } else {
                    Text("No description").foregroundStyle(.secondary)
                }
                if let project {
                    ProjectDot(colorHex: project.colorHex, size: 6)
                    Self.highlighted(project.name, match.projectHighlights)
                        .foregroundStyle(Color(hex: project.colorHex))
                }
            }
            .font(SumType.body)
            .lineLimit(1)
        case .app(let name):
            HStack(spacing: 8) {
                Image(systemName: "book.fill")
                    .font(SumType.caption)
                    .foregroundStyle(CategoryKind.learning.tintColor)
                Text(name)
                Text("counts as Learning")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
            }
            .font(SumType.body)
            .lineLimit(1)
        case .project(let project):
            HStack(spacing: 8) {
                ProjectDot(colorHex: project.colorHex)
                Text(project.name)
            }
            .font(SumType.body)
            .lineLimit(1)
        case .create(let name):
            HStack(spacing: 8) {
                Image(systemName: "plus").font(SumType.caption.weight(.semibold))
                Text("Create project “\(name)”")
            }
            .font(SumType.body)
            .lineLimit(1)
        }
    }

    /// The matched characters in bold on a soft wash, as Toggl marks them.
    private static func highlighted(_ text: String, _ ranges: [Range<Int>]) -> Text {
        let characters = Array(text)
        var result = AttributedString()
        var cursor = 0
        for range in ranges where range.lowerBound >= cursor && range.upperBound <= characters.count {
            if range.lowerBound > cursor { result += AttributedString(String(characters[cursor..<range.lowerBound])) }
            var hit = AttributedString(String(characters[range]))
            hit.font = SumType.body.weight(.bold)
            hit.backgroundColor = SumTheme.selectedFill
            result += hit
            cursor = range.upperBound
        }
        if cursor < characters.count { result += AttributedString(String(characters[cursor...])) }
        return Text(result)
    }

    // MARK: Keys

    private func submit() {
        updateItems()
        if showsDropdown, let index = highlighted, items.indices.contains(index) {
            pick(items[index])
        } else if mentionQuery != nil {
            if let first = items.first { pick(first) }
        } else {
            composer.commit(blocksApps: blocksApps)
            finishEditing()
        }
    }

    private func moveHighlight(_ step: Int) -> KeyPress.Result {
        let count = items.count
        guard showsDropdown, count > 0 else { return .ignored }
        highlighted = min(count - 1, max(0, (highlighted ?? -1) + step))
        return .handled
    }

    /// The item Tab takes: the one picked with the arrows, else the first that isn't a new project.
    private var completed: DropdownItem? {
        guard mentionQuery != nil, showsDropdown else { return nil }
        if let highlighted, items.indices.contains(highlighted) { return items[highlighted] }
        return items.first { if case .create = $0 { false } else { true } }
    }

    private func complete() -> KeyPress.Result {
        guard let completed else { return .ignored }
        pick(completed)
        return .handled
    }

    /// The rest of the name Tab would complete, in grey after the cursor.
    @ViewBuilder
    private var prediction: some View {
        if let query = mentionQuery, let rest = completed.flatMap({ item -> String? in
            switch item {
            case .app(let name): return LearningAppIndex.completion(of: name, typed: query)
            case .project(let project): return LearningAppIndex.completion(of: project.name, typed: query)
            case .suggestion, .create: return nil
            }
        }) {
            // Only while the text fits: past that the field scrolls.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    Text(composer.text).hidden()
                    Text(rest).foregroundStyle(SumTheme.faint)
                }
                .font(style == .full ? SumType.headline : SumType.body)
                .lineLimit(1)
                .fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// "@youtube " typed out in full: the space makes it a tag, unless a project begins the same.
    private func pickTypedApp() {
        guard let query = mentionQuery, query.last?.isWhitespace == true else { return }
        let name = query.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !store.activeProjects.contains(where: { LearningAppIndex.begins($0.name, with: name) }),
              let app = composer.apps.names.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
        pick(.app(app))
    }

    private func escape() -> KeyPress.Result {
        if showsDropdown {
            dismissed = true
            return .handled
        }
        if focus.isRunning { composer.mirrorTimer() }
        fieldFocused = false
        return .handled
    }

    private func pick(_ item: DropdownItem) {
        switch item {
        case .suggestion(let match):
            composer.go(task: match.suggestion.task, projectID: match.suggestion.projectID,
                        learning: composer.learningChosen ? composer.learning : (match.suggestion.learning ?? []),
                        offScreen: composer.offScreenChosen ? composer.offScreen : match.suggestion.offScreen,
                        blocksApps: blocksApps)
            finishEditing()
        case .app(let name):
            composer.insertLearningMention(name)
            dismissed = true
            highlighted = nil
        case .project(let project):
            chooseFromMention(project.id)
        case .create(let name):
            chooseFromMention(store.createProject(named: name)?.id)
        }
    }

    /// "@project" picked: the project is set and the "@…" leaves the text.
    private func chooseFromMention(_ id: String?) {
        dropMention()
        composer.pickProject(id)
    }

    private func dropMention() {
        composer.text = FocusComposer.removingMention(from: composer.text)
        while composer.text.last?.isWhitespace == true { composer.text.removeLast() }
        if !composer.text.isEmpty { composer.text += " " }
        dismissed = true
        highlighted = nil
    }

    private func finishEditing() {
        edited = false
        highlighted = nil
        fieldFocused = false
    }

    // MARK: Chips

    @ViewBuilder
    private var chips: some View {
        let tags = composer.shownLearning
        ForEach(tags, id: \.self) { name in
            LearningTag(name: name, short: tags.count > 1 || style == .compact, compact: style == .compact, flat: isDock,
                        isStillBlocked: focus.isBlocking && LearningApps.key(name).map { !focus.openApps.contains($0) } == true) {
                withAnimation(SumMotion.snappy) {
                    composer.text = FocusComposer.removingLearningMention(name, from: composer.text)
                    composer.removeLearning(name)
                }
            }
        }
        projectChip
        lengthChip
        offScreenChip
        blockChip
    }

    private var offScreenChip: some View {
        let on = composer.shownOffScreen
        return Button {
            withAnimation(SumMotion.snappy) { composer.setOffScreen(!on) }
        } label: {
            ChipLabel(selected: on, compact: style == .compact, flat: isDock, iconOnly: isDock) {
                Image(systemName: on ? "book.closed.fill" : "book.closed")
                    .foregroundStyle(on ? CategoryKind.learning.tintColor : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                if !isDock { Text("Off-screen") }
            }
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .fixedSize()
        }
        .buttonStyle(chipStyle)
        .hoverTip { Text(on ? "Off-screen work on: counts screen-less time (reading, paper, whiteboard)" : "Off-screen work off: expects screen activity on your devices") }
        .accessibilityLabel("Off-screen work")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(on ? .isSelected : [])
        .animation(SumMotion.snappy, value: on)
    }

    private var currentProjectID: String? { focus.isRunning ? focus.projectID : composer.projectID }

    /// Full-height buttons beside the dock's input field, icon alone where a word would only repeat it.
    private var isDock: Bool { style == .dock }
    private var chipStyle: SumPressStyle { .sumPress }

    private var projectChip: some View {
        let project = store.project(currentProjectID)
        return Button {
            toggle(.projects)
        } label: {
            ChipLabel(selected: project != nil, compact: style == .compact, flat: isDock, iconOnly: isDock && project == nil) {
                if let project {
                    ProjectDot(colorHex: project.colorHex)
                    // Full: up to 180 pt. Header: up to 120. Compact: whatever the other chips leave.
                    Text(project.name)
                        .foregroundStyle(Color(hex: project.colorHex))
                        .lineLimit(1)
                        .frame(maxWidth: style == .full ? 180 : (isDock ? 120 : nil), alignment: .leading)
                        .fixedSize(horizontal: style != .compact, vertical: false)
                } else {
                    Image(systemName: "folder")
                    if !isDock {
                        Text("Project")
                            .fixedSize()
                    }
                }
            }
            // In the dock the field gives way first.
            .fixedSize(horizontal: isDock, vertical: false)
        }
        .buttonStyle(chipStyle)
        .tip("Project", when: isDock && project == nil)
        .accessibilityLabel(project.map { "Project, \($0.name)" } ?? "Project, none")
        .popover(isPresented: popover(.projects), arrowEdge: .bottom) {
            panelContent(.projects, width: 280)
                .presentationCompactAdaptation(.popover)
        }
    }

    @ViewBuilder
    private var lengthChip: some View {
        if focus.isRunning {
            let iconOnly = isDock && focus.endDate == nil
            ChipLabel(selected: false, compact: style == .compact, flat: isDock, iconOnly: iconOnly) {
                Image(systemName: focus.endDate == nil ? "infinity" : "clock")
                if !iconOnly { Text(runningLengthLabel) }
            }
            .foregroundStyle(.secondary)
            .fixedSize()
            .tip(runningLengthLabel, when: iconOnly)
            .accessibilityLabel("Length, \(runningLengthLabel)")
        } else {
            let iconOnly = isDock && composer.length.isOpenEnded()
            Button {
                toggle(.length)
            } label: {
                ChipLabel(selected: !composer.length.isOpenEnded(), compact: style == .compact, flat: isDock, iconOnly: iconOnly) {
                    // A set length with Block on is a commitment: blocking locks until it ends.
                    Image(systemName: composer.length.isOpenEnded() ? "infinity" : (blocksApps ? "lock" : "clock"))
                    if !iconOnly { Text(composer.length.label()) }
                }
                .fixedSize()
            }
            .buttonStyle(chipStyle)
            .tip(lengthTip, when: iconOnly)
            .accessibilityLabel("Length, \(composer.length.label())")
            .popover(isPresented: popover(.length), arrowEdge: .bottom) {
                panelContent(.length, width: 320)
                    .presentationCompactAdaptation(.popover)
            }
        }
    }

    private var runningLengthLabel: String {
        guard let end = focus.endDate else { return "No end" }
        return "Until \(end.formatted(date: .omitted, time: .shortened))"
    }

    /// On or off for the timer (and remembered), chosen before it starts. Shows on while committed blocking holds,
    /// which this can't turn off.
    private var blockChip: some View {
        let running = focus.isRunning
        let on = focus.isLocked || (running ? focus.isBlocking : blocksApps)
        // Chosen before starting: a running entry keeps its blocking, on or off, until it ends; committed blocking
        // can't be turned off here at all.
        let held = running || focus.isLocked
        return Button {
            guard !held else { return }
            blocksApps.toggle()
        } label: {
            ChipLabel(selected: on, compact: style == .compact, flat: isDock, iconOnly: isDock) {
                Image(systemName: on ? "hand.raised.fill" : "hand.raised.slash")
                    .contentTransition(.symbolEffect(.replace))
                if !isDock { Text("Block") }
            }
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .opacity(held ? 0.55 : 1)
            .fixedSize()
        }
        .buttonStyle(held ? .sumPress : chipStyle)
        .hoverTip { Text(blockTip(on: on, held: held)) }
        .accessibilityLabel("Block apps and sites")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityHint(held ? blockTip(on: on, held: held) : "")
        .accessibilityAddTraits(on ? .isSelected : [])
        .animation(SumMotion.snappy, value: on)
    }

    private func blockTip(on: Bool, held: Bool) -> String {
        if let until = focus.lockedUntil {
            return "Blocking is committed until \(EndTime.text(until)): only Emergency Exit ends it sooner"
        }
        if held { return on ? "Blocking stays on until this entry ends" : "Blocking stays off until this entry ends" }
        #if os(macOS)
        return on ? "Blocking on: your block list is blocked while the timer runs" : "Blocking off: the timer only tracks time"
        #else
        return on ? "Blocking on: Is sum. Focus On is true while the timer runs" : "Blocking off: the timer only tracks time"
        #endif
    }

    // MARK: Timer and buttons

    /// Counts down to the running entry's deadline, or up from its start when it has none, once a second and only
    /// while on screen. Click to edit the start.
    private var timer: some View {
        let start = focus.isRunning ? focus.entryStart : nil
        let deadline = focus.entryDeadline
        return Button {
            toggle(.start)
        } label: {
            Group {
                // Only the time redraws, and only while an entry runs and the window can be seen: idle, it's text.
                if let start, isOnScreen {
                    SwiftUI.TimelineView(.periodic(from: deadline ?? start, by: 1)) { context in
                        clockText(Self.shownSeconds(from: start, to: deadline, at: context.date), running: true)
                    }
                } else {
                    clockText(start.map { Self.shownSeconds(from: $0, to: deadline, at: Date()) } ?? 0, running: start != nil)
                }
            }
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
        }
        .buttonStyle(.sumRow)
        .disabled(start == nil)
        .tip(statusText ?? "", when: isDock && start != nil && statusText != nil)
        .accessibilityLabel(deadline == nil ? "Elapsed time" : "Time left")
        .accessibilityHint(start == nil ? "" : "Edit when this entry started")
        .popover(isPresented: popover(.start), arrowEdge: .bottom) {
            panelContent(.start, width: 240)
                .presentationCompactAdaptation(.popover)
        }
    }

    private func clockText(_ seconds: TimeInterval, running: Bool) -> some View {
        Text(Self.clock(seconds))
            .font(style == .full ? SumType.title.weight(.medium) : (isDock ? SumType.numeric : SumType.headline))
            .monospacedDigit()
            .foregroundStyle(running ? Color.primary : Color.secondary.opacity(0.6))
    }

    @ViewBuilder
    private var buttons: some View {
        let running = focus.isRunning
        let dockShape = RoundedRectangle.sum(Self.dockRadius)
        if style != .compact && running {
            Button {
                withAnimation(SumMotion.smooth) { composer.stop(saving: false) }
            } label: {
                Image(systemName: "trash")
                    .font(isDock ? SumType.body : SumType.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: isDock ? Self.dockHeight : 26, height: isDock ? Self.dockHeight : 26)
                    .background {
                        if isDock {
                            ElevatedSurface(fill: SumTheme.floatingBackground, radius: Self.dockRadius, elevation: .low)
                        }
                    }
                    .overlay {
                        if isDock { dockShape.strokeBorder(SumTheme.inputBorder, lineWidth: 1) }
                    }
                    .contentShape(isDock ? AnyShape(dockShape) : AnyShape(Circle()))
            }
            .buttonStyle(isDock ? .sumPress : .sumRow)
            .hoverTip { Text("Discard this entry") }
            .accessibilityLabel("Discard this entry")
        }
        let size: CGFloat = style == .full ? 38 : (isDock ? Self.dockHeight : 32)
        Button {
            if running {
                if focus.checkStaleTimer(force: true) == nil {
                    withAnimation(SumMotion.smooth) { composer.stop() }
                }
            } else {
                withAnimation(SumMotion.smooth) { composer.commit(blocksApps: blocksApps) }
                finishEditing()
            }
        } label: {
            Image(systemName: running ? "stop.fill" : "play.fill")
                .font(.system(size: isDock ? 13 : size * 0.36, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background {
                    if isDock {
                        ElevatedSurface(fill: running ? SumTheme.negative : Color.accentColor, radius: Self.dockRadius, elevation: .low)
                    } else {
                        Circle().fill(running ? SumTheme.negative : Color.accentColor)
                    }
                }
                .contentShape(isDock ? AnyShape(dockShape) : AnyShape(Circle()))
        }
        .buttonStyle(.sumPress)
        .hoverTip { Text(mainButtonTip(running: running)) }
        .accessibilityLabel(running ? "Stop" : "Start")
        .accessibilityHint(focus.isLocked ? mainButtonTip(running: running) : "")
        if isDock, let onLog {
            Button(action: onLog) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: Self.dockHeight, height: Self.dockHeight)
                    .background {
                        ElevatedSurface(fill: SumTheme.floatingBackground, radius: Self.dockRadius, elevation: .low)
                    }
                    .overlay(dockShape.strokeBorder(SumTheme.inputBorder, lineWidth: 1))
                    .contentShape(dockShape)
            }
            .buttonStyle(.sumPress)
            .hoverTip { Text("Log a past activity") }
            .accessibilityLabel("Log activity")
        }
    }

    #if os(iOS)
    /// A planned session due now that nothing runs (no Mac was awake to start it). Macs start them on their own;
    /// here it starts only when asked, so its entry says you were there.
    private var dueOccurrence: PlannedOccurrence? {
        guard let due = PlannedScheduling.active(PlannedSessionStore.shared.sessions, at: Date()),
              !SharedTimerSync.shared.exitedOccurrences.contains(due.id) else { return nil }
        return due
    }

    private func startPlannedButton(_ due: PlannedOccurrence) -> some View {
        Button {
            withAnimation(SumMotion.smooth) {
                focus.runPlanned(
                    occurrenceID: due.id,
                    entryID: due.entryID,
                    until: due.end,
                    task: due.session.taskName,
                    projectID: due.session.projectID,
                    learning: due.session.learning,
                    blocksApps: due.session.blocksApps
                )
            }
        } label: {
            Label("Start \(due.session.title(projectNames: store.projectNames))", systemImage: "calendar.badge.clock")
                .font(SumType.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.14)))
        }
        .buttonStyle(.sumPress)
        .accessibilityHint("Starts the planned session due now, until \(due.end.formatted(date: .omitted, time: .shortened))")
    }
    #endif

    private func mainButtonTip(running: Bool) -> String {
        guard let until = focus.lockedUntil else {
            if running { return focus.isSoftBlocking ? "Stop (ends blocking)" : "Stop" }
            if blocksApps, !composer.length.isOpenEnded() { return "Start. Blocking locks until it ends: stopping the timer won't lift it" }
            return "Start"
        }
        let time = EndTime.text(until)
        return running ? "Stop the timer. Blocking stays on until \(time)" : "Start a timer. Blocking stays on until \(time) either way"
    }

    private var lengthTip: String {
        let label = "Length: \(composer.length.label().lowercased())"
        return blocksApps && !composer.length.isOpenEnded() ? label + ". Blocking locks until it ends" : label
    }

    /// While committed blocking holds: "Until 12:00" with a lock, opening what blocks and the ways on.
    private var lockBadge: some View {
        let until = focus.lockedUntil.map { EndTime.text($0) } ?? ""
        return Button {
            showsBlocking.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "lock.fill")
                Text(isDock ? "Until \(until)" : "Blocking until \(until)")
                    .monospacedDigit()
            }
            .font(SumType.caption.weight(.semibold))
            .foregroundStyle(SumTheme.negative)
            .padding(.horizontal, 10)
            .frame(height: isDock ? Self.dockHeight : 26)
            .background(Capsule(style: .continuous).fill(SumTheme.negative.opacity(0.12)))
            .fixedSize()
        }
        .buttonStyle(.sumPress)
        .hoverTip { Text("Blocking until \(until), whatever the timer does. Click for details") }
        .accessibilityLabel("Blocking until \(until)")
        .accessibilityHint("Shows what blocks, and Emergency Exit")
        .popover(isPresented: $showsBlocking, arrowEdge: .top) {
            BlockingStatusView {
                showsBlocking = false
                #if os(macOS)
                openWindow(id: EmergencyExitView.windowID)
                #else
                showsExit = true
                #endif
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    // MARK: Status

    @ViewBuilder
    private var status: some View {
        if let text = statusText {
            HStack(spacing: 6) {
                Image(systemName: statusSymbol)
                    .font(SumType.caption)
                    .frame(width: 12)
                Text(text)
                    .font(SumType.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if style == .full && focus.isLocked {
                    Button("Emergency Exit…") {
                        #if os(macOS)
                        openWindow(id: EmergencyExitView.windowID)
                        #else
                        showsExit = true
                        #endif
                    }
                    .buttonStyle(.borderless)
                    .font(SumType.caption)
                }
            }
            .foregroundStyle(.secondary)
            .transition(.opacity)
        }
    }

    private var statusSymbol: String {
        if focus.isLocked { return "lock.fill" }
        let blocking = focus.isRunning ? focus.isBlocking : blocksApps
        return blocking ? "hand.raised.fill" : "clock"
    }

    private var statusText: String? {
        if let until = focus.lockedUntil {
            let what = BlockingStatus.kind
            return focus.isRunning
                ? "\(what): blocking until \(EndTime.text(until)). Stop or switch the timer any time; blocking stays on."
                : "\(what): blocking until \(EndTime.text(until)), timer stopped. Only Emergency Exit ends blocking sooner."
        }
        if focus.isRunning {
            if focus.isBlocking {
                return focus.endDate.map { "Blocking until \(EndTime.text($0))." } ?? "Blocking until you stop the timer."
            }
            return focus.endDate.map { "Tracking only, until \(EndTime.text($0))." } ?? "Tracking only. Nothing is blocked."
        }
        guard style == .full else { return nil }
        guard blocksApps else { return "Tracks time only. Nothing is blocked." }
        #if os(macOS)
        return composer.length.isOpenEnded()
            ? "Blocks your block list until you stop the timer."
            : "Locks blocking until it ends: stopping the timer won't lift it, only Emergency Exit will."
        #else
        return "Counts as a block for Is sum. Focus On while it runs."
        #endif
    }

    /// A thin line for a session with an end, moving every few seconds while on screen.
    @ViewBuilder
    private var progress: some View {
        if style == .full, focus.isRunning, let start = focus.startDate, let end = focus.endDate {
            SwiftUI.TimelineView(.periodic(from: start, by: isOnScreen ? 5 : 3600)) { context in
                let fraction = min(1, max(0, context.date.timeIntervalSince(start) / max(1, end.timeIntervalSince(start))))
                Capsule(style: .continuous)
                    .fill(SumTheme.subtleFill)
                    .frame(height: 3)
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in
                            Capsule(style: .continuous)
                                .fill(CategoryKind.work.tintColor)
                                .frame(width: geo.size.width * fraction)
                        }
                    }
            }
            .accessibilityHidden(true)
            .transition(.opacity)
        }
    }

    /// What a running entry's clock shows: the time left until its deadline, or the time so far with none.
    static func shownSeconds(from start: Date, to deadline: Date?, at now: Date) -> TimeInterval {
        (deadline.map { $0.timeIntervalSince(now) } ?? now.timeIntervalSince(start)).rounded()
    }

    /// "0:42:10", as Toggl counts.
    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
}

/// Where the field is, so the full bar can float its dropdown under it.
private struct FieldAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// A chip: a capsule a step above the card, tinted a step more when on.
/// In the dock (`flat`), it becomes a full-height (`dockHeight`) button matching the input box; icon-only chips
/// are strictly square (`dockHeight × dockHeight`) so every icon button has identical width and height.
struct ChipLabel<Content: View>: View {
    var selected = false
    /// Tighter, for the menu bar's narrow panel.
    var compact = false
    /// Full-height button beside the dock's input field.
    var flat = false
    /// When `flat`, locks width = height (`dockHeight × dockHeight`) so icon buttons never stretch asymmetrically.
    var iconOnly = false
    @ViewBuilder let content: Content

    var body: some View {
        if flat {
            let shape = RoundedRectangle.sum(FocusEntryBar.dockRadius)
            HStack(spacing: 5) {
                content
            }
            .font(SumType.body.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, iconOnly ? 0 : 12)
            .frame(
                minWidth: FocusEntryBar.dockHeight,
                maxWidth: iconOnly ? FocusEntryBar.dockHeight : nil,
                minHeight: FocusEntryBar.dockHeight,
                maxHeight: FocusEntryBar.dockHeight
            )
            .background {
                ElevatedSurface(
                    fill: selected ? SumTheme.selectedFill : SumTheme.floatingBackground,
                    radius: FocusEntryBar.dockRadius,
                    elevation: .low
                )
            }
            .overlay(shape.strokeBorder(SumTheme.inputBorder, lineWidth: 1))
            .contentShape(shape)
        } else {
            HStack(spacing: compact ? 4 : 5) {
                content
            }
            .font(SumType.caption.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, 6)
            .background(Capsule(style: .continuous).fill(selected ? SumTheme.selectedFill : SumTheme.subtleFill))
            .contentShape(Capsule(style: .continuous))
        }
    }
}

private extension View {
    /// A tooltip only where a control shows no words of its own. Always the same view, so a popover anchored on it
    /// stays put when the words come and go.
    func tip(_ text: String, when shown: Bool) -> some View {
        pointerTip(isShown: shown, delay: .milliseconds(600)) { TooltipCard { Text(text) } }
    }
}

/// The running entry's start, with steppers and the date, like Toggl's timer popover. Never before the previous
/// entry ended, never in the future.
private struct EntryStartEditor: View {
    var width: CGFloat?
    @State private var earliest = Date.distantPast
    private var focus: FocusTimerController { .shared }

    var body: some View {
        let start = Binding<Date> {
            focus.entryStart ?? Date()
        } set: {
            focus.moveEntryStart(to: $0)
        }
        let range = earliest...max(earliest, Date())
        VStack(alignment: .leading, spacing: 10) {
            Text("Started")
                .font(SumType.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                DatePicker("Start time", selection: start, in: range, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    #if os(macOS)
                    .datePickerStyle(.stepperField)
                    #endif
                Image(systemName: "arrow.right")
                    .font(SumType.caption)
                    .foregroundStyle(SumTheme.faint)
                Text("Now")
                    .font(SumType.body)
                    .foregroundStyle(.secondary)
            }
            DatePicker("Start date", selection: start, in: range, displayedComponents: .date)
                .labelsHidden()
                #if os(macOS)
                .datePickerStyle(.field)
                #endif
            if earliest > .distantPast {
                Text("Not before \(earliest.formatted(date: .omitted, time: .shortened)), when the last entry ended.")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(width == nil ? 0 : 14)
        .frame(width: width, alignment: .leading)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .onAppear { earliest = focus.earliestEntryStart }
    }
}
