# Google Calendar: setup

sum. writes your planned focus sessions to Google Calendar and shows your Google events in its Calendar tab. To
talk to Google it needs an OAuth client ID from a Google Cloud project of your own. This page explains how to create
one and where to put it. It takes about ten minutes. You don't need a client secret, a paid Apple developer account or
any entitlement.

Until the ID is in place, the app builds and runs as before. Settings › Integrations shows "Not configured yet".

## 1. Create the Google Cloud project

1. Open <https://console.cloud.google.com/> and sign in with the Google account that should own the project. It
   doesn't have to be one of the accounts you'll connect.
2. Project picker (top left) › **New project**. Name it, for example `sum`. Create it and select it.
3. **APIs & Services › Library**: search for **Google Calendar API** and press **Enable**.

## 2. Configure the OAuth consent screen

Under **APIs & Services › OAuth consent screen** (called **Google Auth Platform** in newer consoles):

1. **Branding / App information**: app name `sum.`, your email as the user support and developer contact. Leave the
   logo empty: a logo triggers Google's brand verification.
2. **Audience**: user type **External**. Publishing status starts as **Testing**.
3. **Test users**: add every Google account you'll connect in sum. (for example your personal and work addresses).
   While the app is in Testing, only these accounts can sign in.
4. **Data access / Scopes**: add these scopes. sum. asks for them at sign-in either way; listing them here makes the
   consent screen match.
   - `openid`, `.../auth/userinfo.email`, `.../auth/userinfo.profile`: who the account is (email, name, picture)
   - `https://www.googleapis.com/auth/calendar.calendarlist.readonly`: the list of your calendars, with names and
     colours
   - `https://www.googleapis.com/auth/calendar.events.readonly`: read the events of your calendars
   - `https://www.googleapis.com/auth/calendar.app.created`: make the calendar "sum." and change its events

   sum. can change nothing in your other calendars, and it can't share or delete any calendar.

### Testing vs. In production: refresh tokens expire after 7 days in Testing

While an External app is in **Testing**, Google expires its refresh tokens after **7 days**. sum. then marks the
account "Reconnect" in Settings › Integrations, and one click signs you in again. You can avoid this in two ways:

- **Stay in Testing** and reconnect once a week. This is the simplest option, with no warning screens.
- **Publish the app** (Audience › **Publish app** › In production) without submitting it for verification. Refresh
  tokens then last. At sign-in Google shows a "Google hasn't verified this app" screen, which you pass through
  **Advanced › Go to sum. (unsafe)**. Unverified apps that use sensitive scopes such as the Calendar ones are limited
  to 100 users, which is plenty for personal use.

Google also keeps at most 100 live refresh tokens per account for each client. Reconnecting many times only drops the
oldest tokens.

## 3. Create the OAuth client ID

**APIs & Services › Credentials › Create credentials › OAuth client ID** (or **Clients › Create client**):

| Field | Value |
| --- | --- |
| Application type | **iOS** (also for the Mac app; see below) |
| Name | `sum. (Apple)` |
| Bundle ID | `com.polcabezas.sum` |
| App Store ID / Team ID | leave empty |

Press **Create** and copy the **Client ID**. It looks like
`1234567890-abc…xyz.apps.googleusercontent.com`. An iOS client has **no client secret**, so there is nothing else to
copy.

**Why the iOS type works for the Mac too.** Google's documentation says that for iOS *and* macOS apps the OAuth
client must be the iOS type. sum. signs in the same way on both platforms:

- It uses OAuth 2.0 for installed apps, with PKCE (S256), so the app ships no secret.
- Sign-in opens in `ASWebAuthenticationSession`: the system's sign-in sheet, which shares the browser's Google
  session.
- Google sends you back to `com.googleusercontent.apps.<your-id>:/oauth2redirect`. That is the reversed client ID,
  which Google allows for iOS clients automatically, so you register no redirect URI in the console.
  `ASWebAuthenticationSession` receives that address itself, so the app registers no URL scheme and needs no
  entitlement. Both work with a free personal team.

## 4. Put the client ID in the build

The ID goes in a gitignored file next to the committed template:

```sh
cp Config/Google.xcconfig.example Config/Google.xcconfig
```

Edit `Config/Google.xcconfig` so it holds your ID, without quotes:

```
SUM_GOOGLE_CLIENT_ID = 1234567890-abc…xyz.apps.googleusercontent.com
```

Then build and run the app as usual (`xcodegen generate` is only needed if you add files). The value reaches the
app like this:

