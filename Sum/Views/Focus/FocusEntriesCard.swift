import SwiftUI
import SumCore

/// The entries list's pieces, as in Toggl: a card per day with its total, repeats of a task and project on a
/// day folded into one row with a count (click to open it), a play button to continue an entry, and editing.
/// The Timeline's Entries view shows them for the days it covers.

// MARK: - A day

/// A day's card, as in Toggl: the day and its total, then its entries with a hairline between each.
struct EntryDayCard: View {
    let day: FocusEntryDay

    var body: some View {
        SumCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(SumType.headline)
                    Spacer(minLength: 8)
                    Text(FocusEntryBar.clock(day.duration))
                        .font(SumType.numeric)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.top, 13)
                .padding(.bottom, 11)
                ForEach(day.groups) { group in
                    Hairline()
                    EntryGroupRows(group: group)
                        .padding(.vertical, 3)
                }
            }
            // Rows wash on hover 8 pt in from the card's edge, their text in line with the header's.
            .padding(.horizontal, 8)
            .padding(.bottom, 5)
        }
    }

    private var title: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day.day) { return "Today" }
        if calendar.isDateInYesterday(day.day) { return "Yesterday" }
        return day.day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

/// A divider between a day's rows, in line with their text.
private struct Hairline: View {
    var body: some View {
        Rectangle()
            .fill(SumTheme.hairline)
            .frame(height: 1)
            .padding(.horizontal, 8)
            .accessibilityHidden(true)
    }
}

/// One row per task and project on a day; with a count when there are several, opening to show each.
private struct EntryGroupRows: View {
    let group: FocusEntryGroup
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if group.count > 1 {
                EntryRow(
                    task: group.task,
                    projectID: group.projectID,
                    duration: group.duration,
                    record: nil,
                    learning: group.entries.first?.learning,
                    count: group.count,
                    expanded: expanded
                ) {
                    withAnimation(SumMotion.snappy) { expanded.toggle() }
                }
                if expanded {
                    ForEach(group.entries) { entry in
                        EntryRow(task: group.task, projectID: group.projectID, duration: entry.duration, record: entry, isChild: true)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            } else if let entry = group.entries.first {
                EntryRow(task: group.task, projectID: group.projectID, duration: entry.duration, record: entry)
            }
        }
    }
}

/// A row: count, task and project, device, time, play on hover, duration. Clicking a single entry edits it.
private struct EntryRow: View {
    let task: String?
    let projectID: String?
    let duration: TimeInterval
    /// The entry itself; nil for a folded group's row.
    let record: ActivityRecord?
    /// What a folded group's latest entry used for learning, to continue with.
    let learning: [String]?
    var count = 1
    var expanded = false
    var isChild = false
    var onToggle: (() -> Void)?

    @State private var hovered = false
    @State private var editing = false

    init(task: String?, projectID: String?, duration: TimeInterval, record: ActivityRecord?, learning: [String]? = nil, count: Int = 1,
         expanded: Bool = false, isChild: Bool = false, onToggle: (() -> Void)? = nil) {
        self.task = task
        self.projectID = projectID
        self.duration = duration
        self.record = record
        self.learning = learning
        self.count = count
        self.expanded = expanded
        self.isChild = isChild
        self.onToggle = onToggle
    }

    private var project: ProjectDescriptor? { FocusEntryStore.shared.project(projectID) }

    private var showsPlay: Bool {
        #if os(iOS)
        !isChild
        #else
        hovered && !isChild
        #endif
    }

    var body: some View {
        HStack(spacing: 10) {
            if count > 1 {
                Text("\(count)")
                    .font(SumType.caption.weight(.semibold).monospacedDigit())
                    .frame(minWidth: 22, minHeight: 22)
                    .background(RoundedRectangle.sum(6).fill(expanded ? SumTheme.selectedFill : .clear))
                    .overlay(RoundedRectangle.sum(6).strokeBorder(SumTheme.hairline, lineWidth: 1))
            }
            VStack(alignment: .leading, spacing: 2) {
                if isChild, let record {
                    Text(Self.range(record))
                        .font(SumType.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text(task ?? "No description")
                        .font(SumType.body)
                        .foregroundStyle(task == nil ? Color.secondary : Color.primary)
                        .lineLimit(1)
                    if let project {
                        HStack(spacing: 5) {
                            ProjectDot(colorHex: project.colorHex, size: 6)
                            Text(project.name)
                                .font(SumType.caption)
                                .foregroundStyle(Color(hex: project.colorHex))
                                .lineLimit(1)
                        }
                    }
                }
            }
            if let names = record?.learning {
                Label(names.joined(separator: ", "), systemImage: "book.fill")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityLabel("Learning with \(names.joined(separator: ", "))")
            }
            Spacer(minLength: 8)
            if let record, record.deviceID != DeviceIdentity.currentID {
                Image(systemName: record.deviceKind.symbolName)
                    .font(SumType.caption)
                    .foregroundStyle(SumTheme.faint)
                    .accessibilityLabel("On \(record.deviceName)")
            }
            if !isChild, count == 1, let record {
                Text(Self.range(record))
                    .font(SumType.caption.monospacedDigit())
                    .foregroundStyle(SumTheme.faint)
            }
            if showsPlay {
                Button {
                    withAnimation(SumMotion.smooth) {
                        FocusComposer.shared.continueEntry(task: task, projectID: projectID, learning: learning ?? record?.learning, offScreen: record?.offScreenConfirmed)
                    }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(SumTheme.subtleFill))
                        .contentShape(Circle())
                }
                .buttonStyle(.sumPress)
                .hoverTip { Text("Continue this entry") }
                .accessibilityLabel("Continue \(task ?? "this entry")")
                .transition(.opacity)
            }
            Text(FocusEntryBar.clock(duration))
                .font(SumType.numeric)
                .frame(minWidth: 62, alignment: .trailing)
        }
        .padding(.leading, isChild ? 40 : 8)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(RoundedRectangle.sum(SumTheme.compactRadius).fill(hovered ? SumTheme.subtleFill : .clear))
        .contentShape(RoundedRectangle.sum(SumTheme.compactRadius))
        .onHover { hovered = $0 }
        .animation(SumMotion.snappy, value: hovered)
        .onTapGesture(perform: tap)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(record == nil ? (expanded ? "Hide the entries" : "Show the \(count) entries") : "Edit this entry")
        .accessibilityAction(named: "Continue this entry") {
            FocusComposer.shared.continueEntry(task: task, projectID: projectID, learning: learning ?? record?.learning, offScreen: record?.offScreenConfirmed)
        }
        #if os(iOS)
        .sheet(isPresented: $editing) {
            if let record {
                PastEntrySheet(record: record) { editing = false }
            }
        }
        #else
        .popover(isPresented: $editing, arrowEdge: .bottom) {
            if let record {
                EntryEditor(record: record) { editing = false }
            }
        }
        #endif
    }

