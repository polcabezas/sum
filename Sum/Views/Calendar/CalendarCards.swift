import SwiftUI
import SumCore

/// The card beside a clicked item, as Notion Calendar opens one: a planned session's settings, a running session
/// shown frozen, a finished one's outcome, an entry's editor, or a Google event's details with "Plan a session here".
struct CalendarItemCard: View {
    let item: CalendarItem
    @Bindable var model: CalendarModel

    var body: some View {
        Group {
            switch item.kind {
            case .draft:
                if let draft = model.draft {
                    PlannedSessionEditor(session: draft, isNew: true, model: model)
                }
            case .planned(let occurrence):
                PlannedSessionEditor(session: occurrence.session, occurrence: occurrence, isNew: false, model: model)
            case .running(let occurrence):
                FrozenSessionCard(occurrence: occurrence, title: item.title)
            case .ended(let occurrence, let outcome):
                EndedSessionCard(occurrence: occurrence, outcome: outcome, title: item.title, model: model)
            case .entry(let record):
                VStack(alignment: .leading, spacing: 0) {
                    CardKind(symbol: item.fromPlan ? "checkmark" : "clock", title: item.fromPlan ? "Focus entry · from a planned session" : "Focus entry")
                        .padding([.horizontal, .top], 16)
                    EntryEditor(record: record) { model.selection = nil }
                }
            case .live:
                LiveTimerCard(item: item)
            case .google(let event):
                GoogleEventCard(event: event, model: model)
            }
        }
        .presentationCompactAdaptation(.sheet)
    }
}

/// The small line at the top of a card saying what it is.
private struct CardKind: View {
    let symbol: String
    let title: String
    var colorHex: String?

    var body: some View {
        HStack(spacing: 6) {
            if let colorHex {
                Swatch(colorHex: colorHex, size: 10)
            } else {
                Image(systemName: symbol)
                    .font(SumType.caption)
            }
            Text(title)
                .font(SumType.caption.weight(.medium))
        }
        .foregroundStyle(.secondary)
    }
}

