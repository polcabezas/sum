import SwiftUI
import SumCore

/// The daily focus goal and the days it is for. Changing the target hours opens a confirmation sheet where you
/// can apply it from today only or backpropagate it across past scores with a live score-change preview.
struct FocusGoalCard: View {
    @State private var store = FocusGoalStore.shared
    @State private var backfillTarget: BackfillRequest?
    @State private var suggestion: Double?

    private struct BackfillRequest: Identifiable {
        let id = UUID()
        let initialHours: Double
        let defaultScope: FocusGoalBackfillSheet.Choice
    }

    var body: some View {
        let goal = store.goals.current
        SumCard {
            VStack(alignment: .leading, spacing: 14) {
                SectionEyebrow("Focus Goal", trailing: "Same on every device")

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Self.hours(goal.hours)) of focus a day")
                            .font(SumType.headline)
                            .contentTransition(.numericText())
                        Text("Reaching \(Self.hours(goal.hours)), all in deep work, scores 100. Changing it lets you keep past scores or recalculate them.")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Stepper(
                        "Daily focus goal",
                        value: Binding(
                            get: { store.goals.current.hours },
                            set: { next in
                                let clamped = min(FocusGoals.hoursRange.upperBound, max(FocusGoals.hoursRange.lowerBound, next))
                                guard abs(clamped - store.goals.current.hours) >= 0.01 else { return }
                                backfillTarget = BackfillRequest(initialHours: clamped, defaultScope: .todayOnly)
                            }
                        ),
                        in: FocusGoals.hoursRange,
                        step: 0.5
                    )
                    .labelsHidden()
                    .accessibilityValue(Self.hours(goal.hours))
                }

                HStack {
                    Button {
                        backfillTarget = BackfillRequest(initialHours: goal.hours, defaultScope: .days7)
                    } label: {
                        Label("Recalculate past scores…", systemImage: "clock.arrow.circlepath")
                            .font(SumType.caption.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                    Spacer()
                }

                Divider().opacity(0.45)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Active days")
                        .font(SumType.body)
                    WeekdayPicker(selection: Binding(
                        get: { store.goals.current.weekdays },
                        set: { store.set(hours: store.goals.current.hours, weekdays: $0) }
                    ))
                    Text("Other days are inactive: they show everything, but stay out of your averages. Switch a single day with Active or Inactive at the top of the Overview.")
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let suggestion {
                    Divider().opacity(0.45)
                    HStack(spacing: 10) {
                        Text("Your typical active day has \(Self.hours(suggestion)) of focus. Make that your goal?")
                            .font(SumType.body)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Keep \(Self.hours(goal.hours))") {
                            store.dismissSuggestion(suggestion)
                            self.suggestion = nil
                        }
                        .buttonStyle(.bordered)
                        Button("Use \(Self.hours(suggestion))…") {
                            backfillTarget = BackfillRequest(initialHours: suggestion, defaultScope: .todayOnly)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .controlSize(.small)
                    .transition(.opacity)
                }
            }
            .animation(SumMotion.snappy, value: goal)
            .animation(SumMotion.snappy, value: suggestion)
        }
        .task(id: store.goals) { suggestion = await store.suggestion() }
        .sheet(item: $backfillTarget) { request in
            FocusGoalBackfillSheet(initialHours: request.initialHours, defaultChoice: request.defaultScope) {
                backfillTarget = nil
                suggestion = nil
            }
        }
    }

    static func hours(_ hours: Double) -> String {
        DurationFormatting.compact(hours * 3600)
    }
}

// MARK: - Backpropagation Sheet with Live Score Impact Preview

/// Lets the user decide whether a new focus goal applies from today only or backpropagates across past scores
/// (7d, 14d, 30d, 3m, 6m, 1y, all data, or a custom date), showing the exact Focus Score change before committing.
private struct FocusGoalBackfillSheet: View {
    let onDone: () -> Void

    @State private var store = FocusGoalStore.shared
    @State private var targetHours: Double
    @State private var selectedChoice: Choice
    @State private var customDate: Date
    @State private var tallies: [DayTally]?
    @State private var showAllDays = false
    @Environment(\.dismiss) private var dismiss

    enum Choice: String, CaseIterable, Identifiable {
        case todayOnly, days7, days14, days30, months3, months6, year1, allData, custom

        var id: String { rawValue }

        var title: String {
            switch self {
            case .todayOnly: return "Today only"
            case .days7: return "7 days"
            case .days14: return "14 days"
            case .days30: return "30 days"
            case .months3: return "3 months"
            case .months6: return "6 months"
            case .year1: return "1 year"
            case .allData: return "All data"
            case .custom: return "Custom date"
            }
        }

        func scope(customDate: Date) -> GoalBackfillScope {
            switch self {
            case .todayOnly: return .todayOnly
            case .days7: return .days7
            case .days14: return .days14
            case .days30: return .days30
            case .months3: return .months3
            case .months6: return .months6
            case .year1: return .year1
            case .allData: return .allData
            case .custom: return .custom(customDate)
            }
        }
    }

