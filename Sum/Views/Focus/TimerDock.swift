#if os(iOS)
import SwiftUI
import SumCore

// The timer on iPhone and iPad, as in Toggl Track: a bar at the foot of every screen that shows "I'm working on…"
// and play when idle, or the running time, task and project with stop. Tapping it opens the entry sheet (task,
// project, length, Block, start time, "Previously tracked"). One shared timer, so a timer a Mac runs shows here.

/// The floating Liquid Glass panel under the timer. Both iPhone and iPad use native Liquid Glass
/// so content scrolling beneath the dock refracts naturally like Bevel's bottom bar.
struct DockPanel: View {
    let floats: Bool

    var body: some View {
        let shape = RoundedRectangle.sum(26)
        if #available(iOS 26.0, macOS 26.0, *) {
            Color.clear
                .glassEffect(in: shape)
        } else {
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.strokeBorder(SumTheme.edge, lineWidth: 1))
                .shadow(color: SumTheme.shadowColor.opacity(floats ? 0.24 : 0.14), radius: 14, y: 4)
        }
    }
}

/// The bar at the foot of every screen.
struct TimerDock: View {
    @AppStorage(FocusTimerController.blocksAppsKey) private var blocksApps = true
    @State private var editing = false
    @State private var showsBlocking = false
    @State private var showsExit = false
    /// On iPad (regular width) it floats over the page, rounded all round; on iPhone it runs on behind the tab bar.
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var focus: FocusTimerController { .shared }
    private var store: FocusEntryStore { .shared }
    private var floats: Bool { sizeClass == .regular }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Capsule()
                .fill(SumTheme.faint.opacity(0.45))
                .frame(width: 36, height: 5)
                .frame(maxWidth: .infinity)
            if let due = dueOccurrence {
                startPlannedRow(due)
            }
            if focus.isLocked {
                lockRow
            }
            HStack(spacing: 14) {
                Button { editing = true } label: {
                    if focus.isRunning { runningSummary } else { idleField }
                }
                .buttonStyle(.plain)
                mainButton
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .sumGlassSurface(radius: 26)
        .padding(.horizontal, floats ? 16 : 12)
        .padding(.bottom, floats ? 12 : 6)
        // Swiping the bar up opens the sheet, as pulling on Toggl's does.
        .gesture(DragGesture(minimumDistance: 12).onEnded { if $0.translation.height < -24 { editing = true } })
        .sensoryFeedback(.impact(weight: .medium), trigger: focus.isRunning)
        .sheet(isPresented: $editing) { TimerEntrySheet() }
        #if DEBUG
        // `-sumOpenEntry YES` at launch opens the sheet (screenshots, UI checks).
        .task { if UserDefaults.standard.bool(forKey: "sumOpenEntry") { editing = true } }
        #endif
        .sheet(isPresented: $showsBlocking) {
            BlockingStatusView {
                showsBlocking = false
                showsExit = true
            }
            .frame(maxWidth: .infinity)
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showsExit) { EmergencyExitView().presentationDetents([.large]) }
    }

    // MARK: Idle