/// "19:45 → 21:15  1h 30min", then the day.
private struct SpanLine: View {
    let interval: DateInterval

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(interval.start.formatted(date: .omitted, time: .shortened))
                Image(systemName: "arrow.right")
                    .font(SumType.caption)
                    .foregroundStyle(SumTheme.faint)
                Text(interval.end.formatted(date: .omitted, time: .shortened))
                Text(CalendarLayout.spanLabel(interval.duration))
                    .foregroundStyle(.secondary)
            }
            .font(SumType.body.monospacedDigit())
            Text(interval.start.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .font(SumType.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Planned sessions

/// A planned session's settings: task, project, times, day, repeat, Block and the calendar it is written to.
/// Changes apply on Save (Create for a new one) and go through the rules: nothing overlaps another planned
/// session, nothing starts in the past.
struct PlannedSessionEditor: View {
    let session: PlannedSession
    var occurrence: PlannedOccurrence?
    let isNew: Bool
    @Bindable var model: CalendarModel

    @State private var task = ""
    @State private var projectID: String?
    @State private var learning: [String] = []
    @State private var inlineLearning: Set<String> = []
    @State private var mentionDismissed = false
    @State private var start = Date()
    @State private var end = Date()
    @State private var blocksApps = true
    @State private var calendarRef: CalendarRef?
    @State private var repeats: PlannedRepeat = .never
    @State private var showingProjects = false
    @State private var confirmingDelete = false
    @State private var problem: String?
    @FocusState private var titleFocused: Bool

    private var google: GoogleCalendarService { .shared }
    private var isLinked: Bool { session.origin == .googleEvent }

    /// Places `end`'s clock time on `start`'s calendar day first, rolling to +1 day only when it reads earlier than `start`.
    private var resolvedEnd: Date {
        let cal = Calendar.current
        let parts = cal.dateComponents([.hour, .minute, .second], from: end)
        let sameDay = cal.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: parts.second ?? 0, of: start) ?? end
        return sameDay > start ? sameDay : (cal.date(byAdding: .day, value: 1, to: sameDay) ?? sameDay)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                CardKind(symbol: "scope", title: isNew ? "New focus session" : (isLinked ? "Focus session · added in Google" : "Focus session"))
                Spacer()
                if session.isRecurring && !isNew {
                    Text(session.repeats.label)
                        .font(SumType.micro)
                        .foregroundStyle(SumTheme.faint)
                }
            }

            if let source = session.source, !isNew {
                sourceNote(source)
            }

            let hasInlineLearning = !FocusComposer.learningMentionRanges(in: task, learning: learning).isEmpty
            TextField("What will you work on? (type @ for learning app)", text: $task)
                .textFieldStyle(.plain)
                .font(SumType.headline)
                .foregroundStyle(hasInlineLearning ? Color.clear : Color.primary)
                .overlay(alignment: .leading) {
                    if hasInlineLearning {
                        Text(FocusComposer.attributedText(task, learning: learning))
                            .font(SumType.headline)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(SumTheme.subtleFill, in: RoundedRectangle.sum(SumTheme.compactRadius))
                .focused($titleFocused)
                .onChange(of: task) {
                    let removed = inlineLearning.filter { FocusComposer.learningMentionRanges(in: task, learning: [$0]).isEmpty }
                    if !removed.isEmpty {
                        inlineLearning.subtract(removed)
                        learning.removeAll { removed.contains($0) }
                    }
                    mentionDismissed = false
                }
                .onSubmit(save)

            if let mentionQuery, !mentionDismissed, titleFocused {
                let apps = FocusComposer.shared.apps.matches(mentionQuery, excluding: learning, limit: 5)
                if !apps.isEmpty {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Use for learning")
                            .font(SumType.micro)
                            .tracking(0.8)
                            .textCase(.uppercase)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.top, 4)
                            .padding(.bottom, 2)
                        ForEach(apps, id: \.self) { name in
                            Button {
                                insertLearning(name)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "book.fill")
                                        .font(SumType.caption)
                                        .foregroundStyle(CategoryKind.learning.tintColor)
                                    Text(name)
                                    Text("counts as Learning")
                                        .font(SumType.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 0)
                                }
                                .font(SumType.body)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
                            }
                            .buttonStyle(.sumRow)
                        }
                    }
                    .padding(6)
                    .background(SumTheme.cardBackground, in: RoundedRectangle.sum(10))
                    .overlay(RoundedRectangle.sum(10).strokeBorder(SumTheme.edge, lineWidth: 1))
                }
            }

            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(learning, id: \.self) { name in
                    LearningTag(name: name, short: learning.count > 1) {
                        withAnimation(SumMotion.snappy) {
                            task = FocusComposer.removingLearningMention(name, from: task)
                            inlineLearning.remove(name)
                            learning.removeAll { $0 == name }
                        }
                    }
                }
                projectChip
                blockChip
                if learning.isEmpty {
                    Button {
                        if mentionQuery == nil {
                            task += task.isEmpty || task.last?.isWhitespace == true ? "@" : " @"
                        }
                        mentionDismissed = false
                        titleFocused = true
                    } label: {
                        ChipLabel {
                            Image(systemName: "book")
                            Text("@ Learning")
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.sumPress)
                    .hoverTip { Text("Count an app or site (e.g. @YouTube) as Learning during this block") }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    DatePicker("Start", selection: $start, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        #if os(macOS)
                        .datePickerStyle(.stepperField)
                        #endif
                    Image(systemName: "arrow.right")
                        .font(SumType.caption)
                        .foregroundStyle(SumTheme.faint)
                    DatePicker("End", selection: $end, displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        #if os(macOS)
                        .datePickerStyle(.stepperField)
                        #endif
                    Spacer(minLength: 4)
                    Text(CalendarLayout.spanLabel(resolvedEnd.timeIntervalSince(start)))
                        .font(SumType.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    DatePicker("Date", selection: day, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                        .labelsHidden()
                        #if os(macOS)
                        .datePickerStyle(.field)
                        #endif
                    if !isLinked {
                        Picker("Repeat", selection: $repeats) {
                            ForEach(PlannedRepeat.allCases) { Text($0.label).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                    }
                }
            }

            calendarRow

            if let problem {
                Text(problem)
                    .font(SumType.caption)
                    .foregroundStyle(SumTheme.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(blocksApps
                 ? "Starts on its own and blocks your block list. While it runs nothing stops or changes it."
                 : "Starts on its own and tracks time. While it runs nothing stops or changes it.")
                .font(SumType.caption)
                .foregroundStyle(SumTheme.faint)
                .fixedSize(horizontal: false, vertical: true)

            footer
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
        .onAppear(perform: load)
        // Times changed here move the draft's block with them.
        .onChange(of: start) { moveDraft() }
        .onChange(of: end) { moveDraft() }
    }

    private var projectChip: some View {
        Button {
            showingProjects = true
        } label: {
            let project = FocusEntryStore.shared.project(projectID)
            ChipLabel(selected: project != nil) {
                if let project {
                    ProjectDot(colorHex: project.colorHex)
                    Text(project.name).foregroundStyle(Color(hex: project.colorHex))
                } else {
                    Image(systemName: "folder")
                    Text("Project")
                }
            }
        }
        .buttonStyle(.sumPress)
        .popover(isPresented: $showingProjects, arrowEdge: .bottom) {
            ProjectPicker(selected: projectID) { id in
                projectID = id
                showingProjects = false
            }
            .presentationCompactAdaptation(.popover)
        }
    }

    private var blockChip: some View {
        Button {
            blocksApps.toggle()
        } label: {
            ChipLabel(selected: blocksApps) {
                Image(systemName: blocksApps ? "hand.raised.fill" : "hand.raised.slash")
                Text(blocksApps ? "Blocks apps" : "Tracks only")
            }
            .foregroundStyle(blocksApps ? Color.primary : Color.secondary)
        }
        .buttonStyle(.sumPress)
        .hoverTip { Text(blocksApps ? "Blocks your block list while it runs" : "Only tracks time while it runs") }
        .accessibilityLabel("Block apps and sites")
        .accessibilityValue(blocksApps ? "On" : "Off")
    }

    /// The Google calendar it is written to, or sum. only.
    private var calendarRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar")
                .font(SumType.caption)
                .foregroundStyle(.secondary)
            if isLinked {
                calendarLabel(calendarRef)
            } else {
                Menu {
                    Button("Only in sum.") { calendarRef = nil }
                    // sum. writes only to each account's own "sum." calendar.
                    ForEach(google.writableCalendars, id: \.calendar.id) { pair in
                        Button("\(pair.calendar.name) · \(pair.account.email)") { calendarRef = pair.account.ref(pair.calendar) }
                    }
                } label: {
                    calendarLabel(calendarRef)
                }
                .menuStyle(.button)
                .buttonStyle(.sumRow)
                .fixedSize()
            }
            Spacer(minLength: 0)
        }
    }

    private func calendarLabel(_ ref: CalendarRef?) -> some View {
        HStack(spacing: 6) {
            if let ref, let calendar = google.calendar(ref) {
                Swatch(colorHex: calendar.colorHex, size: 10)
                Text(calendar.name)
                    .font(SumType.body)
                    .lineLimit(1)
            } else if let ref {
                Swatch(colorHex: CalendarModel.planHex, size: 10)
                Text(ref.calendarID).font(SumType.body).lineLimit(1)
            } else {
                Text(google.accounts.isEmpty ? "Only in sum. (no Google account)" : "Only in sum.")
                    .font(SumType.body)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
    }

    /// The event in another calendar it follows; once that event is deleted in Google, whether to keep it.
    @ViewBuilder
    private func sourceNote(_ source: LinkedEvent) -> some View {
        let calendarName = google.calendar(source.calendar)?.name ?? "another calendar"
        if session.sourceGone {
            VStack(alignment: .leading, spacing: 6) {
                Label("The event it was planned from was deleted in \(calendarName).", systemImage: "exclamationmark.triangle")
                    .font(SumType.caption)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Button("Keep the session") {
                        PlannedSessionStore.shared.keepWithoutSource(session.id)
                        model.selection = nil
                    }
                    Button("Delete it too", role: .destructive) {
                        PlannedSessionStore.shared.delete(session.id)
                        model.selection = nil
                    }
                    .foregroundStyle(SumTheme.negative)
                }
                .buttonStyle(.borderless)
                .font(SumType.caption.weight(.semibold))
            }
            .padding(10)
            .background(SumTheme.subtleFill, in: RoundedRectangle.sum(SumTheme.compactRadius))
        } else {
            Label("Planned from an event in \(calendarName): it moves when that event moves.", systemImage: "link")
                .font(SumType.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 8) {
            if !isNew {
                Button(confirmingDelete ? "Delete for good?" : (isLinked ? "Delete event" : "Delete"), role: .destructive) {
                    if confirmingDelete {
                        PlannedSessionStore.shared.delete(session.id)
                        model.selection = nil
                    } else {
                        confirmingDelete = true
                    }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(SumTheme.negative)
                if isLinked {
                    Button("Unlink") {
                        PlannedSessionStore.shared.unlink(session.id)
                        model.selection = nil
                    }
                    .buttonStyle(.borderless)
                    .hoverTip { Text("Stop tracking it in sum. The event stays in Google, untracked.") }
                } else if let occurrence, session.isRecurring {
                    Button("Skip this one") {
                        PlannedSessionStore.shared.skip(occurrence)
                        model.selection = nil
                    }
                    .buttonStyle(.borderless)
                }
            }
            Spacer()
            Button("Cancel") {
                model.selection = nil
                if isNew { model.discardDraft() }
            }
            .keyboardShortcut(.cancelAction)
            Button(isNew ? "Create" : "Save", action: save)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
        }
        .font(SumType.body)
    }

    /// The date of both ends: changing it moves the session to that day, keeping its times.
    private var day: Binding<Date> {
        Binding {
            start
        } set: { newDay in
            let calendar = Calendar.current
            let shift = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: newDay)).day ?? 0
            start = calendar.date(byAdding: .day, value: shift, to: start) ?? start
            end = calendar.date(byAdding: .day, value: shift, to: end) ?? end
        }
    }

    private var mentionQuery: String? {
        FocusComposer.activeMention(in: task, learning: learning)
    }

    private func insertLearning(_ name: String) {
        let base = FocusComposer.removingMention(from: task)
        task = "\(base)@\(name) "
        inlineLearning.insert(name)
        learning = LearningApps.clean(learning + [name]) ?? []
        mentionDismissed = true
    }

    private func load() {
        let initialLearning = session.learning ?? []
        learning = initialLearning
        inlineLearning = Set(initialLearning)
        task = FocusComposer.withLearningMentions(session.taskName ?? "", learning: initialLearning)
        projectID = session.projectID
        start = session.start
        end = session.end
        blocksApps = session.blocksApps
        calendarRef = session.calendar
        repeats = session.repeats
        FocusComposer.shared.refreshIndex()
        if isNew { titleFocused = true }
    }

    private func moveDraft() {
        guard isNew, var draft = model.draft, resolvedEnd > start else { return }
        let interval = DateInterval(start: start, end: resolvedEnd)
        guard draft.interval != interval else { return }
        draft.start = interval.start
        draft.end = interval.end
        model.updateDraft(draft)
    }

    private func save() {
        var changed = session
        let cleanedLearning = LearningApps.clean(learning)
        let withoutLearning = FocusComposer.removingAllLearningMentions(from: task, learning: learning)
        changed.taskName = FocusEntry.cleanTask(withoutLearning)
        changed.learning = cleanedLearning
        changed.projectID = projectID
        changed.start = start
        changed.end = resolvedEnd
        changed.blocksApps = blocksApps
        changed.calendar = calendarRef
        changed.repeats = repeats
        if isNew {
            changed.id = UUID().uuidString
            changed.googleEventID = nil
            FocusTimerController.rememberedBlocksApps = blocksApps
            switch PlannedSessionStore.shared.create(changed) {
            case .success:
                model.discardDraft()
                model.selection = nil
            case .failure(let reason):
                problem = CalendarGrid.describe(reason)
            }
        } else {
            switch PlannedSessionStore.shared.update(changed) {
            case .success:
                model.selection = nil
            case .failure(let reason):
                problem = CalendarGrid.describe(reason)
            }
        }
    }
}

/// A planned session running now: shown, not editable.
private struct FrozenSessionCard: View {
    let occurrence: PlannedOccurrence
    let title: String

    var body: some View {
        let session = occurrence.session
        let project = FocusEntryStore.shared.project(session.projectID)
        VStack(alignment: .leading, spacing: 12) {
            let focus = FocusTimerController.shared
            let commitment = focus.activeCommitments.first { $0.id == occurrence.id }
            let tracking = commitment.map(focus.isTracking) ?? false
            let until = occurrence.end.formatted(date: .omitted, time: .shortened)
            CardKind(symbol: session.blocksApps ? "lock.fill" : "scope", title: "Focus session · in progress")
            Text(title)
                .font(SumType.title)
            SpanLine(interval: occurrence.interval)
            HStack(spacing: 6) {
                if let project {
                    ChipLabel(selected: true) {
                        ProjectDot(colorHex: project.colorHex)
                        Text(project.name).foregroundStyle(Color(hex: project.colorHex))
                    }
                }
                ChipLabel(selected: session.blocksApps) {
                    Image(systemName: session.blocksApps ? "hand.raised.fill" : "hand.raised.slash")
                    Text(session.blocksApps ? "Blocks apps" : "Tracks only")
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                if session.blocksApps {
                    Label("Blocking until \(until). Stopping the timer doesn't end it; only Emergency Exit does.", systemImage: "lock.fill")
                }
                Label(
                    tracking ? "Tracking now. Stop or switch the timer any time: it's your record."
                        : "Not tracking now. Start it again to count more of the session.",
                    systemImage: tracking ? "record.circle" : "pause.circle"
                )
                Text("The plan itself stays as it is until \(until).")
            }
            .font(SumType.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            if commitment != nil, !tracking {
                Button("Start tracking again") { focus.trackCommitmentAgain() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
    }
}

/// A planned session that is over: what became of it, against the plan, and the ways to set it right (an entry
/// made over the plan, or one of the day's entries counted towards it).
private struct EndedSessionCard: View {
    let occurrence: PlannedOccurrence
    let outcome: PlannedOutcome
    let title: String
    @Bindable var model: CalendarModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardKind(symbol: EventBlock.symbol(outcome.status), title: "Focus session · \(outcome.status.label.lowercased())")
            Text(title)
                .font(SumType.title)
            SpanLine(interval: occurrence.interval)
            VStack(alignment: .leading, spacing: 4) {
                Text(outcome.summary)
                    .font(SumType.body.monospacedDigit())
                if let actual = outcome.actual {
                    Text("Ran \(actual.start.formatted(date: .omitted, time: .shortened)) to \(actual.end.formatted(date: .omitted, time: .shortened))")
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                }
                Text(explanation)
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !attached.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(attached, id: \.id) { record in
                        HStack(spacing: 6) {
                            Image(systemName: "link")
                                .font(SumType.caption)
                            Text("\(FocusEntry.displayTask(of: record) ?? "Entry") · \(record.startDate.formatted(date: .omitted, time: .shortened))")
                                .font(SumType.caption)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Button("Unlink") {
                                PlannedSessionStore.shared.detach(record.id, from: occurrence.session.id, key: occurrence.key)
                                model.selection = nil
                            }
                            .buttonStyle(.borderless)
                            .font(SumType.caption)
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing: 12) {
                if outcome.status != .done {
                    Button("Mark as done") { markDone() }
                        .buttonStyle(.borderedProminent)
                    if !candidates.isEmpty {
                        Menu("Link an entry") {
                            ForEach(candidates, id: \.id) { record in
                                Button("\(FocusEntry.displayTask(of: record) ?? "Entry") · \(record.startDate.formatted(date: .omitted, time: .shortened))–\(record.endDate.formatted(date: .omitted, time: .shortened))") {
                                    PlannedSessionStore.shared.attach(record.id, to: occurrence.session.id, key: occurrence.key)
                                    model.selection = nil
                                }
                            }
                        }
                        .fixedSize()
                    }
                }
                Spacer()
                if occurrence.session.isRecurring {
                    if outcome.status == .missed {
                        Button("Skip this one") {
                            var session = occurrence.session
                            session.skipped.insert(occurrence.key)
                            PlannedSessionStore.shared.update(session)
                            model.selection = nil
                        }
                        .buttonStyle(.borderless)
                    }
                } else {
                    Button("Delete", role: .destructive) {
                        PlannedSessionStore.shared.delete(occurrence.session.id)
                        model.selection = nil
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(SumTheme.negative)
                }
            }
            .font(SumType.body)
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
    }

    private var explanation: String {
        switch outcome.status {
        case .missed: "Nothing ran for it: no Mac was awake with sum. open, and no entry counts towards it. If you did it anyway, mark it as done or link the entry you tracked."
        case .endedEarly: "Ended by Emergency Exit."
        case .partial: "Under 80% of the plan ran. Entries with the same project close by count too."
        default: "What ran: its entry, and entries with the same project within 5 minutes of it."
        }
    }

    private var attached: [ActivityRecord] {
        let ids = Set(occurrence.session.attachedEntries(for: occurrence.key))
        return model.entries.filter { ids.contains($0.id) }
    }

    /// The day's other entries, nearest first: ones not from a plan and not counted already.
    private var candidates: [ActivityRecord] {
        let ids = Set(occurrence.session.attachedEntries(for: occurrence.key))
        let calendar = Calendar.current
        return model.entries
            .filter { calendar.isDate($0.startDate, inSameDayAs: occurrence.start) && $0.endDate > $0.startDate }
            .filter { PlannedLink.parse($0.id) == nil && !ids.contains($0.id) }
            .sorted { abs($0.startDate.timeIntervalSince(occurrence.start)) < abs($1.startDate.timeIntervalSince(occurrence.start)) }
            .prefix(12)
            .map { $0 }
    }

    /// An entry over the plan, under the occurrence's own entry ID, so it counts as the session having run.
    private func markDone() {
        let session = occurrence.session
        let record = RunningEntry(id: occurrence.entryID, start: occurrence.start, taskName: session.taskName, projectID: session.projectID)
            .record(endingAt: occurrence.end, deviceID: DeviceIdentity.currentID, deviceName: DeviceIdentity.currentName,
                    deviceKind: DeviceIdentity.currentKind, categoryID: FocusTimerController.shared.categoryID)
        SumStore.shared.upsertSession(record)
        GoogleCalendarService.shared.scheduleWrite()
        model.selection = nil
    }
}

/// The timer running now, not from a plan.
private struct LiveTimerCard: View {
    let item: CalendarItem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardKind(symbol: "record.circle", title: "Timer running")
            Text(item.title)
                .font(SumType.title)
            Text("Since \(item.interval.start.formatted(date: .omitted, time: .shortened)). Change or stop it from the entry bar; it shows here as an entry once it stops.")
                .font(SumType.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }
}

// MARK: - Google events

/// A Google event, read only: when, where, who made it, guests, the call link and description, the calendar it is
/// in, and "Plan a session here" to plan a focus session at its time (the event itself is never changed).
private struct GoogleEventCard: View {
    let event: GoogleCalendarItem
    @Bindable var model: CalendarModel
    @State private var problem: String?

    private var google: GoogleCalendarService { .shared }

    var body: some View {
        let e = event.event
        let calendar = google.calendar(event.calendar)
        VStack(alignment: .leading, spacing: 12) {
            CardKind(symbol: "calendar", title: calendar?.name ?? "Event", colorHex: event.colorHex)
            Text(e.summary ?? "(No title)")
                .font(SumType.title)
                .fixedSize(horizontal: false, vertical: true)
            if let interval = e.interval() {
                if e.isAllDay {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("All day").font(SumType.body)
                        Text(interval.start.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    SpanLine(interval: interval)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                if let location = e.location, !location.isEmpty {
                    detail("mappin.and.ellipse", location)
                }
                if let link = e.hangoutLink.flatMap(URL.init(string:)) {
                    Link(destination: link) {
                        Label("Join video call", systemImage: "video")
                            .font(SumType.body)
                    }
                }
                if let organizer = e.organizer?.displayName ?? e.organizer?.email ?? e.creator?.email {
                    detail("person", "Created by \(organizer)")
                }
                if let guests = e.attendees, guests.count > 1 {
                    detail("person.2", "\(guests.count) guests")
                }
                if e.transparency == "transparent" {
                    detail("circle.dashed", "Shows as free")
                }
            }
            if let description = e.description, !description.isEmpty {
                Text(description)
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let link = e.htmlLink.flatMap(URL.init(string:)) {
                Link(destination: link) {
                    Label("Open in Google Calendar", systemImage: "arrow.up.right.square")
                        .font(SumType.caption)
                }
            }
            Divider().opacity(0.5)
            trackSection
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
    }

    private func detail(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .font(SumType.body)
            .lineLimit(2)
    }

    /// Other calendars are read-only in sum.: change the event in Google, or plan a session at its time.
    @ViewBuilder
    private var trackSection: some View {
        let e = event.event
        let upcoming = (e.interval()?.start ?? .distantPast) > Date()
        let linkable = upcoming && CalendarSyncRule.isLinkable(e, now: Date())
        let target = google.calendarForNewSessions.flatMap(google.calendar)?.name
        VStack(alignment: .leading, spacing: 6) {
            Button {
                switch google.planSession(from: event) {
                case .success: model.selection = nil
                case .failure(let reason): problem = CalendarGrid.describe(reason)
                }
            } label: {
                Label("Plan a session here", systemImage: "scope")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!linkable)
            Text(linkable
                 ? "A focus session at its time\(target.map { ", in \($0)" } ?? ", in sum. only"). It moves if the event moves; the event itself stays as it is."
                 : (e.isAllDay ? "All-day events can't be planned." : (upcoming ? "Declined or too short to plan." : "Only events still to come can be planned.")))
                .font(SumType.caption)
                .foregroundStyle(SumTheme.faint)
                .fixedSize(horizontal: false, vertical: true)
            if let problem {
                Text(problem)
                    .font(SumType.caption)
                    .foregroundStyle(SumTheme.negative)
            }
        }
    }
}

// MARK: - iPhone

/// The iPhone's calendar: the week as a strip of days, then the chosen day's hours. Tap an empty slot to plan an
/// hour, tap anything for its card (as a sheet).
struct CompactCalendar: View {
    @Bindable var model: CalendarModel

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(model.anchor.formatted(.dateTime.month(.wide).year()))
                    .font(SumType.title)
                Spacer(minLength: 8)
                Button("Today") { model.goToToday() }
                    .font(SumType.body.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(minHeight: 32)
                    .buttonStyle(.sumPress)
                    .disabled(Calendar.current.isDateInToday(model.anchor))
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            HStack(spacing: 4) {
                Button { model.anchor = Calendar.current.date(byAdding: .weekOfYear, value: -1, to: model.anchor) ?? model.anchor } label: {
                    Image(systemName: "chevron.left").frame(width: 30, height: 30)
                }
                    .accessibilityLabel("Previous week")
                ForEach(CalendarLayout.week(containing: model.anchor), id: \.self) { day in
                    let calendar = Calendar.current
                    let isToday = calendar.isDateInToday(day)
                    let isSelected = calendar.isDate(day, inSameDayAs: model.anchor)
                    Button { model.anchor = day } label: {
                        VStack(spacing: 3) {
                            Text(day.formatted(.dateTime.weekday(.narrow)))
                                .font(SumType.micro)
                                .foregroundStyle(.secondary)
                            Text("\(calendar.component(.day, from: day))")
                                .font(SumType.body.weight(isToday || isSelected ? .semibold : .regular).monospacedDigit())
                                .foregroundStyle(isToday ? Color.white : Color.primary)
                                .frame(width: 30, height: 28)
                                .background {
                                    if isToday {
                                        RoundedRectangle.sum(7).fill(CalendarStyle.red)
                                    } else if isSelected {
                                        RoundedRectangle.sum(7).fill(SumTheme.selectedFill)
                                    }
                                }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.sumPress)
                }
                Button { model.anchor = Calendar.current.date(byAdding: .weekOfYear, value: 1, to: model.anchor) ?? model.anchor } label: {
                    Image(systemName: "chevron.right").frame(width: 30, height: 30)
                }
                    .accessibilityLabel("Next week")
            }
            .buttonStyle(.sumPress)
            .padding(.horizontal, 8)
            .animation(SumMotion.snappy, value: model.anchor)
            CalendarGrid(model: model, days: [model.anchor], hourHeight: 52, showsDayHeader: false)
                .background(SumTheme.cardBackground)
        }
        .onAppear { model.mode = .day }
    }
}
