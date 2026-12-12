# iPhone app parity with the web app

Goal: whatever the web app does, the iPhone app does too, or the difference is on purpose and the reason is written here.

The two apps differ in one way that shapes everything below. The web app is a Go server (`cmd/caffeine`) that sits next to the machine:
it proxies the Meticulous API, keeps shots in SQLite, holds the user's own AI keys and sends Web Push. The iPhone app has no server. It talks to
the machine on the LAN itself (socket.io for live data, HTTP `/api/v1/...` for everything else), keeps data on the phone (SwiftData), and
gets AI from the hosted coach (`cmd/caffeine-coach`, App Store-verified, Pro-gated for the paid features).

Plan kinds:

- **(a) port**: the iPhone calls the machine itself, as the web server does.
- **(b) coach**: needs a new endpoint on the hosted coach, with the same App Store proof and gating as `/v1/analyze` and `/v1/coach`.
- **(c) native**: the web mechanism cannot exist on a phone, so the phone uses what iOS offers. The choice and its limit are stated.

Status was written against `main` at e3d0420 (iOS build ios-v0.1.1). The `iOS today` column keeps that starting point. The `PR` column
says where each row landed: **#6** is the iPhone bundle (this change), **#7** the coach 1.2 endpoints (merged, live as v1.2.0 once the infra pin
merges). A row marked `-` in `PR` was already present.

## Parity table

### Home (`HomePage`)

| Web feature | iOS today | Plan | PR |
| --- | --- | --- | --- |
| Machine tile: online, spotty, unreachable, address | partial (Brew shows connection state) | (a) Home dashboard | #6 |
| Profiles tile with count | missing | (a) | #6 |
| Shots tile with count and last sync | partial (count; no last-sync time) | (a) | #6 (count), see Open |
| Recent shots (3) with duration, yield, peak | partial (Brew shows only the last shot) | (a) | #6 |
| Machine status panel: temperature, weight, preheat state, tare, next preheat | partial (readings; no preheat state or next preheat, as iOS has no machine schedule) | (a) | #6 (readings), see Open |
| Quick actions: preheat, tare | missing | (a) | #6 |

### Live (`LivePage`)

| Web feature | iOS today | Plan | PR |
| --- | --- | --- | --- |
| Live stream over the machine socket, connection pill | present (`MachineConnection`) | | |
| Pressure, pump flow, weight, temperature tiles | present | | |
| Yield tile (gravimetric flow, g/s) | partial (decoded, not shown) | (a) | #6 |
| Phase chip (extracting, purging, ready) and profile time | partial (state text only) | (a) | #6 |
| Live chart: pressure, pump flow, yield, weight, dashed temperature | partial (`ShotChart` draws weight, flow, pressure) | (a) add temperature line; yield line not built | #6 (temperature), see Open |
| Loaded profile name | present | | |
| Pick a profile and load it (the web sends stop, waits 300 ms, loads, retries once after 700 ms on a 409), then start | missing | (a) `profile/load`, `action/start`, same stop-then-load and 409 retry | #6 |
| Start, Stop, Purge, Tare, Raise (home), Exit | partial (all but Exit; Continue and Reset added) | (a) `action/<name>` | #6, Exit see Open |
| Scale shot recording (Decent Scale, Bookoo) | present (iOS only; web has no scale) | | |

### Profiles (`ProfilesPage`, `ProfileDetailPage`)

| Web feature | iOS today | Plan | PR |
| --- | --- | --- | --- |
| List the machine's profiles with image, author, temperature, final weight | missing | (a) `profile/list` | #6 |
| Import a profile by pasting JSON (new id so it never overwrites) | missing | (a) `profile/save`, paste or Files import | #6 |
| AI name suggestion for an imported profile | missing | (b) `POST /v1/profile-name` | #7 (service), #6 (app) |
| Profile detail: name, temperature, final weight | missing | (a) | #6 |
| Variables list and edit | missing | (a) | #6 |
| Stages: dynamics, exit triggers, limits; edit numbers | missing | (a) | #6 |
| Raw JSON view and replace | missing | (a) | #6 |
| Save to machine | missing | (a) `profile/save` | #6 |
| Profile image: the machine's own art | missing | (a) `profile/image/<hash>.png` | #6 |
| Profile image: upload your own | missing | (c) photo picker; image kept on the phone, shown in the app only (the machine takes no custom art) | #6 |
| Profile image: AI-generated | missing | (b) `POST /v1/profile-image`, only when the coach has an image provider key; the button is hidden otherwise | not built, see "Open" |

### Shots (`HistoryPage`, `ShotDetailPage`)