    private var idleField: some View {
        Text("I'm working on…")
            .font(.system(size: 19, weight: .regular))
            .foregroundStyle(SumTheme.faint)
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(SumTheme.subtleFill))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(SumTheme.inputBorder, lineWidth: 1))
            .contentShape(Rectangle())
            .accessibilityLabel("New time entry")
            .accessibilityHint("Opens the entry to type what you're working on")
    }

    // MARK: Running

    private var runningSummary: some View {
        let project = store.project(focus.projectID)
        return VStack(alignment: .leading, spacing: 2) {
            if let start = focus.entryStart {
                let deadline = focus.entryDeadline
                // Down to the entry's deadline, or up from its start when it has none.
                SwiftUI.TimelineView(.periodic(from: deadline ?? start, by: 1)) { context in
                    Text(FocusEntryBar.clock(FocusEntryBar.shownSeconds(from: start, to: deadline, at: context.date)))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            }
            Text(focus.taskName ?? "Add a description")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(focus.taskName == nil ? SumTheme.faint : .primary)
                .lineLimit(1)
            HStack(spacing: 7) {
                if let project {
                    HStack(spacing: 6) {
                        ProjectDot(colorHex: project.colorHex, size: 9)
                        Text(project.name)
                            .foregroundStyle(Color(hex: project.colorHex))
                    }
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(1)
                }
                HStack(spacing: 5) {
                    Image(systemName: focus.isBlocking ? (focus.isLocked ? "lock.fill" : "shield.fill") : "shield.slash")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(SumTheme.faint.opacity(focus.isBlocking ? 0.72 : 0.48))
                        .accessibilityLabel(focus.isBlocking ? (focus.isLocked ? "Locked" : "Blocking") : "Not blocking")
                    if focus.isOffScreen {
                        Image(systemName: "book.closed.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(SumTheme.faint.opacity(0.72))
                            .accessibilityLabel("Off-screen")
                    }
                    if focus.learning?.isEmpty == false {
                        Image(systemName: "book.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(SumTheme.faint.opacity(0.72))
                            .accessibilityLabel("Learning")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the running entry to edit it")
    }

    // MARK: Play and stop

    private var mainButton: some View {
        let running = focus.isRunning
        return Button {
            withAnimation(SumMotion.smooth) {
                if running {
                    if focus.checkStaleTimer(force: true) == nil {
                        FocusComposer.shared.stop()
                    }
                } else {
                    // Play with nothing typed starts at once, as in Toggl: name it while it runs.
                    FocusComposer.shared.length.start(task: nil, projectID: nil, blocksApps: blocksApps)
                }
            }
        } label: {
            TimerButtonFace(running: running)
        }
        .buttonStyle(.sumPress)
        .accessibilityLabel(running ? "Stop" : "Start")
        .accessibilityHint(running && focus.isLocked
            ? "Stops the timer. Blocking stays on until \(EndTime.text(focus.lockedUntil ?? Date()))"
            : "")
    }

    // MARK: Blocking and plans

    private var lockRow: some View {
        Button { showsBlocking = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                Text(BlockingStatus.headline ?? "Blocking")
                    .fontWeight(.semibold)
                Text("· \(BlockingStatus.kind)")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 14))
            .foregroundStyle(SumTheme.negative)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SumTheme.negative.opacity(0.12)))
        }
        .buttonStyle(.sumPress)
        .accessibilityHint("Shows what blocks, Start tracking again and Emergency Exit")
    }

    /// A planned session due now that no device started (no Mac was awake). Here it starts only when asked, so its
    /// entry says you were there.
    private var dueOccurrence: PlannedOccurrence? {
        guard let due = PlannedScheduling.active(PlannedSessionStore.shared.sessions, at: Date()),
              !SharedTimerSync.shared.exitedOccurrences.contains(due.id),
              !focus.commitments.contains(where: { $0.id == due.id }) else { return nil }
        return due
    }

    private func startPlannedRow(_ due: PlannedOccurrence) -> some View {
        Button {
            withAnimation(SumMotion.smooth) {
                focus.runPlanned(
                    occurrenceID: due.id,
                    entryID: due.entryID,
                    from: due.start,
                    until: due.end,
                    task: due.session.taskName,
                    projectID: due.session.projectID,
                    learning: due.session.learning,
                    blocksApps: due.session.blocksApps
                )
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "calendar.badge.clock")
                Text("Start \(due.session.title(projectNames: store.projectNames))")
                    .fontWeight(.semibold)
                Spacer(minLength: 4)
                Text("until \(EndTime.text(due.end))")
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 14))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.14)))
        }
        .buttonStyle(.sumPress)
        .accessibilityHint("Starts the planned session due now")
    }
}

/// Play or stop, the same in the bar and the entry sheet: a rounded square as on the Mac, red while it stops.
private struct TimerButtonFace: View {
    let running: Bool

    var body: some View {
        let tint = running ? SumTheme.negative : Color.accentColor
        Image(systemName: running ? "stop.fill" : "play.fill")
            .font(.system(size: 22, weight: .bold))
            .foregroundStyle(.white)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 62, height: 62)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(tint))
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(tint.opacity(0.18)))
            .contentShape(Rectangle())
    }
}

// MARK: - The entry sheet

