import Foundation

/// Evaluates whether an open-ended running timer looks forgotten (left running overnight, after Mac sleep/shutdown,
/// or after prolonged silence) so any device (iPhone, iPad, or Mac) can prompt the user to trim, confirm off-screen,
/// or discard it.
///
/// Pure logic over the running timer and synced activity evidence: deterministic on every device.
public enum StaleTimer {
    public struct Thresholds: Sendable, Hashable {
        /// Normal (screen-work) timer with owner marked `.away` (Mac slept/locked/shut down) and no work on any device.
        public var normalAwaySilence: TimeInterval = 10 * 60
        /// Silence required after crossing midnight so genuine late-night screen work (e.g. coding at 00:30) never prompts.
        public var quietAfterMidnight: TimeInterval = 2 * 3600
        /// Total silence across all devices for a normal timer (daytime forgotten timer).
        public var normalTotalSilence: TimeInterval = 2.5 * 3600
        /// Owning Mac away for at least this long + sustained mobile leisure with no work since.
        public var macAwayForLeisure: TimeInterval = 45 * 60
        public var mobileLeisureThreshold: TimeInterval = 20 * 60
        /// Open-ended normal timer running this long without confirmation.
        public var normalMaxUnconfirmed: TimeInterval = 6 * 3600
        /// Wide safety net for explicit Off-screen timers (e.g., fell asleep reading a book).
        public var offScreenMaxUnconfirmed: TimeInterval = 4 * 3600
        /// Grace period after the user taps "Keep running" before re-checking non-midnight conditions.
        public var confirmGrace: TimeInterval = 2 * 3600

        public static let standard = Thresholds()
        public init() {}
    }

    /// Activity observed across synced devices since `entry.start`.
    public struct Evidence: Sendable, Hashable {
        public struct WorkHint: Sendable, Hashable {
            public var date: Date
            public var appName: String
            public var deviceName: String

            public init(date: Date, appName: String, deviceName: String) {
                self.date = date
                self.appName = appName
                self.deviceName = deviceName
            }
        }

        /// Latest Work or Learning session end across all devices after `entry.start`.
        public var lastWorkActivity: WorkHint?
        /// Latest session end of any kind (except the entry itself) across all devices after `entry.start`.
        public var lastAnyActivity: Date?
        /// Cumulative iPhone/iPad Leisure or Distraction time after the Mac went away, with no work after it.
        public var mobileLeisureSinceAway: TimeInterval

        public init(lastWorkActivity: WorkHint? = nil, lastAnyActivity: Date? = nil, mobileLeisureSinceAway: TimeInterval = 0) {
            self.lastWorkActivity = lastWorkActivity
            self.lastAnyActivity = lastAnyActivity
            self.mobileLeisureSinceAway = mobileLeisureSinceAway
        }

        /// Summarizes synced non-entry records for `entryStart`, optionally measuring mobile leisure after `awaySince`.
        public static func from(
            records: [ActivityRecord],
            categories: [CategoryDescriptor],
            entryStart: Date,
            awaySince: Date?,
            now: Date
        ) -> Evidence {
            let kinds = Dictionary(categories.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
            var lastWork: WorkHint?
            var lastAny: Date?
            for record in records where !FocusEntry.isEntry(record) && !record.isSampleData && record.duration >= 1 {
                let end = min(record.endDate, now)
                guard end > entryStart else { continue }
                if lastAny.map({ end > $0 }) ?? true { lastAny = end }
                let kind = kinds[record.categoryID] ?? .neutral
                if kind.isProductive {
                    if lastWork.map({ end > $0.date }) ?? true {
                        lastWork = WorkHint(date: end, appName: record.appName, deviceName: record.deviceName)
                    }
                }
            }
            var mobileLeisure: TimeInterval = 0
            if let awaySince {
                let cutoff = max(awaySince, lastWork?.date ?? awaySince)
                for record in records where !FocusEntry.isEntry(record) && !record.isSampleData && record.deviceKind != .mac && record.duration >= 1 {
                    let kind = kinds[record.categoryID] ?? .neutral
                    guard kind == .leisure || kind == .distraction else { continue }
                    let start = max(record.startDate, cutoff)
                    let end = min(record.endDate, now)
                    if end > start { mobileLeisure += end.timeIntervalSince(start) }
                }
            }
            return Evidence(lastWorkActivity: lastWork, lastAnyActivity: lastAny, mobileLeisureSinceAway: mobileLeisure)
        }
    }

    public enum Reason: String, Sendable, Hashable {
        /// Started on an earlier calendar day and devices have been quiet.
        case crossedMidnight
        /// Owning Mac slept, locked, or shut down and no device has done Work/Learning since.
        case ownerAway
        /// No tracked activity on any device for an extended stretch.
        case longSilence
        /// Owning Mac went away and mobile devices logged sustained leisure instead of work.
        case offTaskAfterMacAway
        /// Open-ended timer has been running unusually long without confirmation.
        case longRunning
        /// Safety net on an explicit off-screen timer (e.g., fell asleep reading).
        case offScreenSafetyNet
    }

    public struct Assessment: Sendable, Hashable {
        public var reason: Reason
        /// Best guess of when real work actually ended, clamped to `[entry.start, now]`.
        public var suggestedEnd: Date
        /// Human-readable description of the last work activity (e.g. "cmux on Pol's Mac mini").
        public var lastWorkLabel: String?
        public var headline: String
        public var detail: String
    }