    private func tap() {
        if record == nil {
            onToggle?()
        } else {
            editing = true
        }
    }

    static func range(_ record: ActivityRecord) -> String {
        "\(record.startDate.formatted(date: .omitted, time: .shortened)) – \(record.endDate.formatted(date: .omitted, time: .shortened))"
    }
}

// MARK: - Editing

/// Task, project, explicit start & end dates/times, Off-screen toggle, and Delete.
/// On iPhone/iPad, delegates to the full Toggl-style `PastEntrySheet` with the interactive dial.
struct EntryEditor: View {
    let record: ActivityRecord
    let onDone: () -> Void

    @State private var task = ""
    @State private var projectID: String?
    @State private var learning: [String] = []
    @State private var offScreen = false
    @State private var start = Date()
    @State private var end = Date()
    @State private var showingProjects = false
    @State private var confirmingDelete = false
    @State private var problem: String?

    var body: some View {
        #if os(iOS)
        PastEntrySheet(record: record, onDone: onDone)
        #else
        macEditor
        #endif
    }

    private var macEditor: some View {
        VStack(alignment: .leading, spacing: 12) {
            if record.deviceID != DeviceIdentity.currentID {
                Label("Tracked on \(record.deviceName). Changes sync to it.", systemImage: record.deviceKind.symbolName)
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
            }
            TextField("What did you work on?", text: $task)
                .textFieldStyle(.plain)
                .font(SumType.headline)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(SumTheme.subtleFill, in: RoundedRectangle.sum(SumTheme.compactRadius))
                .onSubmit(save)

            HStack(spacing: 8) {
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

                Button {
                    offScreen.toggle()
                } label: {
                    ChipLabel(selected: offScreen) {
                        Image(systemName: offScreen ? "book.closed.fill" : "book.closed")
                            .foregroundStyle(offScreen ? CategoryKind.learning.tintColor : .secondary)
                        Text("Off-screen")
                    }
                }
                .buttonStyle(.sumPress)
                .hoverTip { Text("Counts screen-less gaps inside this entry as focus (reading, paper, whiteboard)") }
            }

            LearningAppsEditor(names: $learning)

            // Explicit Start & End dates + times: never hides an overnight end date so pulling an overnight entry
            // back onto its start day is always unambiguous, and never allows ending in the future.
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Start")
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .leading)
                    DatePicker("Start", selection: $start, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        #if os(macOS)
                        .datePickerStyle(.stepperField)
                        #endif
                }
                HStack(spacing: 8) {
                    Text("End")
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .leading)
                    DatePicker("End", selection: $end, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        #if os(macOS)
                        .datePickerStyle(.stepperField)
                        #endif
                    Spacer(minLength: 4)
                    Text(FocusEntryBar.clock(max(0, end.timeIntervalSince(start))))
                        .font(SumType.numeric)
                        .foregroundStyle(.secondary)
                }
            }

            if let problem {
                Text(problem)
                    .font(SumType.caption)
                    .foregroundStyle(SumTheme.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button(confirmingDelete ? "Delete entry?" : "Delete", role: .destructive) {
                    if confirmingDelete {
                        FocusEntryStore.shared.deleteEntry(id: record.id)
                        onDone()
                    } else {
                        withAnimation(SumMotion.snappy) { confirmingDelete = true }
                    }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(SumTheme.negative)
                Spacer()
                Button("Cancel", action: onDone)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .font(SumType.body)
        }
        .padding(16)
        .frame(width: 350, alignment: .leading)
        .onAppear {
            task = record.taskName ?? FocusEntry.displayTask(of: record) ?? ""
            projectID = record.projectID
            learning = record.learning ?? []
            offScreen = record.offScreenConfirmed == true
            start = record.startDate
            end = min(record.endDate, Date())
        }
    }

    private func save() {
        let now = Date()
        guard end <= now.addingTimeInterval(1) else {
            problem = "An entry can't end in the future."
            return
        }
        guard end > start else {
            problem = "The end has to come after the start."
            return
        }
        let proposed = DateInterval(start: start, end: min(end, now))
        guard FocusEntryStore.shared.updateEntry(id: record.id, task: task, projectID: projectID, learning: learning, offScreen: offScreen, interval: proposed) != nil else {
            problem = "Another entry already covers that time."
            return
        }
        onDone()
    }
}
