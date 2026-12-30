# Blocking on iPhone and iPad

On the Mac, sum. blocks apps and websites itself. On iPhone and iPad it can't: Apple only lets apps block other
apps through Screen Time's developer tools (Family Controls), and those need the paid Apple Developer Program, even
for an app you never publish. So on iOS sum. uses two free tools instead:

- **Shortcuts**, which asks sum. whether a focus block is on whenever a distracting app opens, and sends you back to
  the Home Screen if so. Soft: it can be switched off in Shortcuts.
- **Screen Time**, iOS's own limits, set by hand to the same hours. Hard: lock it with a passcode.

```mermaid
flowchart LR
    open["You open Instagram"] --> auto["Shortcuts automation<br/>When Instagram is opened"]
    auto --> ask{"Is sum. Focus On?"}
    ask -- "true" --> home["Go to Home Screen"]
    ask -- "false" --> use["Instagram opens"]
    mac["Mac: schedules,<br/>running blocks,<br/>Emergency Exit"] -- "synced through hub" --> ask
```

## When is a block on?

"Is sum. Focus On" answers true while any of these holds:

- a focus timer with **Block** on runs on this iPhone or iPad, timed or running until you stop it;
- a focus timer with Block on runs on one of your Macs (it arrives with the device's last sync, so open sum. on the
  phone now and then). A timer that runs until stopped counts for up to 12 hours after the Mac's last sync, so a Mac
  that went to sleep mid-timer doesn't block your phone forever;
- one of your schedules is running. Schedules are edited in Settings on the Mac and sync to every device, so
  they work even offline once synced. An Emergency Exit on the Mac lifts a scheduled block everywhere.

A timer with Block off only tracks time (like a plain Toggl timer): it never counts as a block. Every timer starts
with the Block choice you used last; flip it with the Block chip next to the project.

Settings on the iPhone shows whether a block is on and the schedules it knows about.

## 1. The app-opened automation (soft block)

1. Open **Shortcuts › Automation**, tap **+**, choose **App**.
2. Tap **Choose**, pick every app to block (Instagram, TikTok, YouTube…), tick **Is Opened**, then **Run Immediately**
   and turn off **Notify When Run**. Tap **Next**.
3. **New Blank Automation**. Add **Is sum. Focus On**.
4. Add **If**: *Is sum. Focus On* **is true** › add **Go to Home Screen** inside it.

Opening a blocked app during a block now flashes it and returns you to the Home Screen. sum. tracks app use with
"When App Is Opened" automations too; keep this one separate, with only the apps to block.

## 2. Tap a sticker to start or end focus (like Brick)

Any cheap NFC sticker works (NTAG213). iPhone only: iPads have no NFC reader.

1. **Shortcuts › Automation › + › NFC**, tap **Scan**, hold the sticker to the top of the iPhone, name it.
2. **Run Immediately**, then **New Blank Automation**, add **Toggle sum. Focus** (set the minutes, or 0 to run until
   you tap again).

Tapping the sticker starts a session; tapping it again ends it. Keep the sticker somewhere inconvenient (another
room, the office) so ending a block takes a walk. A timed or scheduled block on a Mac still ends only through
Emergency Exit.

## 3. Screen Time (hard block)

Set these once, by hand, to match your Mac schedules:

- **Settings › Screen Time › Downtime**: **Scheduled**, **Customize Days**, the same hours as your sum. schedules.
  During Downtime only the apps in **Always Allowed** open; add your work apps there.
- **Settings › Screen Time › App Limits**: a 1-minute daily limit on Social and Entertainment, if you want them off
  all day.
- **Settings › Screen Time › Content & Privacy Restrictions › App Store, Media, Web & Games › Web Content ›
  Limit Adult Websites**: add youtube.com and the rest of your block list under **Never Allow** to block those sites
  in Safari at all times.
- **Lock Screen Time Settings** with a passcode. Have someone else choose it, or write it down and put it away:
  that is what makes it hard to skip.

These can't follow your Mac schedules automatically; Screen Time can only be changed by hand or by an app with the
paid developer tools.

## If you later get the paid account

sum. could then block apps itself on iPhone and iPad (the same Restricted screen as Screen Time), follow your
schedules even when closed, and read NFC stickers inside the app, like Brick, Bloom, Opal and Foqos do.
