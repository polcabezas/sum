import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct FocusLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            let completed = FocusActivityAppearance.isCompleted(state: context.state, isStale: context.isStale)
            LockScreenFocusBanner(state: context.state, isCompleted: completed)
                .activityBackgroundTint(Color.black.opacity(0.80))
                .activitySystemActionForegroundColor(Color.white)
        } dynamicIsland: { context in
            let completed = FocusActivityAppearance.isCompleted(state: context.state, isStale: context.isStale)
            let accent = FocusActivityAppearance.accentColor(for: context.state, isCompleted: completed)

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 5) {
                        statusIcon(for: context.state, isCompleted: completed, accent: accent)
                            .font(.system(size: 13, weight: .semibold))
                        Text(leadingLabel(for: context.state, isCompleted: completed))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .padding(.leading, 2)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    liveTimerText(for: context.state, isCompleted: completed)
                        .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accent)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: 96, alignment: .trailing)
                        .padding(.trailing, 2)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(context.state.taskName)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        if let project = context.state.projectName {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(accent)
                                    .frame(width: 6, height: 6)
                                Text(project)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        if let end = FocusActivityAppearance.activeCountdownEnd(for: context.state, isStale: context.isStale) {
                            timedProgressBar(start: context.state.entryStart, end: end, isCompleted: completed, accent: accent)
                                .padding(.top, 2)
                        } else if completed, let end = context.state.endDate, end > context.state.entryStart {
                            timedProgressBar(start: context.state.entryStart, end: end, isCompleted: true, accent: accent)
                                .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 6) {
                        expandedBadges(for: context.state, isCompleted: completed)
                        Spacer(minLength: 4)
                        if context.state.needsCheckIn && !completed {
                            Button(intent: ConfirmStillRunningLiveActivityIntent()) {
                                Label("Still going", systemImage: "book.closed.fill")
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityLabel("Confirm still working off-screen")
                        }
                        Button(intent: StopFocusLiveActivityIntent()) {
                            Label(completed ? "Dismiss" : "Stop", systemImage: completed ? "xmark" : "stop.fill")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.bordered)
                        .tint(completed ? .secondary : .red)
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityLabel(FocusActivityAppearance.stopAccessibilityLabel(isCompleted: completed, isLocked: context.state.isLocked))
                    }
                }
            } compactLeading: {
                statusIcon(for: context.state, isCompleted: completed, accent: accent)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.leading, 2)
            } compactTrailing: {
                liveTimerText(for: context.state, isCompleted: completed)
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(accent)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: 58, alignment: .trailing)
            } minimal: {
                statusIcon(for: context.state, isCompleted: completed, accent: accent)
                    .font(.system(size: 12, weight: .semibold))
            }
            .keylineTint(accent.opacity(0.65))
        }
    }

    private func leadingLabel(for state: FocusActivityAttributes.ContentState, isCompleted: Bool) -> String {
        if isCompleted { return "Done" }
        if state.needsCheckIn { return "Check-in" }
        if state.isOffScreen { return "Off-screen" }
        return "Focus"
    }

    @ViewBuilder
    private func statusIcon(for state: FocusActivityAttributes.ContentState, isCompleted: Bool, accent: Color) -> some View {
        Image(systemName: FocusActivityAppearance.symbolName(for: state, isCompleted: isCompleted))
            .foregroundStyle(accent)
    }

    @ViewBuilder
    private func liveTimerText(for state: FocusActivityAttributes.ContentState, isCompleted: Bool) -> some View {
        if isCompleted {
            Text("Done")
        } else if let end = FocusActivityAppearance.activeCountdownEnd(for: state, isStale: false) {
            Text(timerInterval: state.entryStart...end, countsDown: true)
        } else {
            Text(state.entryStart, style: .timer)
        }
    }

    @ViewBuilder
    private func timedProgressBar(start: Date, end: Date, isCompleted: Bool, accent: Color) -> some View {
        if isCompleted {
            Capsule(style: .continuous)
                .fill(accent.opacity(0.85))
                .frame(height: 3)
        } else {
            ProgressView(
                timerInterval: start...end,
                countsDown: false,
                label: { EmptyView() },
                currentValueLabel: { EmptyView() }
            )
            .progressViewStyle(.linear)
            .tint(accent)
            .frame(height: 3)
        }
    }

    @ViewBuilder
    private func expandedBadges(for state: FocusActivityAttributes.ContentState, isCompleted: Bool) -> some View {
        if isCompleted {
            pill("Complete", symbol: "checkmark.circle.fill", color: FocusActivityAppearance.greenAccent)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    if state.isOffScreen {
                        pill("Off-screen", symbol: "book.closed.fill", color: FocusActivityAppearance.blueAccent)
                    }
                    if state.isBlocking {
                        pill(
                            state.isLocked ? "Locked" : "Blocking",
                            symbol: state.isLocked ? "lock.fill" : "shield.fill",
                            color: FocusActivityAppearance.greenAccent
                        )
                    }
                }
                HStack(spacing: 5) {
                    if state.isBlocking {
                        pill(
                            state.isLocked ? "Locked" : "Blocking",
                            symbol: state.isLocked ? "lock.fill" : "shield.fill",
                            color: FocusActivityAppearance.greenAccent
                        )
                    } else if state.isOffScreen {
                        pill("Off-screen", symbol: "book.closed.fill", color: FocusActivityAppearance.blueAccent)
                    }
                }
                EmptyView()
            }
        }
    }

    private func pill(_ text: String, symbol: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Capsule(style: .continuous).fill(color.opacity(0.18)))
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct LockScreenFocusBanner: View {
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    let state: FocusActivityAttributes.ContentState
    let isCompleted: Bool

    private var accent: Color {
        FocusActivityAppearance.accentColor(for: state, isCompleted: isCompleted)
    }

    private var secondaryOpacity: Double {
        isLuminanceReduced ? 0.56 : 0.78
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    timerView
                        .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(isCompleted ? accent : .white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    Text(state.taskName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    metadataRow
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 8) {
                    if state.needsCheckIn && !isCompleted {
                        Button(intent: ConfirmStillRunningLiveActivityIntent()) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(Color.orange.opacity(isLuminanceReduced ? 0.55 : 1.0))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Confirm still working off-screen")
                    }
                    Button(intent: StopFocusLiveActivityIntent()) {
                        Image(systemName: isCompleted ? "xmark" : "stop.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 54, height: 54)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(
                                        isCompleted
                                            ? Color.white.opacity(isLuminanceReduced ? 0.14 : 0.22)
                                            : Color(red: 0xEC / 255.0, green: 0x5A / 255.0, blue: 0x2A / 255.0)
                                                .opacity(isLuminanceReduced ? 0.55 : 1.0)
                                    )
                            )
                            .padding(4)
                            .background(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .fill(
                                        isCompleted
                                            ? Color.white.opacity(0.08)
                                            : Color(red: 0xEC / 255.0, green: 0x5A / 255.0, blue: 0x2A / 255.0)
                                                .opacity(isLuminanceReduced ? 0.10 : 0.20)
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(FocusActivityAppearance.stopAccessibilityLabel(isCompleted: isCompleted, isLocked: state.isLocked))
                }
            }

            if let end = FocusActivityAppearance.activeCountdownEnd(for: state, isStale: isCompleted) {
                ProgressView(
                    timerInterval: state.entryStart...end,
                    countsDown: false,
                    label: { EmptyView() },
                    currentValueLabel: { EmptyView() }
                )
                .progressViewStyle(.linear)
                .tint(accent)
                .frame(height: 3)
            } else if isCompleted, let end = state.endDate, end > state.entryStart {
                Capsule(style: .continuous)
                    .fill(accent.opacity(isLuminanceReduced ? 0.5 : 0.85))
                    .frame(height: 3)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var timerView: some View {
        if isCompleted {
            Text("Done")
        } else if let end = FocusActivityAppearance.activeCountdownEnd(for: state, isStale: false) {
            Text(timerInterval: state.entryStart...end, countsDown: true)
        } else {
            Text(state.entryStart, style: .timer)
        }
    }

    @ViewBuilder
    private var metadataRow: some View {
        HStack(spacing: 7) {
            if let project = state.projectName {
                projectLabel(project)
            }
            if isCompleted {
                tag("Complete", color: FocusActivityAppearance.greenAccent)
            } else {
                HStack(spacing: 5) {
                    Image(systemName: state.isBlocking ? (state.isLocked ? "lock.fill" : "shield.fill") : "shield.slash")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(state.isBlocking ? (isLuminanceReduced ? 0.35 : 0.48) : 0.28))
                        .accessibilityLabel(state.isBlocking ? (state.isLocked ? "Locked" : "Blocking") : "Not blocking")
                    if state.isOffScreen {
                        Image(systemName: "book.closed.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.35 : 0.48))
                            .accessibilityLabel("Off-screen")
                    }
                }
                if state.needsCheckIn {
                    tag("Check-in", color: .orange)
                }
            }
        }
    }

    private func projectLabel(_ project: String) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(accent)
                .frame(width: 9, height: 9)
            Text(project)
                .foregroundStyle(accent)
                .lineLimit(1)
        }
        .font(.system(size: 15, weight: .medium))
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule(style: .continuous).fill(color.opacity(isLuminanceReduced ? 0.14 : 0.22)))
            .fixedSize(horizontal: true, vertical: false)
    }
}

private enum FocusActivityAppearance {
    static let greenAccent = Color(widgetHex: "#5BE06C")
    static let blueAccent = Color(widgetHex: "#69A9FF")

    static func isCompleted(state: FocusActivityAttributes.ContentState, isStale: Bool) -> Bool {
        guard state.stopsAtEnd, let end = state.endDate, end > state.entryStart else { return false }
        return isStale || end <= Date()
    }

    /// Returns `endDate` only while it is still in the future (active countdown); once a planned session's deadline
    /// passes (`stopsAtEnd == false`), returns nil so the widget switches cleanly to counting up instead of sticking at 0:00.
    static func activeCountdownEnd(for state: FocusActivityAttributes.ContentState, isStale: Bool) -> Date? {
        guard !isStale, let end = state.endDate, end > state.entryStart, end > Date() else { return nil }
        return end
    }

    static func symbolName(for state: FocusActivityAttributes.ContentState, isCompleted: Bool) -> String {
        if isCompleted { return "checkmark.circle.fill" }
        if state.needsCheckIn { return "exclamationmark.circle.fill" }
        if state.isOffScreen { return "book.closed.fill" }
        if state.isBlocking { return state.isLocked ? "lock.fill" : "shield.fill" }
        return "bolt.fill"
    }

    static func accentColor(for state: FocusActivityAttributes.ContentState, isCompleted: Bool) -> Color {
        if isCompleted { return greenAccent }
        if state.needsCheckIn { return .orange }
        if let hex = state.projectColorHex { return Color(widgetHex: hex, ensureDarkSurfaceLegibility: true) }
        if state.isOffScreen { return blueAccent }
        return greenAccent
    }

    static func stopAccessibilityLabel(isCompleted: Bool, isLocked: Bool) -> String {
        if isCompleted {
            return "Dismiss completed focus timer"
        }
        if isLocked {
            return "Stop focus timer. Blocking remains active while locked."
        }
        return "Stop focus timer"
    }
}

private extension Color {
    init(widgetHex: String, ensureDarkSurfaceLegibility: Bool = false) {
        let cleaned = widgetHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        var r, g, b: Double
        switch cleaned.count {
        case 3:
            r = Double(((int >> 8) & 0xF) * 17) / 255.0
            g = Double(((int >> 4) & 0xF) * 17) / 255.0
            b = Double((int & 0xF) * 17) / 255.0
        case 6:
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        default:
            r = 91.0 / 255.0
            g = 224.0 / 255.0
            b = 108.0 / 255.0
        }
        if ensureDarkSurfaceLegibility {
            // Lift very dark custom project colors so icons/dots stay visible on black Dynamic Island / Lock Screen banners.
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            if luminance < 0.28 {
                let lift = 0.42
                r = r + (1.0 - r) * lift
                g = g + (1.0 - g) * lift
                b = b + (1.0 - b) * lift
            }
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }
}
