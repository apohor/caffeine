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

Status is as of `main` at e3d0420 (iOS build ios-v0.1.1). The `PR` column is the planned change; it is filled in with the PR number as each
one merges.

## Parity table

### Home (`HomePage`)

| Web feature | iOS today | Plan | PR |
| --- | --- | --- | --- |
| Machine tile: online, spotty, unreachable, address | partial (Brew shows connection state) | (a) Home dashboard | home |
| Profiles tile with count | missing | (a) | home |
| Shots tile with count and last sync | missing | (a) | home |
| Recent shots (3) with duration, yield, peak | partial (Brew shows only the last shot) | (a) | home |
| Machine status panel: temperature, weight, preheat state, tare, next preheat | partial (readings only) | (a) | home |
| Quick actions: preheat, tare | missing | (a) | machine control |

### Live (`LivePage`)

| Web feature | iOS today | Plan | PR |
| --- | --- | --- | --- |
| Live stream over the machine socket, connection pill | present (`MachineConnection`) | | |
| Pressure, pump flow, weight, temperature tiles | present | | |
| Yield tile (gravimetric flow, g/s) | partial (decoded, not shown) | (a) | machine control |
| Phase chip (extracting, purging, ready) and profile time | partial (state text only) | (a) | machine control |
| Live chart: pressure, pump flow, yield, weight, dashed temperature | partial (`ShotChart` draws weight, flow, pressure) | (a) add yield and temperature lines | shot detail |
| Loaded profile name | present | | |
| Pick a profile and load it (the web sends stop, waits 300 ms, loads, retries once after 700 ms on a 409), then start | missing | (a) `profile/load`, `action/start`, same stop-then-load and 409 retry | machine control |
| Start, Stop, Purge, Tare, Raise (home), Exit | missing | (a) `action/<name>` | machine control |
| Scale shot recording (Decent Scale, Bookoo) | present (iOS only; web has no scale) | | |

### Profiles (`ProfilesPage`, `ProfileDetailPage`)

| Web feature | iOS today | Plan | PR |
| --- | --- | --- | --- |
| List the machine's profiles with image, author, temperature, final weight | missing | (a) `profile/list` | profiles |
| Import a profile by pasting JSON (new id so it never overwrites) | missing | (a) `profile/save`, paste or Files import | profiles |
| AI name suggestion for an imported profile | missing | (b) `POST /v1/profile-name` | coach 1.2 |
| Profile detail: name, temperature, final weight | missing | (a) | profiles |
| Variables list and edit | missing | (a) | profiles |
| Stages: dynamics, exit triggers, limits; edit numbers | missing | (a) | profiles |
| Raw JSON view and replace | missing | (a) | profiles |
| Save to machine | missing | (a) `profile/save` | profiles |
| Profile image: the machine's own art | missing | (a) `profile/image/<hash>.png` | profiles |
| Profile image: upload your own | missing | (c) photo picker; image kept on the phone, shown in the app only (the machine takes no custom art) | profiles |
| Profile image: AI-generated | missing | (b) `POST /v1/profile-image`, only when the coach has an image provider key; the button is hidden otherwise | last, see "Open" |

### Shots (`HistoryPage`, `ShotDetailPage`)

| Web feature | iOS today | Plan | PR |
| --- | --- | --- | --- |
| List: name, time, duration, yield, peak pressure, sparkline, rating | partial (no sparkline or peak) | (a) | shot list |
| Delete a shot | present (swipe) | | |
| Sync history from the machine (`/api/v1/history`), sync status, manual sync | missing (iOS records only shots it saw live or on a scale) | (a) `history` merged by machine shot id | history sync |
| Shot chart: pressure, pump flow, yield, weight, zoom (no temperature on the web) | partial (weight, flow, pressure; no yield, no zoom) | (a) | shot detail |
| Shot summary: samples, duration, peak pressure, peak flow, final weight, profile | partial (no samples count, no peak flow, no profile row) | (a) | shot detail |
| Feedback: rating 1 to 5 | present | | |
| Feedback: note, bean, grind | present | | |
| Feedback: grind RPM | missing | (a) | shot detail |
| Voice note (record, transcribe into the note) | missing | (c) see "Transcription" | shot detail |
| AI analysis: score, rating label | partial (score only) | (b) existing `/v1/analyze`, richer display | shot detail |
| AI analysis sections: numbers, preparation, recipe changes, suggestions as cards | partial (summary shown as one inline-markdown paragraph, headings and lists lost) | (a) parse the markdown on the phone, as `analysisSections.ts` does | shot detail |
| Apply a recipe change from the analysis to the profile (set variable, set or remove exit trigger) | missing | (a) `profile/get` then `profile/save`; port of `ApplyProfileChange` | shot detail |
| Coach: next-pull suggestion with confidence, before and after | partial (change and rationale; no confidence, before, after) | (b) existing `/v1/coach`, show all fields | shot detail |
| Coach: apply the suggestion to the profile | missing | (a) | shot detail |
| Coach: sibling shots on the same profile | present | | |
| Compare two shots (pick a peer on the same profile, cached result, metric diffs, likely cause, next move) | missing | (b) `POST /v1/compare` | coach 1.2, compare |
| Cached AI results per shot | present (stored on the shot) | | |

