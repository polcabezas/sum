import SwiftUI
import SumCore

/// Whether a day counts towards averages and normal ranges.
enum DayStatus {
    case active, inactive

    init(isActive: Bool) { self = isActive ? .active : .inactive }

    var title: String { self == .active ? "Active" : "Inactive" }
    var color: Color { self == .active ? SumTheme.positive : SumTheme.inactiveDay }
    var symbol: String { self == .active ? "laptopcomputer" : "figure.mind.and.body" }
}

extension SumTheme {
    static let inactiveDay = Color(hex: "#8E8E93")
}

/// "● Active" in the Overview's header: the shown day's status. Clicking flips it.
struct DayStatusButton: View {
    let day: Date
    var isCompact = false
    @State private var hovered = false
    /// What was clicked, shown at once and saved when the word has turned over: saving recomputes the page, which
    /// would stall the animation.
    @State private var clicked: Choice?
    @State private var saving: Task<Void, Never>?

    private struct Choice: Equatable {
        var day: Date
        var isActive: Bool
    }

    private var store: FocusGoalStore { .shared }

    var body: some View {
        let isActive = clicked.flatMap { $0.day == day ? $0.isActive : nil } ?? store.goals.isActive(day)
        let status = DayStatus(isActive: isActive)
        Button {
            choose(!isActive)
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(status.color)
                    .shadow(color: isActive ? DayStatus.active.color.opacity(0.85) : .clear, radius: 2.5)
                    .shadow(color: isActive ? DayStatus.active.color.opacity(0.55) : .clear, radius: 6)
                    .frame(width: 6.5, height: 6.5)
                Text(status.title)
                    .id(status.title)
                    .transition(.opacity)
            }
            .font(SumType.headline)
            .foregroundStyle(hovered ? Color.primary : Color.secondary)
            .padding(.horizontal, isCompact ? 11 : 13)
            .frame(height: 31)
            .contentShape(Capsule())
            .sumGlassCapsule(clear: true, interactive: true)
            .animation(SumMotion.snappy, value: isActive)
            .animation(SumMotion.snappy, value: hovered)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .fixedSize()
        .hoverTip {
            Text(isActive ? "This day counts towards your averages. Click to leave it out" : "This day is shown but stays out of your averages. Click to count it")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Day status")
        .accessibilityValue(status.title)
        .accessibilityHint(isActive ? "Leaves this day out of your averages" : "Counts this day in your averages")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { choose(!isActive) }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: isActive)
        #endif
    }
}

private extension DayStatusButton {
    func choose(_ isActive: Bool) {
        // One for another day is saved now; one for this day gives way to the new click.
        if let clicked, clicked.day != day { store.setActive(clicked.isActive, on: clicked.day) }
        saving?.cancel()
        let day = day
        clicked = Choice(day: day, isActive: isActive)
        saving = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            store.setActive(isActive, on: day)
            clicked = nil
        }
    }
}
