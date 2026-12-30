#if os(macOS)
import AppKit
import Foundation
import SumCore

/// Runs focus blocks on a schedule, as the Focus app did. A scheduled block is committed blocking: it blocks from its
/// start to its end whatever the timer does. At its start a timer starts too if none runs (it can be stopped like
/// any). It can't be skipped: the schedule can't be edited while it runs, sum. can't be quit, and only Emergency
/// Exit ends it early.
/// Wakes only at the next start or end, after sleep, and when the clock or time zone changes.
@MainActor
@Observable
final class FocusScheduler {
    static let shared = FocusScheduler()

    private(set) var schedules: [FocusSchedule]
    /// The scheduled block running now, if any.
    private(set) var activeBlock: DateInterval?
    /// After an Emergency Exit, the block it ended stays off until it would have ended.
    @ObservationIgnored private var overrideUntil: Date?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []

    /// Schedules and the override are shared with your other devices through `FocusSync`.
    private init() {
        schedules = FocusSync.schedules
        overrideUntil = FocusSync.overrideUntil
    }

    /// After a sync brought schedules edited on another Mac, or its Emergency Exit (which ends this Mac's
    /// scheduled block too).
    func followSync() {
        schedules = FocusSync.schedules
        overrideUntil = FocusSync.overrideUntil
        if let until = overrideUntil, until > Date(), activeBlock != nil {
            activeBlock = nil
            FocusTimerController.shared.leaveScheduledBlock()
        }
        evaluate()
    }

    /// Called once at launch.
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
        evaluate()
    }

    /// Starts or joins the session a running block needs (or lets it go when the block is over), then sleeps
    /// until the next change.
    func evaluate() {
        let now = Date()
        if let until = overrideUntil, until <= now { setOverride(nil) }
        let block = overrideUntil == nil ? FocusScheduling.activeBlock(schedules, at: now) : nil
        if block != activeBlock { activeBlock = block }

        let focus = FocusTimerController.shared
        if let block {
            focus.joinScheduledBlock(block)
        } else {
            focus.leaveScheduledBlock()
        }

        timer?.invalidate()
        timer = nil
        guard let next = [block?.end, overrideUntil, FocusScheduling.nextStart(schedules, after: now)].compactMap({ $0 }).min() else { return }
        let t = Timer(fire: next.addingTimeInterval(0.5), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate() }
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Emergency Exit: ends committed blocking now. A scheduled block stays off until it would have ended, and a
    /// planned session from the Calendar doesn't start again before its end. The timer runs on, without blocking.
    func emergencyExit() {
        if let occurrence = FocusTimerController.shared.plannedOccurrenceID {
            PlannedSessionRunner.shared.exited(occurrence)
        }
        if let block = activeBlock { setOverride(block.end) }
        FocusTimerController.shared.emergencyExit()
        evaluate()
    }

    // MARK: - Editing

    /// Schedules can't change while committed blocking runs (as in Focus), so it can't be talked out of. A timer
    /// with Block on that runs until stopped doesn't lock them: it can be stopped anyway.
    var isLocked: Bool { FocusTimerController.shared.isLocked }

    func add() {
        guard !isLocked else { return }
        schedules.append(FocusSchedule())
        save()
    }

    func update(_ schedule: FocusSchedule) {
        guard !isLocked, let index = schedules.firstIndex(where: { $0.id == schedule.id }), schedules[index] != schedule else { return }
        schedules[index] = schedule
        save()
    }

    func remove(_ id: UUID) {
        guard !isLocked else { return }
        schedules.removeAll { $0.id == id }
        save()
    }

    private func save() {
        FocusSync.setSchedules(schedules)
        evaluate()
    }

    private func setOverride(_ date: Date?) {
        overrideUntil = date
        FocusSync.overrideUntil = date
    }
}
#endif
