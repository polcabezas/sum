import SwiftUI
import SumCore

/// The words for blocking, the same in the timer bar and the menu bar. Blocking is kept apart from the timer: the
/// timer is always free to stop, switch or edit, while committed blocking (a planned session, a timer locked until a
/// time, a scheduled block) holds until its end and only Emergency Exit ends it sooner.
@MainActor
enum BlockingStatus {
    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "Blocking until 12:00", "Blocking until you stop the timer", or nil when nothing blocks.
    static var headline: String? {
        let focus = FocusTimerController.shared
        if let until = focus.lockedUntil { return "Blocking until \(EndTime.text(until))" }
        if focus.isSoftBlocking {
            return focus.endDate.map { "Blocking until \(EndTime.text($0))" } ?? "Blocking until you stop the timer"
        }
        return nil
    }

    /// What holds blocking on, one line each: "Planned session: Writing, until 12:00".
    static var reasons: [String] {
        let focus = FocusTimerController.shared
        var lines = focus.activeCommitments.filter(\.blocksApps).map { commitment in
            let name = (commitment.taskName ?? FocusEntryStore.shared.project(commitment.projectID)?.name).map { ": \($0)" } ?? ""
            return switch commitment.kind {
            case .planned: "Planned session\(name), until \(EndTime.text(commitment.end))"
            case .lockedTimer: "Timer locked until \(EndTime.text(commitment.end))\(name)"
            }
        }
        if focus.isScheduled, let until = focus.scheduledUntil { lines.append("Scheduled block, until \(EndTime.text(until))") }
        if lines.isEmpty, focus.isSoftBlocking {
            lines.append("The running timer, with Block on")
        }
        return lines
    }

    /// What blocks, in a word or two, for the menu bar's status line.
    static var kind: String {
        let focus = FocusTimerController.shared
        if let lock = focus.lock, lock.end >= (focus.scheduledUntil ?? .distantPast) {
            return lock.kind == .planned ? "Planned session" : "Locked timer"
        }
        if focus.isScheduled { return "Scheduled block" }
        return "Timer"
    }

    /// How the timer and blocking relate right now.
    static var timerLine: String {
        let focus = FocusTimerController.shared
        guard let until = focus.lockedUntil else {
            if focus.isSoftBlocking { return "Stopping the timer ends blocking." }
            return focus.isRunning ? "The timer only tracks time. Nothing is blocked." : "Nothing is blocked."
        }
        return focus.isRunning
            ? "The timer is yours: stop or switch it any time. Blocking stays on until \(EndTime.text(until)) either way."
            : "The timer is stopped. Blocking stays on until \(EndTime.text(until))."
    }

    /// A planned session or locked timer in progress whose entry isn't running: it can be tracked again.
    static var canTrackAgain: Bool {
        let focus = FocusTimerController.shared
        guard focus.plannedCommitment ?? focus.lock != nil else { return false }
        return !focus.activeCommitments.contains { focus.isTracking($0) }
    }
}

/// What the timer bar's lock badge opens: what blocks until when, where the timer stands, and the ways on from here.
struct BlockingStatusView: View {
    var onEmergencyExit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let headline = BlockingStatus.headline {
                Label(headline, systemImage: "lock.fill")
                    .font(SumType.headline)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(BlockingStatus.reasons, id: \.self) { Text($0) }
            }
            .font(SumType.body)
            VStack(alignment: .leading, spacing: 4) {
                Text(BlockingStatus.timerLine)
                Text("Only Emergency Exit ends blocking sooner.")
            }
            .font(SumType.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                if BlockingStatus.canTrackAgain {
                    Button("Start tracking again") { FocusTimerController.shared.trackCommitmentAgain() }
                        .buttonStyle(.borderedProminent)
                }
                Spacer(minLength: 0)
                Button("Emergency Exit…", action: onEmergencyExit)
                    .buttonStyle(.borderless)
                    .foregroundStyle(SumTheme.negative)
            }
            .controlSize(.small)
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }
}