| Web feature | iOS today | Plan | PR |
| --- | --- | --- | --- |
| List: name, time, duration, yield, peak pressure, sparkline, rating | partial (no sparkline or peak) | (a) | #6 |
| Delete a shot | present (swipe) | | |
| Sync history from the machine (`/api/v1/history`), sync status, manual sync | partial (automatic sync on every connect, newest 30 not yet held; no status or manual button) | (a) `history`, a shot within 30 s of a held one counts as the same shot | #6, status see Open |
| Shot chart: pressure, pump flow, yield, weight, zoom (no temperature on the web) | partial (weight, flow, pressure; no yield, no zoom) | (a) | #6 |
| Shot summary: samples, duration, peak pressure, peak flow, final weight, profile | partial (no samples count, no peak flow, no profile row) | (a) | #6 |
| Feedback: rating 1 to 5 | present | | |
| Feedback: note, bean, grind | present | | |
| Feedback: grind RPM | missing | (a) | #6 |
| Voice note (record, transcribe into the note) | missing | (c) see "Transcription" | #6 |
| AI analysis: score, rating label | partial (score only) | (b) existing `/v1/analyze`, richer display | #6 |
| AI analysis sections: numbers, preparation, recipe changes, suggestions as cards | partial (summary shown as one inline-markdown paragraph, headings and lists lost) | (a) parse the markdown on the phone, as `analysisSections.ts` does | #6 |
| Apply a recipe change from the analysis to the profile (set variable, set or remove exit trigger) | missing | (a) `profile/get` then `profile/save`; port of `ApplyProfileChange` | #6 |
| Coach: next-pull suggestion with confidence, before and after | partial (change and rationale; no confidence, before, after) | (b) existing `/v1/coach`, show all fields | #6 |
| Coach: apply the suggestion to the profile | missing | (a) | #6 |
| Coach: sibling shots on the same profile | present | | |
| Compare two shots (pick a peer on the same profile, cached result, metric diffs, likely cause, next move) | missing | (b) `POST /v1/compare` | #7 (service), #6 (app) |
| Cached AI results per shot | present (stored on the shot) | | |

### Beans (`BeansPage`)

| Web feature | iOS today | Plan | PR |
| --- | --- | --- | --- |
| Add, edit, delete a bag: name, roaster, origin, process, roast level, roast date, notes | present | | |
| Use a bag now (auto-tag new shots) | present | | |
| Stop using the active bag (clear active) | missing | (a) | #6 |
| Archive a bag, Archived list | missing | (a) `isArchived` on the bag | #6 |
| Default grind size and default grind RPM per bag, shown as the shot's placeholders | missing | (a) | #6 |
| Scan a photo of the bag to fill the form | missing | (c) + (b) see "Bean from photo" | #6 |
| Days off roast | present | | |

### Settings (`SettingsPage`)

| Web feature | iOS today | Plan | PR |
| --- | --- | --- | --- |
| Machine preferences editor (time zone, time-zone sync, update channel, sounds, heat on boot, auto preheat, heating timeout, auto purge, auto start, stage skipping, partial retraction, 24-hour clock, idle screen, debug options, SSH, hostname, USB mode, telemetry) | missing | (a) `GET/POST settings`, one-key patches as the web does | #6 |
| Advanced read-only list of other settings | missing | (a) | #6 |
| Preheat now | missing | (a) `action/preheat` | #6 |
| Preheat schedules (name, time, weekdays, enabled; last and next trigger) | partial (time, weekdays, enabled; no name, no last or next trigger) | (c) see "Preheat schedules" | #6 |
| Notifications: shot finished, analysis ready, test notification | partial (finished and ready; no test notification) | (c) see "Notifications" | #6, test see Open |
| AI providers, keys, models, per-feature provider choice | not applicable | difference on purpose, see below | |
| AI usage and cost ledger | not applicable | difference on purpose, see below | |
| Machine address and discovery | present (iOS only: the web server has the address in its config) | | |
| Pro, restore purchases, quota, auto-analyze (iOS only) | present | | |

## The (c) decisions

**Notifications.** Web Push needs a server that holds the machine connection and a push endpoint. The hosted coach cannot see a machine on
someone's Wi-Fi, so remote push (APNs) would need a relay that does not exist and would add a server that holds users' machine addresses.
Chosen: local notifications. "Shot finished" is posted when the app sees the shot end (foreground, or for the short time iOS keeps a
backgrounded app running), and "Analysis ready" when the app's own analysis returns. Shots pulled while the app was suspended are picked up
by history sync the next time the app opens, without a notification. No APNs key or capability is needed.

