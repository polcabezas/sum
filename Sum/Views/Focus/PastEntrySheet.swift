import SwiftUI
import SumCore

/// Toggl-style full sheet for editing a completed focus entry on iPhone & iPad (or adjusting the end time of a
/// stale running timer on any platform). Replicates Toggl Track's `Edit duration` layout:
/// - Circular ✕ / ✓ header
/// - Large duration, task title, project, learning apps, and Off-screen chip
/// - Side-by-side Start & End pills showing **both Day and Time** (each independently editable)
/// - `SET TO LAST STOP TIME` and `ROUND STOP TIME`
/// - Interactive 60-minute `DurationDialView` with Play (`▶`), Stop (`■`), opposite-vertex slide (`•`), and `ROUND DURATION`
struct PastEntrySheet: View {
    enum Mode {
        case existing(ActivityRecord)
        case adjustRunning(entry: RunningEntry, suggestedEnd: Date)
    }

    let mode: Mode
    let onDone: () -> Void

    @State private var task: String
    @State private var projectID: String?
    @State private var learning: [String]
    @State private var offScreen: Bool
    @State private var start: Date
    @State private var end: Date
    @State private var editingField: TimeField?
    @State private var showingProjects = false
    @State private var confirmingDelete = false
    @State private var problem: String?

    private enum TimeField: Equatable {
        case start
        case end
    }

    private var store: FocusEntryStore { .shared }

    init(record: ActivityRecord, onDone: @escaping () -> Void) {
        self.mode = .existing(record)
        self.onDone = onDone
        _task = State(initialValue: record.taskName ?? FocusEntry.displayTask(of: record) ?? "")
        _projectID = State(initialValue: record.projectID)
        _learning = State(initialValue: record.learning ?? [])
        _offScreen = State(initialValue: record.offScreenConfirmed == true)
        _start = State(initialValue: record.startDate)
        _end = State(initialValue: min(record.endDate, Date()))
    }

    init(adjusting entry: RunningEntry, suggestedEnd: Date, onDone: @escaping () -> Void) {
        self.mode = .adjustRunning(entry: entry, suggestedEnd: suggestedEnd)
        self.onDone = onDone
        _task = State(initialValue: entry.taskName ?? "")
        _projectID = State(initialValue: entry.projectID)
        _learning = State(initialValue: entry.learning ?? [])
        _offScreen = State(initialValue: entry.offScreen == true)
        _start = State(initialValue: entry.start)
        let now = Date()
        let safeEnd = min(now, max(entry.start.addingTimeInterval(60), suggestedEnd))
        _end = State(initialValue: safeEnd)
    }

    private var existingID: String? {
        if case .existing(let r) = mode { return r.id }
        return nil
    }

    private var excludedIDForLastStop: String? {
        switch mode {
        case .existing(let r): return r.id.hasPrefix("focus-") ? String(r.id.dropFirst(6)) : r.id
        case .adjustRunning(let e, _): return e.id
        }
    }

    private var lastStop: Date? {
        store.latestEntryEnd(before: start, excluding: excludedIDForLastStop)
    }

    private var minStart: Date {
        lastStop ?? start.addingTimeInterval(-7 * 86_400)
    }

    private var maxEnd: Date { Date() }