/// A new entry, or the running one: what it is, its project, length and Block (before it starts), and when it
/// started. ✓ starts it (or saves the changes); ✕ leaves everything as it was. Stop saves the changes and stops.
struct TimerEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(FocusTimerController.blocksAppsKey) private var blocksApps = true

    /// Editing the running entry, rather than starting one.
    private let running: Bool
    @State private var text: String
    @State private var projectID: String?
    @State private var projectChosen = false
    @State private var learning: [String]
    @State private var learningChosen = false
    @State private var offScreen: Bool
    @State private var offScreenChosen = false
    @State private var start: Date
    @State private var length: FocusLength
    @State private var editsStart = false
    @State private var suggestionsClosed = false
    @State private var inlineLearning: Set<String> = []
    @State private var showsProjects = false
    @State private var showsLength = false
    @State private var confirmsDiscard = false
    @State private var stoppedRecord: ActivityRecord?
    @FocusState private var fieldFocused: Bool

    private var focus: FocusTimerController { .shared }
    private var store: FocusEntryStore { .shared }
    private var composer: FocusComposer { .shared }

    init() {
        let focus = FocusTimerController.shared
        running = focus.isRunning
        let initialLearning = focus.isRunning ? (focus.learning ?? []) : FocusComposer.shared.learning
        let initialText = focus.isRunning
            ? FocusComposer.withLearningMentions(focus.taskName ?? "", learning: initialLearning)
            : FocusComposer.shared.text
        _text = State(initialValue: initialText)
        _projectID = State(initialValue: focus.isRunning ? focus.projectID : FocusComposer.shared.projectID)
        _learning = State(initialValue: initialLearning)
        _inlineLearning = State(initialValue: Set(initialLearning))
        _learningChosen = State(initialValue: !focus.isRunning && FocusComposer.shared.learningChosen)
        _offScreen = State(initialValue: focus.isRunning ? focus.isOffScreen : FocusComposer.shared.offScreen)
        _offScreenChosen = State(initialValue: !focus.isRunning && FocusComposer.shared.offScreenChosen)
        _start = State(initialValue: focus.entryStart ?? Date())
        #if DEBUG
        if let typed = UserDefaults.standard.string(forKey: "sumEntryText") { _text = State(initialValue: typed) }
        #endif
        _length = State(initialValue: FocusComposer.shared.length)
    }

    var body: some View {
        Group {
            if let stoppedRecord {
                PastEntrySheet(record: stoppedRecord) {
                    dismiss()
                }
                .transition(.opacity)
            } else {
                entryForm
                    .transition(.opacity)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .animation(SumMotion.smooth, value: stoppedRecord?.id)
    }

    private var entryForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                SwiftUI.TimelineView(.periodic(from: start, by: 1)) { context in
                    Text(FocusEntryBar.clock(max(0, context.date.timeIntervalSince(start))))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                let hasInlineLearning = !FocusComposer.learningMentionRanges(in: text, learning: learning).isEmpty
                TextField("I'm working on…", text: $text, axis: .vertical)
                    .font(.system(size: 22))
                    .foregroundStyle(hasInlineLearning ? Color.clear : Color.primary)
                    .focused($fieldFocused)
                    .submitLabel(.done)
                    .overlay(alignment: .topLeading) {
                        if hasInlineLearning {
                            Text(FocusComposer.attributedText(text, learning: learning))
                                .font(.system(size: 22))
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .onChange(of: text) {
                        let removed = inlineLearning.filter { FocusComposer.learningMentionRanges(in: text, learning: [$0]).isEmpty }
                        if !removed.isEmpty {
                            inlineLearning.subtract(removed)
                            learning = learning.filter { !removed.contains($0) }
                            learningChosen = true
                        }
                        suggestionsClosed = false
                    }
                    .onSubmit(save)
                if let mention, fieldFocused {
                    mentionList(mention)
                } else if !matches.isEmpty {
                    suggestions
                } else {
                    chips
                    startSection
                    if running, focus.isLocked, let until = focus.lockedUntil {
                        Label("Blocking stays on until \(EndTime.text(until)) whatever you do with this entry.", systemImage: "lock.fill")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                    }
                    if running && focus.isRunning {
                        VStack(spacing: 10) {
                            bottomStopButton
                            discardButton
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                    }
                }
            }
            .padding(20)
            .fitsPageWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .hidesTouchScrollBars()
        .background(SumTheme.canvasBackground)
        .sheet(isPresented: $showsProjects) {
            NavigationStack {
                ProjectPicker(selected: projectID, width: nil) { id in
                    projectID = id
                    projectChosen = true
                    if !offScreenChosen, let p = store.project(id), p.defaultsOffScreen { offScreen = true }
                    showsProjects = false
                }
                .padding(.horizontal, 16)
                .navigationTitle("Project")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showsProjects = false } }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsLength) {
            FocusLengthPicker(length: $length, blocks: blocksApps)
                .padding(20)
                .presentationDetents([.height(280)])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            composer.refreshIndex()
            if !running { fieldFocused = true }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            circleButton("xmark", fill: SumTheme.selectedFill, tint: .primary, label: "Cancel") { dismiss() }
            Spacer()
            circleButton("checkmark", fill: .accentColor, tint: .white, label: running ? "Save" : "Start") { save() }
        }
    }

    private func circleButton(_ symbol: String, fill: Color, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 52, height: 52)
                .background(Circle().fill(fill))
        }
        .buttonStyle(.sumPress)
        .accessibilityLabel(label)
    }

    // MARK: "@" for an app used for learning, or a project

    private var mention: String? { FocusComposer.activeMention(in: text, learning: learning) }

    private func dropMention() {
        text = FocusComposer.removingMention(from: text)
        while text.last?.isWhitespace == true { text.removeLast() }
        if !text.isEmpty { text += " " }
    }

    private func addLearning(_ name: String) {
        let base = FocusComposer.removingMention(from: text)
        text = "\(base)@\(name) "
        inlineLearning.insert(name)
        learning = LearningApps.clean(learning + [name]) ?? []
        learningChosen = true
    }

    private func mentionList(_ query: String) -> some View {
        _ = composer.indexBuilds
        let apps = composer.apps.matches(query, excluding: learning, limit: 5)
        let projects = store.activeProjects.filter { query.isEmpty || $0.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }.prefix(6)
        return VStack(alignment: .leading, spacing: 18) {
            if !apps.isEmpty {
                mentionGroup("USE FOR LEARNING") {
                    ForEach(apps, id: \.self) { name in
                        Divider()
                        mentionRow { addLearning(name) } label: {
                            Image(systemName: "book.fill").foregroundStyle(CategoryKind.learning.tintColor)
                            Text(name)
                        }
                    }
                }
            }
            if !projects.isEmpty {
                mentionGroup("PROJECTS") {
                    ForEach(projects) { project in
                        Divider()
                        mentionRow {
                            dropMention()
                            projectID = project.id
                            projectChosen = true
                        } label: {
                            ProjectDot(colorHex: project.colorHex, size: 10)
                            Text(project.name)
                        }
                    }
                }
            }
            if apps.isEmpty && projects.isEmpty {
                Text("No app or project named “\(query)”")
                    .font(SumType.body)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func mentionGroup<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            rows()
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(SumTheme.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(SumTheme.inputBorder, lineWidth: 1))
    }

    private func mentionRow<Label: View>(_ action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                label()
                Spacer(minLength: 0)
            }
            .font(.system(size: 17))
            .lineLimit(1)
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Previously tracked

    private var matches: [TaskSuggestionMatch] {
        _ = composer.indexBuilds
        guard fieldFocused, !suggestionsClosed, FocusEntry.cleanTask(text) != nil else { return [] }
        let found = composer.index.matches(text, projectNames: store.projectNames, limit: 8)
        // Nothing to suggest once the text is exactly the one match.
        if found.count == 1, found[0].suggestion.task?.caseInsensitiveCompare(text) == .orderedSame,
           found[0].suggestion.projectID == projectID { return [] }
        return found
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("PREVIOUSLY TRACKED")
                    .font(.system(size: 13, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                Spacer()
                Button { suggestionsClosed = true } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(SumTheme.faint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide suggestions")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            ForEach(matches) { match in
                Divider()
                Button {
                    text = match.suggestion.task ?? ""
                    projectID = match.suggestion.projectID
                    projectChosen = true
                    learning = match.suggestion.learning ?? []
                    learningChosen = true
                    if !offScreenChosen { offScreen = match.suggestion.offScreen }
                    suggestionsClosed = true
                } label: {
                    suggestionRow(match.suggestion)
                }
                .buttonStyle(.plain)
            }
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(SumTheme.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(SumTheme.inputBorder, lineWidth: 1))
    }

    private func suggestionRow(_ suggestion: TaskSuggestion) -> some View {
        let project = store.project(suggestion.projectID)
        return HStack(spacing: 8) {
            Text(suggestion.task ?? "No description")
                .foregroundStyle(suggestion.task == nil ? .secondary : .primary)
            if let project {
                ProjectDot(colorHex: project.colorHex, size: 10)
                Text(project.name)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color(hex: project.colorHex))
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 17))
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }

    // MARK: Project, length, Block

    private var chips: some View {
        FlowLayout(spacing: 10) {
            Button { showsProjects = true } label: {
                if let project = store.project(projectID) {
                    chip {
                        ProjectDot(colorHex: project.colorHex, size: 9)
                        Text(project.name).foregroundStyle(Color(hex: project.colorHex))
                    }
                } else {
                    chip { Text("@ Add a project") }
                }
            }
            .buttonStyle(.sumPress)
            ForEach(learning, id: \.self) { name in
                Button {
                    learning.removeAll { $0 == name }
                    learningChosen = true
                } label: {
                    chip(selected: true) {
                        Image(systemName: "book.fill").foregroundStyle(CategoryKind.learning.tintColor)
                        Text("\(name) · Learning")
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(SumTheme.faint)
                    }
                }
                .buttonStyle(.sumPress)
                .accessibilityHint("Removes it from this entry")
            }
            if learning.isEmpty {
                Button {
                    if mention == nil { text += text.isEmpty || text.last?.isWhitespace == true ? "@" : " @" }
                    fieldFocused = true
                } label: {
                    chip { Text("@ Learning app") }
                }
                .buttonStyle(.sumPress)
            }
            Button {
                offScreen.toggle()
                offScreenChosen = true
            } label: {
                chip(selected: offScreen) {
                    Image(systemName: offScreen ? "book.closed.fill" : "book.closed")
                        .foregroundStyle(offScreen ? CategoryKind.learning.tintColor : .secondary)
                    Text("Off-screen")
                }
            }
            .buttonStyle(.sumPress)
            .sensoryFeedback(.selection, trigger: offScreen)
            if running {
                chip(dimmed: true) {
                    Image(systemName: focus.endDate == nil ? "infinity" : "clock")
                    Text(focus.endDate.map { "Until \(EndTime.text($0))" } ?? "No end")
                }
                chip(dimmed: true) {
                    Image(systemName: focus.isBlocking ? "hand.raised.fill" : "hand.raised.slash")
                    Text(focus.isBlocking ? "Blocking" : "Not blocking")
                }
            } else {
                Button { showsLength = true } label: {
                    chip {
                        Image(systemName: length.isOpenEnded() ? "infinity" : (blocksApps ? "lock" : "clock"))
                        Text(length.label())
                    }
                }
                .buttonStyle(.sumPress)
                Button { blocksApps.toggle() } label: {
                    chip(selected: blocksApps) {
                        Image(systemName: blocksApps ? "hand.raised.fill" : "hand.raised.slash")
                        Text(blocksApps ? "Block on" : "Block off")
                    }
                }
                .buttonStyle(.sumPress)
                .sensoryFeedback(.selection, trigger: blocksApps)
            }
        }
    }

    private func chip<Content: View>(selected: Bool = false, dimmed: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6, content: content)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? SumTheme.selectedFill : .clear))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SumTheme.faint.opacity(0.45), lineWidth: 1))
            .opacity(dimmed ? 0.6 : 1)
    }

    // MARK: Start time

    /// When the last entry ended: an entry can't start before it, and "Set to last stop time" moves there.
    private var lastStop: Date? {
        running ? (focus.earliestEntryStart > .distantPast ? focus.earliestEntryStart : nil)
            : store.latestEntryEnd(before: Date())
    }

    private var dialAccent: Color {
        if let hex = store.project(projectID)?.colorHex { return Color(hex: hex) }
        return .accentColor
    }

    private var startSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Edit start time", systemImage: "clock")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    Button { withAnimation(SumMotion.snappy) { editsStart.toggle() } } label: {
                        HStack {
                            Text(dayLabel(start))
                            Spacer(minLength: 12)
                            Text(BlockingStatus.time(start)).monospacedDigit()
                        }
                        .font(.system(size: 18))
                        .padding(.horizontal, 14)
                        .frame(height: 48)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(SumTheme.subtleFill))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(editsStart ? dialAccent : SumTheme.inputBorder, lineWidth: editsStart ? 1.5 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Start, \(dayLabel(start)) \(BlockingStatus.time(start))")
                    Image(systemName: "arrow.right")
                        .foregroundStyle(.secondary)
                    SwiftUI.TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(BlockingStatus.time(context.date))
                            .font(.system(size: 18))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                if let lastStop, abs(lastStop.timeIntervalSince(start)) > 30 {
                    Button("SET TO LAST STOP TIME") {
                        withAnimation(SumMotion.snappy) { start = lastStop }
                    }
                    .font(.system(size: 14, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(dialAccent)
                }
                if editsStart {
                    DatePicker("Start", selection: $start, in: startRange, displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.wheel)
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                        .transition(.opacity)
                }
                SwiftUI.TimelineView(.periodic(from: .now, by: 1)) { context in
                    let liveEnd = max(start, context.date)
                    DurationDialView(
                        start: $start,
                        end: .constant(liveEnd),
                        isRunning: true,
                        minStart: lastStop ?? Date().addingTimeInterval(-7 * 86_400),
                        maxEnd: liveEnd,
                        accent: dialAccent
                    ) {
                        withAnimation(SumMotion.snappy) { editsStart.toggle() }
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(SumTheme.cardBackground))
        }
    }

    private var startRange: ClosedRange<Date> {
        let earliest = lastStop ?? Date().addingTimeInterval(-7 * 86_400)
        return min(earliest, start)...Date()
    }

    private func dayLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    // MARK: Stop & Discard (matching Toggl screenshot 1: circular coral stop button at bottom)

    private var bottomStopButton: some View {
        Button {
            applyChanges()
            if focus.checkStaleTimer(force: true) != nil {
                dismiss()
            } else {
                let savedRecordID = focus.entry.map { "focus-\($0.id)" }
                withAnimation(SumMotion.smooth) { composer.stop() }
                if let savedRecordID, let record = store.entry(id: savedRecordID) {
                    // Stay open in the Edit Duration view so the user can adjust start/end times or details right away.
                    withAnimation(SumMotion.smooth) { stoppedRecord = record }
                } else {
                    dismiss()
                }
            }
        } label: {
            Image(systemName: "stop.fill")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 62, height: 62)
                .background(Circle().fill(SumTheme.negative))
                .padding(5)
                .background(Circle().fill(SumTheme.negative.opacity(0.2)))
                .contentShape(Circle())
        }
        .buttonStyle(.sumPress)
        .accessibilityLabel("Stop")
        .accessibilityHint(focus.isLocked
            ? "Stops the timer. Blocking stays on until \(EndTime.text(focus.lockedUntil ?? Date()))"
            : "Saves this entry and stops the timer")
    }

    private var discardButton: some View {
        Button(confirmsDiscard ? "Discard for good?" : "Discard this entry", role: .destructive) {
            if confirmsDiscard {
                composer.stop(saving: false)
                dismiss()
            } else {
                withAnimation { confirmsDiscard = true }
            }
        }
        .font(.system(size: 16, weight: .medium))
        .foregroundStyle(SumTheme.negative)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    // MARK: Saving

    /// ✓: starts the entry as set here, or saves the running one's changes (renamed in place, not split).
    private func save() {
        applyChanges()
        dismiss()
    }

    private func applyChanges() {
        let withoutLearning = FocusComposer.removingAllLearningMentions(from: text, learning: learning)
        let task = FocusEntry.cleanTask(FocusComposer.removingMention(from: withoutLearning))
        var project = projectID
        let known = task.flatMap { task in composer.index.suggestions.first { $0.task?.caseInsensitiveCompare(task) == .orderedSame } }
        // A task typed exactly as before takes the project it last had, unless one was picked.
        if !projectChosen, project == nil, let known { project = known.projectID }
        // And the apps it used for learning, when starting it.
        let apps = learningChosen || running ? learning : (known?.learning ?? learning)
        let resolvedOffScreen = offScreenChosen || running
            ? offScreen
            : ((known?.offScreen ?? false) || (store.project(project)?.defaultsOffScreen ?? false))
        if running {
            if focus.isRunning {
                focus.relabel(task: task, projectID: project)
                focus.setLearning(apps)
                focus.setOffScreen(resolvedOffScreen)
                if let current = focus.entryStart, abs(current.timeIntervalSince(start)) > 1 { focus.moveEntryStart(to: start) }
            }
        } else {
            composer.length = length
            length.start(task: task, projectID: project, learning: apps, offScreen: resolvedOffScreen, blocksApps: blocksApps)
            if start < Date().addingTimeInterval(-5) { focus.moveEntryStart(to: start) }
            composer.clear()
        }
    }
}
#endif
