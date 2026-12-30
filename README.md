<div align="center">

<img src="Sum/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-256.png" alt="sum. app icon" width="96" height="96" />

# sum.

**A private, cross-device time tracker, focus timer, and distraction blocker for Mac, iPhone, and iPad.**

[![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat&logo=swift&logoColor=white)](https://swift.org)
[![Platforms](https://img.shields.io/badge/Platforms-macOS%2015%2B%20%7C%20iOS%2018%2B%20%7C%20iPadOS%2018%2B-111111?style=flat&logo=apple&logoColor=white)](#getting-started)
[![Zero Dependencies](https://img.shields.io/badge/Dependencies-None-2E80E0?style=flat)](#architecture)
[![License: GPL v3](https://img.shields.io/badge/License-GPL%20v3-2E80E0?style=flat)](LICENSE)

</div>

<p align="center">
  <img src="docs/assets/overview-mac.jpg" alt="sum. Overview on macOS — Focus Score ring, Daily Coach, KPI tiles, and Time by Kind chart" width="900" />
</p>

---

**sum.** automatically records which apps and websites you use across your Apple devices, classifies every minute into five clear kinds, computes a transparent daily **Focus Score (0–100)**, and pairs a shared focus timer with committed app & website blocking and two-way Google Calendar planning.

Everything is local-first in SwiftData. Multi-device sync runs through a tiny, zero-dependency Python hub on your own private network (e.g. Tailscale) — no third-party cloud, no subscriptions, and no telemetry.

---

## Highlights

- **Daily Overview & Coach** — A North Star Focus Score ring paired with a Daily Coach narrative card, KPI tiles with period-over-period trends, an interactive mini-ring calendar drawer, and kind breakdowns.
- **Planned Focus & Two-Way Google Calendar** — A borderless week/day calendar grid where you drag to schedule focus blocks, view your other calendars read-only, and sync planned sessions two-way with a dedicated `sum.` calendar in Google Calendar — complete with Done / Partial / Missed outcomes.
- **Shared Cross-Device Timer & Live Activities** — Start a focus timer on your Mac and watch it live on your iPhone Lock Screen and Dynamic Island (`ActivityKit`, compatible with a free Personal Team).
- **Committed Distraction Blocking** — Separates *tracking* from *blocking*. Soft blocks end when the timer stops; committed blocks (planned sessions, timed blocks, or Mac schedules) hold until their end time — blocking both macOS apps and websites via the bundled browser extension — and can only be lifted via **Emergency Exit**.
- **Automatic Mac Tracking + Exact iOS Reconciliation** — Tracks active apps and browser tab domains on macOS, captures live iOS estimates via Shortcuts automations, and reconciles exact iPhone/iPad usage automatically from Apple's synced Screen Time log.
- **Deep Analytics & Personal Baselines** — Every daily metric is charted against your own 30-day normal range (interquartile band), with active/inactive day filtering, work-hour patterns, project reports, and personal records.
- **Private Self-Hosted Sync Hub** — A ~230-line Python 3 standard-library server (`Server/sum_hub.py`) that syncs sessions, rules, icons, the shared timer, and a daily Markdown brief (`brief.md`) over your private Tailscale network.

---

## How Time Is Classified

Every tracked minute is sorted into one of five kinds:

| Kind | What it means |
| --- | --- |
| **Work** | Moving your projects forward — engineering, design, writing, planning, meetings. |
| **Learning** | Deliberately getting better — courses, docs, tutorials, reading. |
| **Leisure** | Chosen rest — entertainment and social apps on their own. |
| **Distraction** | Leisure during a focus entry (on any device), or simultaneous with work on a Mac. |
| **Neutral** | System & utility time — Finder, Settings, messages, and unreviewed apps. Never costs points. |

> **Work** and **Learning** count as focus time. Tagging an entry with `@App` (for example `@YouTube`) turns that app into **Learning** during that entry across all devices — and lets it through Mac website blocking if chosen before the block began.

---

## The Focus Score (0–100)

```text
Focus Score = Focus Points − Leisure Cost − Distraction Cost
```

Every minute is counted once across all devices, recomputed directly from sessions so past days always follow the same transparent rules (`Packages/SumCore/Sources/SumCore/FocusScore.swift` and `FocusAttention.swift`):

| Component | Formula |
| --- | --- |
| **Focus points** | `min(1, focus ÷ goal) × (60 + 40 × deep share)` — default goal is 4 h on active weekdays (customizable in Settings). |
| **Leisure cost** | `3.5 × hours²` — every hour of deep work beyond your goal earns 30 min of guilt-free leisure first. |
| **Distraction cost** | `15 × hours + 5 × hours²`, plus 2 minutes per interruption. |

- **Deep work** = unbroken focus stretches of 20+ minutes across any mix of work apps and devices. Brief dips into messages or utilities (≤ 5 min) don't break a streak; entertainment or idle gaps (> 45 s) do.
- **Music & passive use** = up to 2 minutes in a music app is free (picking a song); anything marked *"I wasn't watching"* on the Timeline is excluded from the score.
- **Active vs. inactive days** = inactive days still show full data, but stay out of averages, trends, and normal ranges. You can toggle any individual day from Overview.

---

## Screens

| Screen | What it does |
| --- | --- |
| **Overview** | Single-day Focus Score ring, Daily Coach insights, KPI tiles, breakdown charts, top apps & sites, and calendar drawer. Swipe left/right between days on iPhone. |
| **Calendar** | Borderless week/day planner combining planned focus sessions, tracked entries, and read-only Google Calendar events. |
| **Timeline** | Chronological multi-device lanes (Mac, iPhone, iPad) with live tracking, one-tap recategorization, and *"I wasn't watching"* toggles. |
| **Analytics** | 30-day normal ranges, full metric histories, active/inactive day strips, working hours, categories, projects, devices, and records. |
| **Rules** | One-tap *Needs Review* inbox, custom categories, domain/app auto-categorization rules, and block list management. |
| **Settings** | Sync hub status, device names, Focus Goal & active weekdays, Mac tracking & Full Disk Access status, Notifications, Google Calendar accounts, Shortcuts setup, sample data, and JSON/CSV export. |

### macOS

| Calendar & Planned Focus | Multi-Device Timeline |
| :---: | :---: |
| <img src="docs/assets/calendar-mac.jpg" alt="sum. Calendar with planned focus sessions and Google Calendar sync" width="440" /> | <img src="docs/assets/timeline-mac.jpg" alt="sum. Multi-device Timeline across Mac and iPhone" width="440" /> |
| **Analytics & Trends** | **Menu Bar & Committed Blocking** |
| <img src="docs/assets/analytics-mac.jpg" alt="sum. Analytics Focus Score trend and breakdown" width="440" /> | <img src="docs/assets/menubar-mac.jpg" alt="sum. macOS Menu Bar popover with locked blocking countdown" height="360" /> |

### iPhone

<p align="center">
  <img src="docs/assets/overview-ios.jpg" alt="sum. iPhone Overview with Focus Score and Liquid Glass Coach card" width="210" />
  &nbsp;
  <img src="docs/assets/calendar-ios.jpg" alt="sum. iPhone Calendar with planned focus sessions and live timer" width="210" />
  &nbsp;
  <img src="docs/assets/timer-ios.jpg" alt="sum. iPhone Focus Timer dial and controls" width="210" />
  &nbsp;
  <img src="docs/assets/analytics-ios.jpg" alt="sum. iPhone Focus Score Analytics" width="210" />
</p>

---

## Architecture

```text
sum/
├── project.yml                  XcodeGen project spec (macOS 15+, iOS/iPadOS 18+)
├── Config/
│   ├── Sum.xcconfig             Shared build settings
│   └── Google.xcconfig.example  Template for optional Google OAuth Client ID (gitignored)
├── Packages/SumCore/            Pure Swift domain logic, Focus Score, analytics, sync math & unit tests
├── Sum/
│   ├── App/                     App entry point, macOS MenuBarExtra, and root navigation
│   ├── Persistence/             SwiftData models, store, and caches
│   ├── Sync/                    Self-hosted hub sync engine and real-time shared timer sync
│   ├── Tracking/                macOS activity tracker, browser tab inspector, blocker, and Screen Time log reader
│   ├── Integrations/Google/     OAuth 2.0 (PKCE) & two-way Google Calendar service
│   ├── LiveActivity/            iOS Lock Screen & Dynamic Island Live Activity manager
│   ├── Notifications/           Actionable stale-timer & daily check-in notifications
│   ├── Intents/                 App Intents for iOS Shortcuts tracking, blocking, and NFC stickers
│   ├── Views/                   Brief, Calendar, Timeline, Analytics, Focus, Rules, Settings, MenuBar
│   └── Resources/
│       └── BrowserExtension/    Manifest V3 companion extension for macOS website blocking
├── SumWidgets/                  WidgetKit extension for Focus Live Activities
├── Server/
│   ├── sum_hub.py               Zero-dependency Python 3 sync hub
│   └── sum-hub.service          systemd user unit for the sync hub
└── docs/                        Deep-dive guides (sync, blocking, Google Calendar, Screen Time log, motion)
```

---

## Getting Started

### Option A: Download macOS DMG

Download the latest `Sum-*-macOS.dmg` from [GitHub Releases](https://github.com/polcabezas/sum/releases/latest) and drag **Sum.app** into **Applications**.

> **First launch (macOS Gatekeeper):** Because the prebuilt DMG is ad-hoc signed without a paid Apple Developer ID, clear the download quarantine flag once before opening:
> ```bash
> xattr -cr /Applications/Sum.app
> ```

### Option B: Build from Source (Mac, iPhone & iPad)

#### Prerequisites

- **Xcode 26+** (Swift 6)
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`)
- macOS 15+ / iOS 18+ / iPadOS 18+
- A free Apple ID (Personal Team) — no paid Apple Developer Program membership is needed.

### 1. Build & Run

```bash
git clone https://github.com/polcabezas/sum.git
cd sum
xcodegen generate
open Sum.xcodeproj
```

In Xcode:
1. Update the **Bundle Identifier** (e.g. `com.yourname.sum` and `com.yourname.sum.widgets`) and select your **Signing Team** under **Signing & Capabilities** for both the `Sum` and `SumWidgets` targets.
2. Build and run on Mac, iPhone, or iPad.

> **Tip:** Want to explore the UI immediately? Flip **Settings › Demo mode** on to switch every screen to 100% synthetic multi-device history, mock calendar events, and a mock active timer (your real data stays untouched and never mixes with demo data).

### 2. Optional: Multi-Device Sync Hub

To sync across your Mac, iPhone, and iPad, run `Server/sum_hub.py` on any always-on machine (e.g. a Linux server, Raspberry Pi, or Mac) exposed privately over [Tailscale](https://tailscale.com/):

```bash
# Run the hub locally on 127.0.0.1:8791 (data stored in ~/sum by default)
python3 Server/sum_hub.py

# Expose HTTPS exclusively to your private tailnet
tailscale serve --bg --https=8443 http://127.0.0.1:8791
```

Then enter your hub's Tailscale URL (`https://<your-host>.<your-tailnet>.ts.net:8443`) in **Settings › Sync** on each device. For systemd setup and protocol details, see [docs/SYNC.md](docs/SYNC.md).

### 3. Optional: Mac Website Blocking & Exact iOS Logs

- **Website blocking (macOS):** Load `Sum/Resources/BrowserExtension` as an unpacked extension in Chrome, Arc, Brave, or another Chromium-based browser. It connects over `ws://127.0.0.1:47823` to enforce active focus blocks. See [docs/BLOCKING.md](docs/BLOCKING.md).
- **Exact iPhone/iPad screen time:** Grant `sum.` **Full Disk Access** on your Mac (*System Settings › Privacy & Security › Full Disk Access*) so it can read Apple's synced Screen Time log every 5 minutes. See [docs/SCREEN-LOG.md](docs/SCREEN-LOG.md).

### 4. Optional: iPhone & iPad Shortcuts (Live Tracking & Blocking)

- **Live tracking:** In Apple **Shortcuts › Automation › App**, trigger **sum. → Log App Opened** and **Log App Closed** (with *Run Immediately* enabled).
- **Soft blocking & NFC focus triggers:** Pair **Is sum. Focus On** with *Go to Home Screen*, or tap an NTAG213 NFC sticker to run **Toggle sum. Focus**. See [docs/IPHONE-BLOCKING.md](docs/IPHONE-BLOCKING.md).

### 5. Optional: Google Calendar Integration

`sum.` uses OAuth 2.0 with PKCE (no client secret required). Copy the example config and add your own Google Cloud OAuth Client ID:

```bash
cp Config/Google.xcconfig.example Config/Google.xcconfig
```

Follow the step-by-step setup in [docs/google-calendar-setup.md](docs/google-calendar-setup.md).

---

## Testing

The core domain, scoring, analytics, sync, calendar, and notification engines live in `SumCore` and are tested with Swift Testing:

```bash
cd Packages/SumCore && swift test
```

---

## Documentation

- [docs/SYNC.md](docs/SYNC.md) — Hub architecture, merge semantics, and shared timer protocol
- [docs/BLOCKING.md](docs/BLOCKING.md) — Soft vs. committed blocking and Emergency Exit
- [docs/IPHONE-BLOCKING.md](docs/IPHONE-BLOCKING.md) — iOS Shortcuts blocking, NFC stickers, and Screen Time pairing
- [docs/SCREEN-LOG.md](docs/SCREEN-LOG.md) — Reconciling exact iOS/iPadOS times from Apple's synced log
- [docs/google-calendar-setup.md](docs/google-calendar-setup.md) — Google Cloud OAuth setup and two-way sync behavior
- [docs/MOTION.md](docs/MOTION.md) — Motion, navigation, and interaction guidelines
- [docs/RELEASING.md](docs/RELEASING.md) — Cutting releases and automated macOS DMG builds

---

## License

`sum.` is licensed under the [GNU General Public License v3.0](LICENSE). You are free to build, use, and modify it for personal or work use; any distributed derivative must remain open source under GPL-3.0.
