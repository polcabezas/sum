# Exact iPhone and iPad times

iOS tells no app what else is on screen. Shortcuts can say when an app opens or closes, but loses track in quick
switches. Apple keeps its own log of every app that comes to the front, and shares it between one person's devices. A
Mac can read it, so the Macs do, for everyone.

| | Live estimate | Exact |
| --- | --- | --- |
| From | Shortcuts on the iPhone or iPad | Apple's log (`~/Library/Biome/streams/restricted/App.InFocus/remote`) |
| When | at once | when Apple passes it on, often hours later |
| Source | `iosShortcut` | `iosScreenTime` |

Each Mac reads the whole log (about 4 weeks) every 5 minutes: `ScreenLogReader` reads, `ScreenLog` turns events into
visits, `ScreenLogUpdate` works out what changes.

- **Same result on every Mac.** A session's ID is device + app + start, and its edit date is when it ended. A visit only
  comes in once it can't grow any more.
- **Only added, never changed.** Sessions edited or deleted by hand stay so, and days the log has forgotten stay.
- **Estimates go only where the log is settled.** Later ones wait. A category picked by hand, or "I wasn't watching",
  moves to the exact session.
- **Which device?** The one whose Shortcuts sessions began at the same moments. Names come from Shortcuts too, else from
  the App Store.
- **No access, or a format Apple changed:** the estimates stay, and Settings says so.

Music apps left open in Shortcuts count for at most 10 minutes live, anything else for 3 hours.

## Before sum.

Once, each Mac also brings in its own days before sum. tracked it, from macOS's usage database
(`knowledgeC.db`, copied, read, deleted). These are estimates (source `imported`): the database doesn't notice when
nobody is there. Scores start on 15 December 2026, or the first day a Mac tracked live if later:
live tracking began on the 12th, but with gaps until the 15th. No estimate goes into a day with a score.
