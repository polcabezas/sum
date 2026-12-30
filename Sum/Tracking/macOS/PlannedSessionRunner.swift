#if os(macOS)
import AppKit
import Foundation
import SumCore

/// Starts planned sessions from the Calendar when they are due, as the scheduler starts scheduled blocks, on the
/// shared timer: the first Mac awake starts it and the others join it (`SharedTimer.local(_:winsOver:)`), so it
/// leaves one entry. Each occurrence starts once: its blocking holds until its end, but its entry can be stopped
/// like any, and isn't started again (`FocusTimerController.commitments`). A Mac that was asleep at the
/// start joins it on waking, or starts it then if no Mac was awake: the entry starts late, which is what happened.
/// Wakes only at the next start or end, after sleep, and when the clock or time zone changes.
@MainActor
final class PlannedSessionRunner {
    static let shared = PlannedSessionRunner()

    private var timer: Timer?
    private var tokens: [NSObjectProtocol] = []
    /// The occurrence started last, until it is over.
    private var lastRun: String?
    /// Occurrences ended by Emergency Exit: they don't start again (kept across relaunches until they're over).
    private static let exitedKey = "io.sum.planned.exited"
    private var exitedIDs: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.exitedKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: Self.exitedKey) }
    }

    /// Emergency Exit ended this occurrence: it stays ended until its time is over.
    func exited(_ occurrenceID: String) {
        exitedIDs.insert(occurrenceID)
    }

    private init() {}

    /// Called once at launch, after the timer restored any session that was running.
    func start() {
        guard tokens.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let center = NotificationCenter.default
        let events: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.didWakeNotification),
            (center, .NSSystemClockDidChange),
            (center, .NSSystemTimeZoneDidChange),
        ]
        for (source, name) in events {
            tokens.append(source.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluate() }
            })
        }
        PlannedSessionStore.shared.pruneTombstones()
        evaluate()
    }

    /// Runs the occurrence due now (or lets the last one go), then sleeps until the next start or end.
    func evaluate() {
        guard !tokens.isEmpty else { return }
        let now = Date()
        let sessions = PlannedSessionStore.shared.sessions
        let focus = FocusTimerController.shared

        let due = PlannedScheduling.active(sessions, at: now)
        // Forget exits once their occurrence is over.
        let exited = exitedIDs
        if !exited.isEmpty, exited != exited.filter({ $0 == due?.id }) { exitedIDs = exited.filter { $0 == due?.id } }
        if let due, !exited.contains(due.id), !SharedTimerSync.shared.exitedOccurrences.contains(due.id) {
            lastRun = due.id
            if !focus.commitments.contains(where: { $0.id == due.id }) {
                let session = due.session
                focus.runPlanned(
                    occurrenceID: due.id,
                    entryID: due.entryID,
                    from: due.start,
                    until: due.end,
                    task: session.taskName,
                    projectID: session.projectID,
                    learning: session.learning,
                    blocksApps: session.blocksApps
                )
                // A scheduled block running now takes the new session up again.
                FocusScheduler.shared.evaluate()
            }
        } else if lastRun != nil {
            lastRun = nil
            focus.pruneCommitments()
            // Its entry is saved now: Google gets its real times.
            GoogleCalendarService.shared.scheduleWrite()
        }

        timer?.invalidate()
        timer = nil
        guard let next = PlannedScheduling.nextChange(sessions, after: now) else { return }
        let t = Timer(fire: next.addingTimeInterval(0.5), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
#endif
