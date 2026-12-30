#if os(macOS)
import AppKit
import SwiftUI
import SumCore

/// The idle prompt: when you come back to the Mac after it sat idle while awake, with or without a timer, asks
/// what to do with the time you were gone (see `IdleChoice`), in the auto-stopped entry and in what was tracked.
/// It runs nothing of its own: `MacActivityTracker` says when you went idle and when you're back (sleep and
/// screen lock never trigger this prompt). Nothing is counted while you're gone unless you opt in to keep it;
/// left unanswered or closed, both device tracking and the focus entry stay cut at the moment you went idle.
@MainActor
@Observable
final class IdlePrompt {
    static let shared = IdlePrompt()

    /// Settings' switch. On unless turned off. The idle threshold is the tracker's own.
    static let enabledKey = "io.sum.mac.askAboutIdleTime"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    struct Question: Equatable {
        /// The focus session auto-stopped when you went idle, when the question is about one too.
        var stoppedSession: FocusTimerController.AutoStoppedSession?
        /// When the idle time began (never before that entry did), and when you came back.
        var since: Date
        var until: Date
        /// What was in front when you left: where the time goes if you keep it.
        var left: ActivityRecord?
    }

    /// Asked when you came back; nil once answered or closed.
    private(set) var question: Question?
    /// Moves on each time the prompt should open or come to the front.
    private(set) var requests = 0
    /// When you went idle, what was in front, and any focus session auto-stopped, until you're back.
    @ObservationIgnored private var idleSince: Date?
    @ObservationIgnored private var left: ActivityRecord?
    @ObservationIgnored private var stoppedSession: FocusTimerController.AutoStoppedSession?

    private init() {}

    /// The question while it still applies: if it's about an auto-stopped entry, no new timer has started since.
    var current: Question? {
        guard let question else { return nil }
        if question.stoppedSession != nil, FocusTimerController.shared.isRunning { return nil }
        return question
    }

    /// The tracker saw you go idle at `date` (while awake), leaving `record` in front and optionally auto-stopping
    /// `stoppedSession`. The earliest of several wins.
    func wentIdle(
        since date: Date,
        leaving record: ActivityRecord?,
        stoppedSession: FocusTimerController.AutoStoppedSession? = nil
    ) {
        guard Self.isEnabled else { return }
        idleSince = min(idleSince ?? date, date)
        left = left ?? record
        self.stoppedSession = self.stoppedSession ?? stoppedSession
    }

    /// The tracker saw you come back. Asks when you were gone for at least the threshold; if an earlier question
    /// is still unanswered, keeps its earliest `since` rather than dropping the prior absence.
    func cameBack(at now: Date = Date()) {
        guard let since = idleSince else { return }
        let effectiveSince = min(question?.since ?? since, since)
        let effectiveLeft = question?.left ?? left
        let effectiveStopped = question?.stoppedSession ?? stoppedSession
        forget()
        guard Self.isEnabled,
              let asked = IdleTime.question(idleSince: effectiveSince, entryStart: effectiveStopped?.entry.start, now: now,
                                            threshold: MacActivityTracker.shared.idleThresholdSeconds) else { return }
        question = Question(
            stoppedSession: asked.isAboutEntry ? effectiveStopped : nil,
            since: asked.since,
            until: asked.until,
            left: effectiveLeft
        )
        requests &+= 1
    }

    /// Carries out `choice`: both device tracking and any focus session were already cut when you went idle, so
    /// discarding changes nothing, keeping restores both, and continuing/adding starts from now.
    func answer(_ choice: IdleChoice) {
        guard let question = current else {
            self.question = nil
            return
        }
        self.question = nil
        let focus = FocusTimerController.shared
        if choice == .keep, var kept = question.left {
            kept.endDate = question.until
            SumStore.shared.upsertSession(kept)
        }
        guard let stopped = question.stoppedSession else {
            if choice == .addAsNewEntry { focus.logEntry(from: question.since, to: question.until) }
            return
        }
        focus.recover(stopped, choice: choice, at: Date())
    }

    /// Closed without an answer: nothing changes. Both the entry and device tracking stay cut at `since`.
    func close() {
        question = nil
    }

    /// Tracking paused, or Mac slept/locked: drop any pending absence and dismiss any open prompt.
    func forget() {
        idleSince = nil
        left = nil
        stoppedSession = nil
        question = nil
    }
}

// MARK: - The window

/// The idle prompt's window content: the question, and the auto-stopped entry if it's about one. Closes itself
/// once answered, or once there is nothing left to ask (a new timer started, or the Mac slept).
struct IdlePromptWindow: View {
    static let windowID = "idle-prompt"

    @Environment(\.dismiss) private var dismiss
    private var prompt: IdlePrompt { .shared }
    private var focus: FocusTimerController { .shared }

    var body: some View {
        Group {
            if let question = prompt.current {
                let entry = question.stoppedSession?.entry
                IdlePromptView(
                    since: question.since,
                    until: question.until,
                    entry: entry,
                    project: FocusEntryStore.shared.project(entry?.projectID),
                    left: question.left?.domain ?? question.left?.appName,
                    lockedUntil: focus.lockedUntil
                ) { choice in
                    prompt.answer(choice)
                    dismiss()
                }
            }
        }
        .onChange(of: prompt.current == nil, initial: true) { _, gone in
            if gone { dismiss() }
        }
        .onDisappear { prompt.close() }
    }
}

extension View {
    /// Opens the idle prompt, and brings sum. to the front, whenever it asks. Put on a view that lives as long as
    /// the app (the menu bar label).
    func presentsIdlePrompt() -> some View {
        modifier(IdlePromptPresenter())
    }
}

private struct IdlePromptPresenter: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.task(id: IdlePrompt.shared.requests) {
            guard IdlePrompt.shared.requests > 0, IdlePrompt.shared.current != nil else { return }
            openWindow(id: IdlePromptWindow.windowID)
            NSApp.activate()
        }
    }
}
#endif
