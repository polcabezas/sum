import SwiftUI
import SumCore

/// Cross-platform recovery sheet presented when an open-ended running timer looks forgotten (crossed midnight,
/// Mac slept/shut down with no work since, sustained mobile leisure, or prolonged silence).
struct StaleTimerRecoveryView: View {
    let assessment: StaleTimer.Assessment
    let entry: RunningEntry
    let project: ProjectDescriptor?
    let onAdjust: (Date) -> Void

    @Environment(\.dismiss) private var dismiss
    private var focus: FocusTimerController { .shared }

    var body: some View {
        let now = Date()
        let elapsed = max(0, now.timeIntervalSince(entry.start))
        let suggested = assessment.suggestedEnd
        let canEndAtSuggested = suggested.timeIntervalSince(entry.start) >= FocusEntry.minimumLength

        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(assessment.headline)
                        .font(SumType.title)
                    Text(assessment.detail)
                        .font(SumType.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button {
                    focus.dismissStalePrompt()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(SumTheme.subtleFill))
                }
                .buttonStyle(.sumPress)
                .accessibilityLabel("Dismiss")
            }

            // Running entry summary card.
            SumCard(padding: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        SectionEyebrow("Running entry")
                        Spacer()
                        Text(FocusEntryBar.clock(elapsed))
                            .font(SumType.numeric)
                            .foregroundStyle(.secondary)
                    }
                    Text(entry.taskName ?? "No description")
                        .font(SumType.headline)
                        .foregroundStyle(entry.taskName == nil ? Color.secondary : Color.primary)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        if let project {
                            HStack(spacing: 5) {
                                ProjectDot(colorHex: project.colorHex, size: 7)
                                Text(project.name)
                                    .foregroundStyle(Color(hex: project.colorHex))
                            }
                            .font(SumType.caption.weight(.medium))
                        }
                        Text("Started \(Self.dayAndTime(entry.start, now: now))")
                            .font(SumType.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            VStack(spacing: 10) {
                if canEndAtSuggested {
                    actionButton(
                        title: "End at \(Self.dayAndTime(suggested, now: now))",
                        subtitle: assessment.lastWorkLabel.map { "Last work: \($0)" } ?? "Stops the timer at your last detected activity",
                        primary: true
                    ) {
                        focus.resolveStaleEnd(at: suggested, offScreenConfirmed: false)
                        dismiss()
                    }
                }

                actionButton(
                    title: "Adjust end time…",
                    subtitle: "Pick the exact time you stopped (or scrub on the dial)",
                    primary: !canEndAtSuggested
                ) {
                    let target = suggested
                    focus.dismissStalePrompt()
                    dismiss()
                    onAdjust(target)
                }

                actionButton(
                    title: "Keep running (working off-screen)",
                    subtitle: "Counts this time as off-screen focus and keeps the timer going",
                    primary: false
                ) {
                    focus.confirmStillRunning(asOffScreen: true)
                    dismiss()
                }

                Button(role: .destructive) {
                    focus.stopSession(saveRecord: false)
                    dismiss()
                } label: {
                    Text("Discard this entry")
                        .font(SumType.body.weight(.medium))
                        .foregroundStyle(SumTheme.negative)
                        .frame(maxWidth: .infinity, minHeight: 38)
                }
                .buttonStyle(.sumPress)
                .padding(.top, 2)
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 400)
        #endif
        .background(SumTheme.canvasBackground)
    }

    private func actionButton(title: String, subtitle: String, primary: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(SumType.body.weight(.semibold))
                    .foregroundStyle(primary ? Color.white : Color.primary)
                Text(subtitle)
                    .font(SumType.caption)
                    .foregroundStyle(primary ? Color.white.opacity(0.82) : Color.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(shape.fill(primary ? Color.accentColor : SumTheme.cardBackground))
            .overlay(shape.strokeBorder(primary ? AnyShapeStyle(.clear) : AnyShapeStyle(SumTheme.edge), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.sumPress)
    }

    static func dayAndTime(_ date: Date, now: Date = Date()) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return "Today \(time)" }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday \(time)"
        }
        return "\(date.formatted(.dateTime.month(.abbreviated).day())) \(time)"
    }
}
