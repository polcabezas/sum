#if os(macOS)
import SwiftUI
import SumCore

/// The idle prompt: how long you were gone, the running entry if there is one, and what to do with the time.
/// While the block is locked, only the choices that keep it running are offered, and it says why.
struct IdlePromptView: View {
    let since: Date
    let until: Date
    /// nil when no timer runs: the question is about tracking alone, and its time has ended.
    let entry: RunningEntry?
    let project: ProjectDescriptor?
    /// The app or site in front when you left.
    let left: String?
    /// When committed blocking lifts, while it is on: it holds whatever is chosen here.
    let lockedUntil: Date?
    let onChoice: (IdleChoice) -> Void

    var body: some View {
        // The entry is always free; only blocking is committed.
        let choices = (entry == nil ? IdleChoice.withoutEntry : IdleChoice.offered(locked: false)).filter { $0 != .keep || entry != nil || left != nil }
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("You were gone from \(Self.time(since)) to \(Self.time(until))")
                    .font(SumType.body)
                    .foregroundStyle(.secondary)
                counter(until)
            }
            if let entry { card(entry) }
            if let lockedUntil {
                Label {
                    Text("Blocking stays on until \(EndTime.text(lockedUntil)) whatever you choose here. Only Emergency Exit ends it sooner.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lock.fill")
                }
                .font(SumType.caption)
                .foregroundStyle(.secondary)
            }
            VStack(spacing: 8) {
                ForEach(choices, id: \.self) { choice in
                    button(choice, primary: choice == choices.first)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 20)
        .frame(width: 340)
        .background(SumTheme.canvasBackground)
        .tooltipPanelLayer()
    }

    private func counter(_ now: Date) -> some View {
        Text(FocusEntryBar.clock(now.timeIntervalSince(since)))
            .font(SumType.display)
            .tracking(-1.5)
            .monospacedDigit()
            .accessibilityLabel("Gone for \(DurationFormatting.compact(now.timeIntervalSince(since)))")
    }

    private func card(_ entry: RunningEntry) -> some View {
        SumCard(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                SectionEyebrow("Paused entry")
                Text(entry.taskName ?? "No description")
                    .font(SumType.headline)
                    .foregroundStyle(entry.taskName == nil ? Color.secondary : Color.primary)
                    .lineLimit(2)
                if let project {
                    HStack(spacing: 6) {
                        ProjectDot(colorHex: project.colorHex)
                        Text(project.name)
                            .font(SumType.caption)
                            .foregroundStyle(Color(hex: project.colorHex))
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private func button(_ choice: IdleChoice, primary: Bool) -> some View {
        let shape = RoundedRectangle.sum(SumTheme.compactRadius)
        return Button { onChoice(choice) } label: {
            Text(title(choice))
                .font(SumType.body.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(primary ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(shape.fill(primary ? Color.accentColor : SumTheme.cardBackground))
                .overlay(shape.strokeBorder(primary ? AnyShapeStyle(.clear) : AnyShapeStyle(SumTheme.edge), lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.sumPress)
        // No default (Return) button: the prompt can come up mid-typing. Escape changes nothing: both the entry
        // and device tracking stay cut at `since`.
        .keyboardShortcut(choice == .discard ? .cancelAction : nil)
        .hoverTip { Text(tip(choice)) }
        .accessibilityHint(tip(choice))
    }

    private func title(_ choice: IdleChoice) -> String {
        if entry == nil {
            switch choice {
            case .discard, .discardAndContinue: return "Don't count it"
            case .addAsNewEntry: return "Add it as an entry"
            case .keep: return "Count it as time in \(left ?? "the app in front")"
            }
        }
        return switch choice {
        case .discard: "Discard idle time"
        case .discardAndContinue: "Discard idle time and continue"
        case .addAsNewEntry: "Add idle time as a new entry"
        case .keep: "Keep idle time"
        }
    }

    private func tip(_ choice: IdleChoice) -> String {
        let at = Self.time(since)
        if entry == nil {
            switch choice {
            case .discard, .discardAndContinue: return "Nothing is tracked for the time you were gone"
            case .addAsNewEntry: return "Logs the time you were gone as an entry with no description"
            case .keep: return "Counts it as time in \(left ?? "the app in front")"
            }
        }
        switch choice {
        case .discard: return "Keeps the entry ended at \(at) and leaves the time you were gone untracked"
        case .discardAndContinue:
            return "Keeps the entry ended at \(at) and resumes it from now. Nothing is tracked for the time you were gone"
        case .addAsNewEntry: return "Keeps the entry ended at \(at), logs the idle time as an entry with no description, and resumes from now"
        case .keep: return "Restores the idle time into the entry" + (left.map { ", tracked as time in \($0)" } ?? "")
        }
    }

    /// "17:15", or with the day when it isn't today.
    private static func time(_ date: Date) -> String {
        date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }
}
#endif