### Beans (`BeansPage`)

| Web feature | iOS today | Plan | PR |
| --- | --- | --- | --- |
| Add, edit, delete a bag: name, roaster, origin, process, roast level, roast date, notes | present | | |
| Use a bag now (auto-tag new shots) | present | | |
| Stop using the active bag (clear active) | missing | (a) | beans |
| Archive a bag, Archived list | missing | (a) `isArchived` on `BeanRecord` | beans |
| Default grind size and default grind RPM per bag, shown as the shot's placeholders | missing | (a) | beans |
| Scan a photo of the bag to fill the form | missing | (c) + (b) see "Bean from photo" | beans |
| Days off roast | present | | |

### Settings (`SettingsPage`)

| Web feature | iOS today | Plan | PR |
| --- | --- | --- | --- |
| Machine preferences editor (time zone, time-zone sync, update channel, sounds, heat on boot, auto preheat, heating timeout, auto purge, auto start, stage skipping, partial retraction, 24-hour clock, idle screen, debug options, SSH, hostname, USB mode, telemetry) | missing | (a) `GET/POST settings`, one-key patches as the web does | machine settings |
| Advanced read-only list of other settings | missing | (a) | machine settings |
| Preheat now | missing | (a) `action/preheat` | machine control |
| Preheat schedules (name, time, weekdays, enabled; last and next trigger) | missing | (c) see "Preheat schedules" | preheat |
| Notifications: shot finished, analysis ready, test notification | missing | (c) see "Notifications" | notifications |
| AI providers, keys, models, per-feature provider choice | not applicable | difference on purpose, see below | |
| AI usage and cost ledger | not applicable | difference on purpose, see below | |
| Machine address and discovery | present (iOS only: the web server has the address in its config) | | |
| Pro, restore purchases, quota, auto-analyze (iOS only) | present | | |

## The (c) decisions

**Notifications.** Web Push needs a server that holds the machine connection and a push endpoint. The hosted coach cannot see a machine on
someone's Wi-Fi, so remote push (APNs) would need a relay that does not exist and would add a server that holds users' machine addresses.
Chosen: local notifications. "Shot finished" is posted when the app sees the shot end (foreground, or for the short time iOS keeps a
backgrounded app running), and "Analysis ready" when the app's own analysis returns. Shots pulled while the app was suspended are picked up
by history sync the next time the app opens, without a notification. The Settings text says so. No APNs key or capability is needed.

**Preheat schedules.** The web server does not use a machine schedule endpoint (it runs its own scheduler; the `auto_preheat` setting only holds the boiler at a temperature), and iOS
cannot run code at a set minute while an app is closed (background tasks run at the system's choice, not on time). Chosen: schedules kept on
the phone (same fields as the web: name, time, weekdays, enabled) that post a repeating local notification at that time with a "Preheat now"
action; tapping it opens the app and sends `action/preheat`. If the app is open at the time it preheats by itself, as the web server would.
The schedule screen says: "iPhone can't start your machine by itself when Caffeine is closed. At the set time you get a notification, and
one tap preheats." Not chosen: a background task (unreliable timing, would silently miss mornings), and an always-on server (the thing this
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

- History sync: `GET /api/v1/history` returns every shot with all samples in one body. The sync PR decodes it in a stream-friendly way, downsamples traces to 1500 points as the coach upload does, and stores only shots not yet seen by machine id.
- The new coach endpoints send bean text, profile JSON and shots to the coach and its AI provider. The Settings About text and the privacy page wording are owner-approved text; the PRs that add the endpoints flag this instead of editing policy pages.
- A notification action without the foreground option may run `action/preheat` in iOS's short background run; the preheat PR tries that first.

- AI profile art needs an OpenAI or Gemini key on the hosted coach (it runs on Anthropic only) and costs per image. It is built last, and
  its button stays hidden until the coach reports that it can do it. If it is never turned on, it stays a documented difference.
