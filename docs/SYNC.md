# How sync works

Every device saves its data locally first, then syncs with one self-hosted hub over Tailscale. Devices never
talk to each other, so any of them can be off and the rest keep syncing.

## The big picture

```mermaid
flowchart LR
    subgraph tailnet["Your Tailscale network (private, encrypted)"]
        mini["Mac mini"]
        mbp["MacBook Pro"]
        iphone["iPhone"]
        ipad["iPad"]
        hub[("Sync Hub<br/>~/sum")]
        mini <--> hub
        mbp <--> hub
        iphone <--> hub
        ipad <--> hub
    end
    hub --> agents["Local scripts & AI assistants<br/>read the files in ~/sum"]
```

The hub is the only part that has to be on. Running it on an always-on host lets your Macs sleep without
stopping the iPhone, iPad, or other Macs from syncing.

## On one device

```mermaid
flowchart LR
    track["Tracking<br/>(apps, sites, focus sessions,<br/>Shortcuts on iPhone)"] --> store[("Local store<br/>(SwiftData)")]
    store --> screens["Every screen<br/>reads only from here"]
    store -- "own sessions, 3 s after a change" --> up["Upload<br/>PUT /v1/devices/&lt;this device&gt;"]
    down["Download<br/>GET /v1/devices?exclude=&lt;this device&gt;"] -- "at launch, on open,<br/>every minute in front,<br/>every 5 min otherwise" --> store
    store -- "Mac only, after each sync" --> brief["Upload brief<br/>PUT /v1/brief"]
```

The app never waits for the network: it writes to its own store, and every screen reads only from there. Sync runs
alongside. The device uploads its own sessions 3 seconds after a change, and right after each Shortcut runs on
iPhone. It downloads the other devices at launch, whenever the app opens, every minute while it is in front, and every 5 minutes otherwise. After
each sync, the Mac also uploads today's and this week's brief (`brief.md`).

## Between devices

```mermaid
sequenceDiagram
    participant iPhone
    participant Hub as Sync Hub
    participant Mac as Mac mini
    Note over Mac: asleep or off
    iPhone->>Hub: PUT its sessions
    Hub->>Hub: write devices/iphone.json
    Note over Mac: wakes up later
    Mac->>Hub: GET every other device
    Hub-->>Mac: iPhone, iPad and MacBook files
    Mac->>Mac: merge into its local store
    Mac->>Hub: PUT its own sessions, then the brief
```

The iPhone never needs the Mac: it hands its sessions to the hub, and the Mac collects them whenever it next syncs.
The same holds in every direction, for all devices. Local scripts or AI assistants can skip the apps entirely and read the
files directly from the hub's `~/sum` directory.

## What is on the hub

| File | What it holds |
|---|---|
| `~/sum/devices/<device-id>.json` | One file per device, rewritten on every upload: its sessions (focus entries carry their task and project), plus the shared categories, labelling rules and projects; a Mac's also carries its blocked attempts per day (`blocked`) |
| `~/sum/brief.md` | The latest one-page brief: score, trends against the previous period, insights |
| `~/sum/icons/` | One icon per app and site, the one every device shows (`IconIdentity`, `ActivityIconStore`). A Mac that has the app shares its own icon; until then, or for apps no Mac has, it is the App Store's or the site's |
| `~/sum/README.md` | How to read the files (for scripts or AI assistants) |

The server is `Server/sum_hub.py` (standard library only), run by `Server/sum-hub.service` on 127.0.0.1:8791;
`tailscale serve` puts HTTPS in front of it for the tailnet only.

## Rules and limits

- **No write conflicts.** Each device writes only its own file on the hub, so two devices never overwrite each other.
- **Edits merge by time.** When the same session, category, rule or project was changed on two devices, the newest
  edit wins.
- **Tailnet access rules.** If your tailnet uses explicit ACLs, allow each device to reach the sync hub on TCP 8443.
- **Offline is fine.** Tracking keeps going into the local store. The next upload sends the device's full history,
  not just changes, so nothing is lost.
- **Private to your tailnet.** The hub has no public port and no password. Only devices signed in to your Tailscale
  can reach it, and traffic is encrypted end to end.
- **iPhone and iPad sync only while sum. or a Shortcut is running.** iOS allows no other background work. Tailscale
  must be connected, so set its VPN to stay on.