    /// Returns an `Assessment` when the running timer looks stale/forgotten; `nil` when it looks legitimately active.
    public static func evaluate(
        entry: RunningEntry,
        endDate: Date?,
        ownerState: SharedTimer.OwnerState?,
        ownerLastActiveAt: Date?,
        confirmedAt: Date?,
        evidence: Evidence,
        now: Date = Date(),
        thresholds: Thresholds = .standard,
        calendar: Calendar = .current
    ) -> Assessment? {
        // Timed sessions end automatically at their deadline.
        guard endDate == nil else { return nil }
        let elapsed = now.timeIntervalSince(entry.start)
        guard elapsed >= thresholds.normalAwaySilence else { return nil }

        let isOffScreen = entry.offScreen == true
        let crossedMidnight = !calendar.isDate(entry.start, inSameDayAs: now)
        let lastWork = [evidence.lastWorkActivity?.date, ownerLastActiveAt].compactMap { $0 }.filter { $0 >= entry.start && $0 <= now }.max()
        let lastAny = [evidence.lastAnyActivity, ownerLastActiveAt, confirmedAt, entry.start].compactMap { $0 }.filter { $0 <= now }.max() ?? entry.start
        let lastSignal = [lastWork, confirmedAt, entry.start].compactMap { $0 }.filter { $0 <= now }.max() ?? entry.start
        let silenceSinceWork = now.timeIntervalSince(lastSignal)
        let silenceSinceAny = now.timeIntervalSince(lastAny)
        let recentlyConfirmed = confirmedAt.map { now.timeIntervalSince($0) < thresholds.confirmGrace } ?? false

        let suggested = min(now, max(entry.start, lastWork ?? entry.start))
        // Only attribute the app label when it matches `suggested` closely (avoid pairing an older app with a newer timestamp).
        let workLabel: String? = evidence.lastWorkActivity.flatMap { hint in
            abs(hint.date.timeIntervalSince(suggested)) <= 60 ? "\(hint.appName) on \(hint.deviceName)" : nil
        }

        func make(_ reason: Reason, headline: String, detail: String) -> Assessment {
            Assessment(reason: reason, suggestedEnd: suggested, lastWorkLabel: workLabel, headline: headline, detail: detail)
        }

        if isOffScreen {
            // Explicit off-screen work (reading, paper): only trigger on wide safety nets.
            if crossedMidnight && silenceSinceAny >= thresholds.quietAfterMidnight && !recentlyConfirmed {
                return make(.crossedMidnight,
                            headline: "Entry left running overnight?",
                            detail: "Started on an earlier day with no activity since \(timeText(lastAny, now: now, calendar: calendar)).")
            }
            let sinceConfirm = now.timeIntervalSince(confirmedAt ?? entry.start)
            if sinceConfirm >= thresholds.offScreenMaxUnconfirmed {
                return make(.offScreenSafetyNet,
                            headline: "Still working off-screen?",
                            detail: "This off-screen entry has been running for \(DurationFormatting.compact(elapsed)).")
            }
            return nil
        }

        // Normal (screen-work) timer.
        if crossedMidnight && silenceSinceWork >= thresholds.quietAfterMidnight && !recentlyConfirmed {
            return make(.crossedMidnight,
                        headline: "Entry left running overnight?",
                        detail: workLabel.map { "Last work activity was \($0) at \(timeText(suggested, now: now, calendar: calendar))." }
                            ?? "No work activity detected since \(timeText(suggested, now: now, calendar: calendar)).")
        }

        guard !recentlyConfirmed else { return nil }

        // Mac went away and mobile logged sustained leisure instead of work.
        if ownerState == .away,
           let awayAt = ownerLastActiveAt,
           now.timeIntervalSince(awayAt) >= thresholds.macAwayForLeisure,
           evidence.mobileLeisureSinceAway >= thresholds.mobileLeisureThreshold {
            return make(.offTaskAfterMacAway,
                        headline: "Still working on this?",
                        detail: "Your Mac went away at \(timeText(awayAt, now: now, calendar: calendar)) and only leisure apps were tracked since.")
        }

        // Owning Mac slept/locked/shut down and all devices have been quiet past the idle threshold.
        if ownerState == .away && silenceSinceWork >= thresholds.normalAwaySilence {
            return make(.ownerAway,
                        headline: "Were you working off-screen?",
                        detail: workLabel.map { "No work activity since \($0) at \(timeText(suggested, now: now, calendar: calendar))." }
                            ?? "No work activity detected since \(timeText(suggested, now: now, calendar: calendar)).")
        }

        // Long silence across all devices even if owner never reported `.away` (e.g. sudden power loss / crash).
        if silenceSinceAny >= thresholds.normalTotalSilence {
            return make(.longSilence,
                        headline: "Timer still running",
                        detail: "No device activity for \(DurationFormatting.compact(silenceSinceAny)).")
        }

        // Extreme open-ended runtime without confirmation.
        if elapsed >= thresholds.normalMaxUnconfirmed && silenceSinceWork >= thresholds.normalAwaySilence {
            return make(.longRunning,
                        headline: "Timer running for \(DurationFormatting.compact(elapsed))",
                        detail: "Confirm you're still on it, or end it at your last activity.")
        }

        return nil
    }

    private static func timeText(_ date: Date, now: Date, calendar: Calendar) -> String {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday \(time)"
        }
        return "\(date.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day())) \(time)"
    }
}