    private var projectAccent: Color {
        if let hex = store.project(projectID)?.colorHex { return Color(hex: hex) }
        return .accentColor
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                VStack(alignment: .leading, spacing: 6) {
                    Text(FocusEntryBar.clock(max(0, end.timeIntervalSince(start))))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()

                    TextField("What did you work on?", text: $task)
                        .textFieldStyle(.plain)
                        .font(.system(size: 20, weight: .medium))
                        .onSubmit(save)
                }

                chips

                editDurationCard

                if let problem {
                    Text(problem)
                        .font(SumType.caption)
                        .foregroundStyle(SumTheme.negative)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if case .existing = mode {
                    deleteButton
                }
            }
            .padding(20)
            .fitsPageWidth()
        }
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        .hidesTouchScrollBars()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        #else
        .frame(width: 420, height: 640)
        #endif
        .background(SumTheme.canvasBackground)
        .sheet(isPresented: $showingProjects) {
            NavigationStack {
                ProjectPicker(selected: projectID, width: nil) { id in
                    projectID = id
                    if let p = store.project(id), p.defaultsOffScreen { offScreen = true }
                    showingProjects = false
                }
                .padding(.horizontal, 16)
                .navigationTitle("Project")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showingProjects = false } }
                }
            }
            #if os(iOS)
            .presentationDetents([.medium, .large])
            #else
            .frame(width: 320, height: 380)
            #endif
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            circleButton("xmark", fill: SumTheme.selectedFill, tint: .primary, label: "Cancel", action: onDone)
            Spacer()
            circleButton("checkmark", fill: projectAccent, tint: .white, label: "Save", action: save)
        }
    }

    private func circleButton(_ symbol: String, fill: Color, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 50, height: 50)
                .background(Circle().fill(fill))
        }
        .buttonStyle(.sumPress)
        .accessibilityLabel(label)
    }

    // MARK: - Chips

    private var chips: some View {
        FlowLayout(spacing: 10) {
            Button { showingProjects = true } label: {
                if let project = store.project(projectID) {
                    chip(selected: true) {
                        ProjectDot(colorHex: project.colorHex, size: 9)
                        Text(project.name).foregroundStyle(Color(hex: project.colorHex))
                    }
                } else {
                    chip { Text("@ Add a project") }
                }
            }
            .buttonStyle(.sumPress)

            Button {
                withAnimation(SumMotion.snappy) { offScreen.toggle() }
            } label: {
                chip(selected: offScreen) {
                    Image(systemName: offScreen ? "book.closed.fill" : "book.closed")
                        .foregroundStyle(offScreen ? CategoryKind.learning.tintColor : .secondary)
                    Text("Off-screen")
                }
            }
            .buttonStyle(.sumPress)
            .accessibilityValue(offScreen ? "On" : "Off")

            if case .existing = mode {
                LearningAppsEditor(names: $learning)
            }
        }
    }

    private func chip<Content: View>(selected: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6, content: content)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? SumTheme.selectedFill : .clear))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(SumTheme.faint.opacity(0.45), lineWidth: 1))
    }

    // MARK: - Edit duration card (matching Toggl screenshot 2)

    private var editDurationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Edit duration", systemImage: "clock")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    dateTimePill(date: start, active: editingField == .start, label: "Start") {
                        withAnimation(SumMotion.snappy) { editingField = editingField == .start ? nil : .start }
                    }
                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    dateTimePill(date: end, active: editingField == .end, label: "End") {
                        withAnimation(SumMotion.snappy) { editingField = editingField == .end ? nil : .end }
                    }
                }

                HStack {
                    if let lastStop, abs(lastStop.timeIntervalSince(start)) > 30, lastStop < end {
                        Button("SET TO LAST STOP TIME") {
                            withAnimation(SumMotion.snappy) { start = lastStop }
                        }
                        .font(.system(size: 12, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(projectAccent)
                        .buttonStyle(.sumPress)
                    }
                    Spacer(minLength: 8)
                    Button("ROUND STOP TIME") {
                        roundStopTime()
                    }
                    .font(.system(size: 12, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(projectAccent)
                    .buttonStyle(.sumPress)
                }

                if editingField == .start {
                    DatePicker("Start", selection: startBinding, in: minStart...max(minStart, end.addingTimeInterval(-60)), displayedComponents: [.date, .hourAndMinute])
                        #if os(iOS)
                        .datePickerStyle(.wheel)
                        #else
                        .datePickerStyle(.stepperField)
                        #endif
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                        .transition(.opacity)
                } else if editingField == .end {
                    DatePicker("End", selection: endBinding, in: start.addingTimeInterval(60)...max(start.addingTimeInterval(60), maxEnd), displayedComponents: [.date, .hourAndMinute])
                        #if os(iOS)
                        .datePickerStyle(.wheel)
                        #else
                        .datePickerStyle(.stepperField)
                        #endif
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                        .transition(.opacity)
                }

                DurationDialView(
                    start: startBinding,
                    end: endBinding,
                    isRunning: false,
                    minStart: minStart,
                    maxEnd: maxEnd,
                    accent: projectAccent
                ) {
                    withAnimation(SumMotion.snappy) { editingField = editingField == .end ? nil : .end }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(SumTheme.cardBackground))
        }
    }

    private func dateTimePill(date: Date, active: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(Self.dayLabel(date))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Text(BlockingStatus.time(date))
                    .monospacedDigit()
            }
            .font(.system(size: 16, weight: .medium))
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(SumTheme.subtleFill))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(active ? projectAccent : SumTheme.inputBorder, lineWidth: active ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label), \(Self.dayLabel(date)) \(BlockingStatus.time(date))")
    }

    private var startBinding: Binding<Date> {
        Binding {
            start
        } set: { newStart in
            let upper = max(minStart, end.addingTimeInterval(-1))
            start = min(max(newStart, minStart), upper)
        }
    }

    private var endBinding: Binding<Date> {
        Binding {
            end
        } set: { newEnd in
            let lower = min(maxEnd, start.addingTimeInterval(1))
            end = min(max(newEnd, lower), maxEnd)
        }
    }

    private func roundStopTime() {
        let step: TimeInterval = 5 * 60
        let rounded = Date(timeIntervalSince1970: (end.timeIntervalSince1970 / step).rounded() * step)
        let clamped = min(max(rounded, start.addingTimeInterval(60)), maxEnd)
        withAnimation(SumMotion.snappy) { end = clamped }
    }

    private var deleteButton: some View {
        Button(confirmingDelete ? "Delete entry for good?" : "Delete entry", role: .destructive) {
            if confirmingDelete, let id = existingID {
                store.deleteEntry(id: id)
                onDone()
            } else {
                withAnimation(SumMotion.snappy) { confirmingDelete = true }
            }
        }
        .font(.system(size: 16, weight: .medium))
        .foregroundStyle(SumTheme.negative)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    private func save() {
        let now = Date()
        guard end <= now.addingTimeInterval(1) else {
            problem = "An entry can't end in the future."
            return
        }
        guard end.timeIntervalSince(start) >= 1 else {
            problem = "The end has to come after the start."
            return
        }
        switch mode {
        case .existing(let record):
            let proposed = DateInterval(start: start, end: min(end, now))
            guard store.updateEntry(id: record.id, task: task, projectID: projectID, learning: learning, offScreen: offScreen, interval: proposed) != nil else {
                problem = "Another entry already covers that time."
                return
            }
            onDone()
        case .adjustRunning:
            let focus = FocusTimerController.shared
            if focus.isRunning {
                focus.relabel(task: task, projectID: projectID)
                if let current = focus.entryStart, abs(current.timeIntervalSince(start)) > 1 {
                    focus.moveEntryStart(to: start)
                }
                focus.resolveStaleEnd(at: min(end, now), offScreenConfirmed: offScreen)
            }
            onDone()
        }
    }

    static func dayLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}
