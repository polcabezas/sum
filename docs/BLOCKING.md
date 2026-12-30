# Blocking and the timer

sum. keeps blocking apart from the timer. The timer records what you do: you can always stop it, switch task or
edit it. Blocking is about what you can't do, and once you commit to it, it holds until its end.

## Two kinds of blocking

| | Soft | Committed |
|---|---|---|
| Started by | A timer with **Block** on and no end | A planned session with Block on, a timer with Block on and a set length or end time, a scheduled block (Mac) |
| Lasts | While that timer runs | From its start to its end |
| Stopping the timer | Ends blocking | Changes nothing: blocking holds until the end |
| Ending it sooner | Stop the timer | Only **Emergency Exit** |

While committed blocking holds:

- The timer is free. Stop it, start another, switch task or edit times. A planned session whose entry you stopped
  shows as Partial afterwards ("1h 10m of 2h"), and apps stay blocked until its planned end.
- The plan can't be changed: a running planned session can't be moved, shortened, deleted or have Block turned off,
  schedules can't be edited, and sum. can't be quit on the Mac.
- **Start tracking again** (timer bar badge, menu bar, the session's card in Calendar) starts a new entry for it.
  For a planned session the entry is linked to it, so it counts towards the outcome.

**Emergency Exit** ends committed blocking on every device and marks a planned session as Ended early. The timer
keeps running, without blocking; stop it if you're done.

When a planned session ends, its blocking lifts. If its entry still runs, it carries on as an ordinary timer, and
the session shows that it ran over.

## Where it shows

- **Timer bar**: a red **Until 12:00** badge with a lock while committed blocking holds. It opens what blocks,
  where the timer stands, **Start tracking again** and **Emergency Exit…**. Before you start, a set length with Block
  on shows a lock on the length chip.
- **Menu bar**: "Blocking · locked", what blocks until when ("Planned session · until 12:00"), a countdown, and
  whether the timer runs or is stopped.
- **Calendar**: the session in progress is an outline behind its entry, with "blocking until 12:00".

## How it works

Commitments (`FocusCommitment` in SumCore) are kept on the shared timer on the hub (see [SYNC.md](SYNC.md)), so
every device knows about them whether or not a timer runs. Every Mac blocks for them, and the iPhone's "Is sum.
Focus On" Shortcut reads them through the Macs' sync. Scheduled blocks are worked out by each Mac from the synced
schedules. A planned session starts once per occurrence: if you stop its entry, no Mac starts it again.
