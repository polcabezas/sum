# sum. and Google Calendar: what goes where

Part 1 is how it worked before. Part 2 is the model that replaced it (built: see
[google-calendar-setup.md](google-calendar-setup.md) for how it behaves now). One change from the proposal: other
calendars are read-only, enabled in Settings and shown or hidden in the Calendar sidebar, and "Plan a session here"
replaces tracking a calendar.

## Part 1: before

### The three kinds of thing

| Thing | Lives in | Shown in Calendar tab as |
|---|---|---|
| **Planned session** (a plan: start, end, task, project, blocking on/off, repeat) | sum., synced across devices by the hub | Dashed block |
| **Focus entry** (what actually ran) | sum. | Solid block |
| **Google event** (anything else in your calendars) | Google | Muted block in the calendar's colour, read-only |

### Per calendar (Settings › Integrations)

- **Shown**: its events appear in the Calendar tab as context. They count in no totals and start nothing.
- **Track events** (off by default): its upcoming timed events become planned sessions automatically.
- **Default**: the calendar new planned sessions are written to. A session's card can pick another, or **Only in sum.**

### Flows

```mermaid
flowchart LR
    P["Planned session"] -- "always: create, move, rename, delete" --> G1["sum.'s event<br/>(marked sumSession=1)"]
    E["Focus entry of a planned session"] -- "after it ran: real times + task" --> G1
    G1 -- "edits in Google, only while still upcoming" --> P
    G2["Other Google events"] -. "shown only" .-> C["Calendar tab"]
    G2 -- "Track in sum. / tracked calendar" --> P
    T["Timer started by hand"] -. "never" .-> G1
```

- **sum. → Google:** every planned session with a calendar has one event there. Moving it to another calendar moves
  the event (fixed today: before, the session was lost).
- **Google → sum.:** only sum.'s own events (edits and deletions, while still upcoming), events you **Track in sum.**,
  and events of tracked calendars.
- **After a session:**
  - **Ran:** its entry replaces the plan. The Google event is rewritten with the real times, so the plan is lost there.
  - **Didn't run (missed):** sum. shows it as missed (an ended plan with no entry). Google still shows the event as
    planned, with nothing saying it was missed.
- **Timers started by hand never reach Google.**
- **Sessions start only on a Mac** that is awake with sum. open. If none is, the session is missed. iPhone and iPad
  show the session and can edit it.

### What is confusing today

1. **Google shows no difference between done, missed and still to come.**
2. **Once a session runs, the plan is overwritten**, so "what I planned vs. what I did" can't be compared.
3. **Three switches per calendar** (Shown, Track, Default) answer one question: what is this calendar to sum.?
4. **Planned sessions mix with your other events** in whatever calendar is the default, so they're hard to hide or
   filter in Google.
5. **"Happened" is all or nothing:** 5 minutes of a 2-hour plan counts as done.
6. **Hand-started timers never reach Google**, so its picture of your day is incomplete. That's fine, but it should
   be a choice.

## Part 2: the model now

### A. One role per calendar instead of three switches

| Role | Shown | sum. writes to it | Its events become sessions |
|---|---|---|---|
| **Hidden** | no | no | no |
| **Context** (default) | yes, muted | no | no, unless you press **Track in sum.** |
| **Tracked** | yes | results only (what happened) | yes: every upcoming timed event |
| **sum.'s calendar** (one per account) | yes | everything sum. plans or logs | n/a, they're already sum.'s |

**Recommended:** on first connect, sum. offers to **create a calendar named "sum."** in the account and makes it
sum.'s calendar. Everything sum. writes then sits in one calendar you can show, hide or recolour in Google. This
replaces "Default" and fixes problem 4.

### B. Four global choices (Settings › Integrations)

1. **Where new planned sessions go:** sum.'s calendar *(default)* · Ask every time · Only in sum.
2. **What reaches Google:**
   - Planned sessions *(default)*
   - Planned sessions and all focus entries, so hand-started timers also appear, in sum.'s calendar
   - Nothing (read-only)
3. **After a session runs:**
   - Rewrite the event with what happened *(today's behaviour)*
   - **Keep the plan, mark the result** *(recommended default)*: the event keeps its planned times, and its title
     gets the outcome (for example "✓ Writing · 1h 42m of 2h"). Plan vs. reality stays readable in both apps.
4. **Missed sessions in Google:**
   - **Mark as missed** *(default)*: the title becomes "✗ Writing (missed)" and the event is set to *free*
   - Leave as planned
   - Delete

### C. One clear status for every planned occurrence

Computed in SumCore and shown the same way on every device and in Google:

| Status | Rule | In sum. | In Google (if marked) |
|---|---|---|---|
| **Upcoming** | before its start | dashed | as planned |
| **Running** | started, not ended | dashed and frozen, lock | as planned |
| **Done** | entries cover ≥ 80% of the plan | solid; plan shown as outline | "✓ title" |
| **Partial** | entries cover 10–80% | solid entry plus dashed remainder | "◐ title · 34m of 2h" |
| **Ended early** | stopped by Emergency Exit | as Partial, plus an exit marker | "◐ title · ended early" |
| **Missed** | ended with under 10% covered | hatched grey | "✗ title (missed)", free |
| **Skipped** | removed before its start (one occurrence of a series) | not shown | instance deleted |

The 80% / 10% thresholds could be one setting ("counts as done at: 50 / 80 / 100%").

### D. Tracked Google events stay Google's

Today, an event you **Track** gets sum.'s marker, and sum. may change it, including its times after it runs. Proposed:
sum. never moves or retitles an event it didn't create. A tracked event's result goes:

- in sum. (the status above), and
- optionally, as a small private note in the event's description,

so other people's meeting invites are never edited.

### E. What changes in code (estimate)

- **SumCore:**
  - `PlannedOutcome` (the status table, with coverage computed from entries), tested.
  - `CalendarRole` replaces `hiddenCalendars` / `trackedCalendars` / `defaultCalendar`, migrated from them.
- **GoogleCalendarService:**
  - creates the "sum." calendar (`POST /calendars`), which needs the `calendar.app.created` scope
  - outcome-titled writes
  - focus-entry logging (keyed by entry ID, so no duplicates)
  - no writes to tracked events
- **UI:**
  - a role picker per calendar
  - the four choices
  - status styles in `CalendarGrid`
  - a status line on the session card
