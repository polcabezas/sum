# Notification System & iOS Live Activities (Implemented)

> **Status:** Implemented (2026-12-24). Local notifications (`UNUserNotificationCenter`), actionable timer check-ins, iOS Lock Screen & Dynamic Island Live Activities (`ActivityKit`, `pushType: nil`, free Personal Team compatible), and a customisable Notifications menu in Settings are wired across macOS and iOS.

## Context

`StaleTimer` (`Packages/SumCore/Sources/SumCore/StaleTimer.swift`) and `FocusTimerController.checkStaleTimer()` currently evaluate stale/overnight timers reactively when `sum.` comes to the foreground, syncs, wakes, or when the user taps Stop.

Once the dedicated notification system is built, wire these proactive alerts into it:

### 1. Forgotten Normal (Screen-Work) Timer Nudge (iOS / macOS)
- **Trigger:** An open-ended, non-off-screen timer is running while `ownerState == .away` (Mac slept, locked, or shut down) with no Work/Learning activity on any device for:
  - **2.5 hours** of total silence (`StaleTimer.Thresholds.normalTotalSilence`), **or**
  - **Evening / pre-bedtime cutoff** (e.g., `23:00–23:30`) when started earlier that day and the Mac is away, **or**
  - **Sustained off-task mobile use** (`Mac away ≥ 45m` + `≥ 20m` Leisure on iPhone/iPad via `LogAppClosedIntent`).
- **Actionable notification buttons:**
  - **End at last activity** (e.g. `20:25`) → calls `FocusTimerController.shared.resolveStaleEnd(at: suggestedEnd, offScreenConfirmed: false)`
  - **Keep running (off-screen)** → calls `FocusTimerController.shared.confirmStillRunning(asOffScreen: true)`
  - **Open to adjust** → opens `StaleTimerRecoveryView` / `PastEntrySheet`

### 2. Gentle Check-in for Open-Ended Off-Screen Timers (iOS)
- **Trigger:** User enabled the `Off-screen` chip (e.g., reading a physical book) with no fixed end time, and `2.5–3h` have passed (or `23:30` if started in the evening).
- **Copy:** *"Still reading / working off-screen on ‘<task>’?"*
- **Actionable notification buttons:**
  - **Stop now**
  - **Still going** (bumps `confirmedAt = now`, reschedules next check-in)

### 3. Cancellation & Sync Hygiene
- Cancel all pending timer notifications immediately when:
  - `FocusTimerController.stopSession(...)` runs on this device,
  - `SharedTimerSync` adopts a stop from another device,
  - `FocusTimerController.claimOwnershipIfActive()` or `noteMobileWorkActivity()` refreshes `ownerLastActiveAt` (reschedule relative to the new timestamp).
- Where to hook in:
  - `FocusTimerController.begin` / `adopt` / `stopSession` / `yieldOwnershipOnAway` / `confirmStillRunning`
  - `LogAppClosedIntent.perform()` (`Sum/Intents/SumAppIntents.swift`) for lightweight background evaluation on iOS while other apps are being used.