    init(initialHours: Double, defaultChoice: Choice = .todayOnly, onDone: @escaping () -> Void) {
        self.onDone = onDone
        _targetHours = State(initialValue: initialHours)
        _selectedChoice = State(initialValue: defaultChoice)
        let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        _customDate = State(initialValue: weekAgo)
    }

    private var currentHours: Double { store.goals.current.hours }
    private var scope: GoalBackfillScope { selectedChoice.scope(customDate: customDate) }
    private var today: Date { Calendar.current.startOfDay(for: Date()) }

    private var earliestDate: Date {
        if let first = tallies?.first?.start { return min(first, today) }
        return Calendar.current.date(byAdding: .year, value: -3, to: today) ?? today
    }

    private var impact: FocusGoalImpact? {
        guard let tallies else { return nil }
        let before = store.goals
        let after = before.applyingHours(targetHours, scope: scope)
        return FocusGoalImpact.compute(days: tallies, before: before, after: after, scope: scope)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                goalRow
                scopeSection
                impactSection
                footer
            }
            .padding(20)
        }
        #if os(macOS)
        .frame(width: 480)
        .frame(minHeight: 480, maxHeight: 680)
        #else
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .hidesTouchScrollBars()
        #endif
        .background(SumTheme.canvasBackground)
        .task {
            let loaded = await store.loadDailyTalliesForImpact()
            tallies = loaded
            if let first = loaded.first?.start, customDate < first { customDate = min(first, today) }
        }
    }

    // MARK: - Header & Goal Stepper

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Apply Focus Goal")
                .font(SumType.title)
            Text("Choose whether past Focus Scores keep their previous target or recalculate with the new standard.")
                .font(SumType.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var goalRow: some View {
        SumCard(padding: 14) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Daily target")
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        if abs(targetHours - currentHours) >= 0.01 {
                            Text(FocusGoalCard.hours(currentHours))
                                .foregroundStyle(.secondary)
                            Image(systemName: "arrow.right")
                                .font(SumType.caption)
                                .foregroundStyle(SumTheme.faint)
                        }
                        Text(FocusGoalCard.hours(targetHours))
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.accentColor)
                    }
                    .font(SumType.headline)
                    .contentTransition(.numericText())
                }
                Spacer(minLength: 8)
                Stepper("Target hours", value: $targetHours, in: FocusGoals.hoursRange, step: 0.5)
                    .labelsHidden()
            }
        }
    }

    // MARK: - Backpropagation Scope

    private var scopeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionEyebrow("Recalculate past scores")

            FlowLayout(spacing: 8) {
                ForEach(Choice.allCases) { choice in
                    choicePill(choice)
                }
            }

            if selectedChoice == .custom {
                HStack(spacing: 10) {
                    Text("Recalculate from")
                        .font(SumType.body)
                        .foregroundStyle(.secondary)
                    DatePicker("From date", selection: $customDate, in: earliestDate...today, displayedComponents: .date)
                        .labelsHidden()
                        #if os(macOS)
                        .datePickerStyle(.field)
                        #endif
                    Spacer()
                }
                .padding(.top, 2)
                .transition(.opacity)
            }

            Text(scopeDescription)
                .font(SumType.caption)
                .foregroundStyle(.secondary)
        }
        .animation(SumMotion.snappy, value: selectedChoice)
    }

    private func choicePill(_ choice: Choice) -> some View {
        let isSelected = selectedChoice == choice
        return Button {
            withAnimation(SumMotion.snappy) {
                selectedChoice = choice
                showAllDays = false
            }
        } label: {
            Text(choice.title)
                .font(SumType.caption.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule(style: .continuous).fill(isSelected ? Color.accentColor : SumTheme.cardBackground))
                .overlay {
                    if !isSelected {
                        Capsule(style: .continuous).strokeBorder(SumTheme.edge, lineWidth: 1)
                    }
                }
        }
        .buttonStyle(.sumPress)
    }

    private var scopeDescription: String {
        switch selectedChoice {
        case .todayOnly:
            return "Only today and future days will use \(FocusGoalCard.hours(targetHours)). Past scores stay unchanged."
        case .allData:
            return "Recalculates every scored day in your history using \(FocusGoalCard.hours(targetHours))."
        default:
            let from = scope.startDate() ?? today
            return "Recalculates scored days from \(from.formatted(date: .abbreviated, time: .omitted)) through today using \(FocusGoalCard.hours(targetHours))."
        }
    }

    // MARK: - Live Score Impact Preview

    private var impactSection: some View {
        SumCard(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                SectionEyebrow("Score impact preview")

                if let impact {
                    if impact.days.isEmpty {
                        Text(selectedChoice == .todayOnly
                             ? "No focus tracked yet today. Pick a past range above to preview how earlier scores would shift."
                             : "No scored days in this range yet.")
                            .font(SumType.body)
                            .foregroundStyle(.secondary)
                    } else {
                        impactSummary(impact)

                        Divider().opacity(0.45)
                        let visibleDays = showAllDays ? impact.days : Array(impact.days.prefix(8))
                        VStack(spacing: 6) {
                            ForEach(visibleDays) { day in
                                dayRow(day)
                            }
                            if impact.days.count > 8 {
                                Button(showAllDays ? "Show fewer days" : "Show all \(impact.days.count) days") {
                                    withAnimation(SumMotion.snappy) { showAllDays.toggle() }
                                }
                                .buttonStyle(.borderless)
                                .font(SumType.caption.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 2)
                            }
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        InlineLoader("Calculating score impact…")
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private func impactSummary(_ impact: FocusGoalImpact) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let before = impact.averageBefore, let after = impact.averageAfter {
                    let hasInactive = impact.days.contains { !$0.isActive }
                    let hasActive = impact.days.contains { $0.isActive }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(impact.days.count == 1 ? "Score" : (hasActive && hasInactive ? "Active-day average" : "Average score"))
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Text("\(Int(before.rounded()))")
                                .foregroundStyle(.secondary)
                            Image(systemName: "arrow.right")
                                .font(SumType.caption)
                                .foregroundStyle(SumTheme.faint)
                            Text("\(Int(after.rounded()))")
                                .fontWeight(.bold)
                        }
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    }

                    if let delta = impact.averageDelta {
                        let rounded = Int(delta.rounded())
                        deltaPill(rounded, unit: "pts")
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(impact.days.count) \(impact.days.count == 1 ? "day" : "days")")
                        .font(SumType.headline)
                        .monospacedDigit()
                    Text(breakdownText(impact))
                        .font(SumType.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let biggest = impact.largestShift {
                let sign = biggest.delta > 0 ? "+" : "−"
                Text("Largest single-day shift: \(sign)\(abs(biggest.delta)) pts on \(Self.dayTitle(biggest.start)) (\(biggest.oldScore) → \(biggest.newScore)).")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
            } else if impact.changedCount == 0 {
                Text("All \(impact.days.count) \(impact.days.count == 1 ? "day keeps" : "days keep") the same score under \(FocusGoalCard.hours(targetHours)).")
                    .font(SumType.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func breakdownText(_ impact: FocusGoalImpact) -> String {
        var parts: [String] = []
        if impact.increasedCount > 0 { parts.append("\(impact.increasedCount) higher") }
        if impact.decreasedCount > 0 { parts.append("\(impact.decreasedCount) lower") }
        if impact.unchangedCount > 0 { parts.append("\(impact.unchangedCount) same") }
        return parts.joined(separator: " · ")
    }

    private func dayRow(_ day: FocusGoalImpact.DayDiff) -> some View {
        let status = DayStatus(isActive: day.isActive)
        return HStack(spacing: 8) {
            Image(systemName: status.symbol)
                .font(.system(size: status == .active ? 8.5 : 10, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(status.color))
                .help(status.title)
                .accessibilityLabel(status.title)
            Text(Self.dayTitle(day.start))
                .font(SumType.caption.weight(.medium))
                .foregroundStyle(day.isActive ? .primary : .secondary)
                .frame(minWidth: 76, alignment: .leading)
            Text(DurationFormatting.compact(day.focusSeconds))
                .font(SumType.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                Text("\(day.oldScore)")
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                    .font(.system(size: 9))
                    .foregroundStyle(SumTheme.faint)
                Text("\(day.newScore)")
                    .fontWeight(.semibold)
            }
            .font(SumType.caption.monospacedDigit())
            deltaPill(day.delta, unit: nil)
                .frame(minWidth: 42, alignment: .trailing)
        }
    }

    private func deltaPill(_ delta: Int, unit: String?) -> some View {
        let color: Color = delta > 0 ? SumTheme.positive : (delta < 0 ? SumTheme.negative : .secondary)
        let text: String = {
            if delta == 0 { return "0" }
            let sign = delta > 0 ? "+" : "−"
            return unit.map { "\(sign)\(abs(delta)) \($0)" } ?? "\(sign)\(abs(delta))"
        }()
        return Text(text)
            .font(SumType.micro.weight(.bold).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule(style: .continuous).fill(color.opacity(0.14)))
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            Button("Cancel") {
                dismiss()
                onDone()
            }
            .keyboardShortcut(.cancelAction)
            Spacer()
            Button(applyButtonTitle) {
                store.applyHours(targetHours, scope: scope)
                dismiss()
                onDone()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .disabled(wouldBeNoOp)
        }
    }

    private var wouldBeNoOp: Bool {
        let after = store.goals.applyingHours(targetHours, scope: scope)
        return after.history == store.goals.history
    }

    private var applyButtonTitle: String {
        switch selectedChoice {
        case .todayOnly: return "Apply from Today"
        case .allData: return "Apply to All Data"
        case .custom: return "Apply from \(customDate.formatted(.dateTime.day().month(.abbreviated)))"
        default: return "Apply to \(selectedChoice.title)"
        }
    }

    private static func dayTitle(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}