- **If the hub is down,** devices keep tracking and catch up when it returns.
- **Focus blocks travel too.** Each upload carries the device's running block (until when), the focus schedules
  and the last Emergency Exit. Every Mac follows the newest schedules (never while it is blocking), and the iPhone
  and iPad use them for "Is sum. Focus On" (see [IPHONE-BLOCKING.md](IPHONE-BLOCKING.md)). A timer that runs until
  stopped has no end to send, so it goes up as a 12-hour lease (`blockingUntil` = upload time + 12 h, with
  `blockingOpenEnded: true`); older apps read it as an ordinary block. A timer with Block off sends no block at all.
- **Focus entries and projects.** Each timer entry (task, project, start and end) is one focus session of the device
  that ran it, so it syncs like any session. Projects (name, colour, archived) are shared like categories: every
  device sends all of them, newest edit wins. Entries are edited and deleted only on the device that tracked them. Merging never deletes, so a deleted entry is kept
  as a zero-length entry that every device hides.
- **The shared timer.** There is one running timer across every device, kept on the hub (`timer.json`; `GET
  /v1/timer` long-polls, `PUT /v1/timer` applies a change on top of the version the device last saw, or answers 409
  with the hub's copy). Start or stop on any device and every open one follows within a second: Macs keep the long poll
  open all day, the iPhone and iPad while sum. is on screen. When two devices change it at once, a device that tries to
  start a planned occurrence the hub already runs joins it, an occurrence ended by Emergency Exit stays ended, and
  otherwise the newest change wins (`SharedTimer.local(_:winsOver:)` in SumCore). Offline, the timer works on the
  device alone and catches up. The device that ends an entry saves it; the others save the same record when they see
  it end. Its owner is the device that started it, on every device, so it is one entry either way.
  The shared timer also carries commitments: planned sessions and locked timers in progress, which keep blocking
  until their end whether or not the timer runs (see [BLOCKING.md](BLOCKING.md)).
- **Planned sessions.** Sessions planned in the Calendar tab (task, project, times, repeat, Block, Google calendar)
  travel as `planned`, shared like projects: every device sends all of them, newest edit wins, and a deletion is a
  tombstone kept 90 days so it reaches every device. A session running at the moment of a merge is never changed by
  it. The first Mac awake when one starts runs it on the shared timer and the others join, so it leaves one entry,
  `planned.<id>.<day>` (entries from before the shared timer carry a device part and still link). Google Calendar isn't on the hub: each device talks to Google itself
  (see [google-calendar-setup.md](google-calendar-setup.md)).
- **Focus goal.** The daily goal, its working days and their history travel as `goals`; the newest edit wins, so every device
  works out the same score. Days switched to active or inactive by hand travel inside it as `days`, each with its own edit
  date, so the newest choice wins day by day. Entries carry `learningApps`, the apps they use for learning, and the visits
  that follow them `learnedInEntry`. Sessions also carry `labelledByHand` (no rule relabels them) and `notWatching` (left out of the
  score) when set.
- **Older apps still read new files, and the other way round.** New fields (task, project, projects, planned,
  `blockingOpenEnded`) are optional: an older app ignores them, and a file without them decodes as before.
- **Sample data never syncs.** Records loaded from Settings › Sample data stay on the device that loaded them, and
  the brief leaves them out.

## Open points

- [ ] Uploads resend each device's full history. Fine for months of data; switch to sending only changes if files
      grow past a few MB.

## Why the numbers match

Each device works out its numbers itself, so once synced they are equal only if every device has the same data and
counts it in the same order:

- **Whole seconds.** Sessions are saved in whole seconds, as they travel. Two that start in the same second are
  ordered by ID.
- **One winner.** Of two copies of a session, the one edited last stays. Edited in the same second, every device
  picks the same one, whatever order they arrive in (`SyncOrder`).
- **Edits to another device's session** go up with the device that made them, until the hub has them. A deleted
  session is kept with no length, so every device drops its time.
- **Timer time** counts only where no device tracked any activity, whichever device started the timer.

Numbers can differ until a device has synced (a minute or so with sum. in front), and for the app in use right now.
Removing a label or category is not shared: it comes back from the other devices.