```mermaid
flowchart LR
    A["Config/Google.xcconfig<br/>(gitignored)"] -->|"#include? in Config/Sum.xcconfig"| B["Build setting<br/>SUM_GOOGLE_CLIENT_ID"]
    B -->|"$(SUM_GOOGLE_CLIENT_ID)"| C["Info.plist key<br/>SumGoogleClientID"]
    C --> D["GoogleConfig.oauth<br/>(read at launch)"]
```

`Config/Google.xcconfig` is listed in `.gitignore`. Never commit it. The client ID isn't a secret the way a password
is, but it belongs to your project. If the file is missing, the build uses an empty value and Google stays off.

## 5. Connect your accounts

In sum.: **Settings › Integrations › Connect Account**. Sign in, allow access, and repeat for each account. On first
connect sum. makes a calendar named **sum.** in the account (another device that connects later finds it, by its
description, rather than making a second one).

- **sum.'s calendar** is sum.'s: every planned session is written there, and every timed event you add to it in Google
  becomes a planned session. It isn't listed with the others: its events are the Calendar tab's planned sessions.
- **Every other calendar** is read-only context. Turn it **on** in Settings to load it; on ones appear in the
  Calendar tab's sidebar, where you **show or hide** them. Off ones aren't read at all. Calendars added in Google
  later start off.
- **Plan a session here** on another calendar's event makes a session in "sum." at its time. It moves when that event
  moves; if the event is deleted, the session asks whether to stay. The event itself is never changed.

Accounts belong to each device: tokens live in that device's Keychain (service `com.polcabezas.sum.google`, one item
per account). Connect an account on every Mac or iPhone that should show its events. **Disconnect** revokes sum.'s
access at Google and deletes the tokens. Planned sessions stay in sum.

An account connected before sum. had its own calendar shows **Reconnect** in Settings; connecting again grants the new
permissions and makes "sum.". Sessions written to other calendars before then move into "sum." (their old events stay
where they were: delete them in Google if you like). Ones that were linked to an event there follow it instead.

## What reaches Google (Settings › Integrations)

| Choice | Options (default first) |
|---|---|
| New planned sessions | In "sum." · Only in sum. |
| What reaches Google | Planned sessions · Sessions and all entries · Nothing |
| After a session | Keep the plan, mark the result · Rewrite with what ran |
| Missed sessions | Mark as missed · Leave as planned · Delete |

**Outcomes.** A finished planned session is **Done** when entries cover at least 80% of it, **Partial** from 10%,
**Ended early** when Emergency Exit ended it, and **Missed** below 10%. The entries that count: the one the shared
timer left for it, entries linked by hand (**Link an entry**), and entries with the same project (or task) within 5
minutes of it. Marked in Google, the event keeps its planned times; its title shows the outcome ("✓ Writing",
"◐ Writing · 1h 12m of 2h", "✗ Writing (missed)") and its description what ran. A missed one shows as free. In sum.
the plan stays as an outline behind the entries, and its card offers **Mark as done** and **Link an entry**.

With **Sessions and all entries**, focus entries of the last two weeks that aren't from a plan are written to "sum."
too, marked so sum. shows them as entries, not sessions.

## When sum. talks to Google

Nothing polls. sum. contacts Google only at these moments:

- **While the Calendar tab is on screen:** when it appears or changes week, then every 5 minutes while it stays
  visible. Each request sends the calendar's ETag, so an unchanged week costs one short "304 Not Modified".
- **When the app comes to the front:** it sends pending writes and reads back changes to sum.'s events
  (`updatedMin`, so only what changed comes down).
- **A couple of seconds after you change a planned session**, and when a session ends.

## Limitations

- **Planned sessions start on their own on Macs only**: the first Mac awake starts one on the shared timer and the
  others join it (one entry). If none is awake, an iPhone or iPad with sum. open offers **Start** on it; nothing starts
  it by itself there, so a session no device ran is missed.
- **Repeating sessions**: Daily, Weekdays and Weekly, with an optional end and skipped days. Google's more complex
  rules (every 2 weeks, a set number of times) aren't read back. If you move a single instance of a sum. series in
  Google, that move isn't applied.
- **Other calendars are read-only.** To change one of their events, open it in Google Calendar from its card.
- **The Mac keychain may ask for permission** to use the "com.polcabezas.sum.google" item after the app is re-signed
  (for example a build with another signing identity). Choose **Always Allow**.
- **In Testing status, accounts need reconnecting every 7 days.** See above.