**Preheat schedules.** The web server does not use a machine schedule endpoint (it runs its own scheduler; the `auto_preheat` setting only holds the boiler at a temperature), and iOS
cannot run code at a set minute while an app is closed (background tasks run at the system's choice, not on time). Chosen: schedules kept on
the phone (time, weekdays, enabled; no name yet) that post a repeating local notification at that time with a "Preheat now"
action; tapping it opens the app and sends `action/preheat`. If the app is open at the time, the notification shows as a banner and still needs the tap
(the app does not preheat by itself). The schedule screen explains that the phone cannot start the machine when Caffeine is closed. Not chosen: a background task (unreliable timing, would silently miss mornings), and an always-on server (the thing this
app avoids).

**Transcription.** The web records audio and a server sends it to an OpenAI or Gemini speech model with the user's key. On the phone, iOS
already transcribes speech on the device. Chosen: a microphone button on the note field that uses the Speech framework on-device
recognition when the language supports it, and the keyboard's dictation key otherwise (always available, nothing to build). With the on-device recognizer no audio leaves the
phone; the dictation-key fallback is Apple's keyboard and may use Apple's servers, as any iOS text field. No coach endpoint, no new provider key, no quota.

**Bean from photo.** The web uploads the photo to OpenAI vision with the user's key. The hosted coach's provider is Anthropic and
`internal/ai` has no Anthropic vision path. Chosen: the phone reads the bag with Apple's Vision text recognition (on device, the photo
never leaves the phone), then sends only the recognised text to a new coach endpoint `POST /v1/bean-text`, which returns the same fields as
the web's extractor. The user reviews the filled form before saving, as on the web.

## Differences on purpose

- **AI provider keys, model choice, image and speech provider settings, AI usage ledger.** The iPhone app uses the hosted coach, so there is
  no per-user key or provider to configure and nothing for the phone to show as cost. Quota (free left, Pro left today) is shown instead.
- **Shot history lives on the phone**, not in a server database; analysis and coach results are stored on each shot.
- **Web Push, VAPID, subscriptions** are replaced by local notifications (above).
- **Server-side preheat schedule** is replaced by reminders that preheat on one tap (above).
- **The web `/api/live/ws` hub and proxy** are replaced by the phone's own connection to the machine.

## Coach service changes (release 1.2.0)

All new endpoints take the same `Proof` and return `401 unverified` / `402 quota` as the existing ones, and a failed model call is
refunded.

| Endpoint | Body | Answer | Gate |
| --- | --- | --- | --- |
| `POST /v1/compare` | proof, `a` and `b` shots (as `/v1/analyze`), their ratings and notes | `{comparison: {model, markdown}, quota}` | Pro (like `/v1/coach`) |
| `POST /v1/profile-name` | proof, `profile`, `current_name` | `{suggestion: {name, reason}, quota}` | Pro |
| `POST /v1/bean-text` | proof, `text` (recognised from the bag) | `{bean: {...}, quota}` | Pro |

Which of these should be free is a plan-limit decision for the owner; this plan follows the existing rule (free tier = analysis only).

## Open

- **History sync** (done in #6): `GET /api/v1/history` returns every shot with every point in one body. The app parses it once, keeps the
  newest 30 shots it does not have (by machine id, or a start time within 30 s of one it holds), and downsamples each to 1500 points as the coach upload does. A very long history is
  still read into memory once per sync; a streaming parse is not done.
- **Not built, deliberately small** (parity gaps left for a later PR): the Exit (abort) control, a yield line on the live and shot charts, Home's
  last-sync time, a history sync status line and manual sync button, a schedule name with last and next trigger, a test notification.
  Older shots than the newest 30 trickle in 30 per connect.
- **Privacy wording** (owner): the new coach endpoints send bean text (never the photo), a profile's JSON and shots to the coach and its AI
  provider. The Settings About text, the paywall feature list and the privacy page are owner-approved text; this change edits none of them.
  Each screen that sends something says so in its own footer.
- **Free or Pro** (owner): compare, profile name and bean scan are Pro-only, the same rule as `/v1/coach`.
- **Preheat reminders** (done in #6): the notification action uses the foreground option, so tapping "Preheat now" opens the app, which sends
  the command. The background-only variant was not tried.
- **AI profile art** is not built. It needs an OpenAI or Gemini image key on the hosted coach (it runs on Anthropic only) and costs per
  image. That is an account-holder step (the key); until it is turned on the web's "generate image" stays a documented difference. The own-photo
  picture is done.
- **Not checked on a device**: nothing in #6 was run against a real machine or on a simulator by the author; the checks are the unit tests
  and the CI build.
