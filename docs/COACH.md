# Hosted coach service (`caffeine-coach`)

The iPhone app's AI coach runs as a small service built from the same `internal/ai` code as the self-hosted server. The app has no
account: each request carries Apple-signed proof, which the service checks offline against Apple Root CA G3.

- `app_transaction`: `AppTransaction.shared`'s JWS. Required. The free tier is counted per app transaction (one per Apple account).
- `transaction`: the current Pro subscription's signed transaction, when there is one.

## Endpoints

| Method and path | Body | Answer |
| --- | --- | --- |
| `GET /healthz` | | `ok` |
| `POST /v1/status` | proof | `{pro, pro_until, free_per_month, free_left, pro_left_today}` |
| `POST /v1/analyze` | proof and `shot` | `{analysis, quota}`. Free tier or Pro. |
| `POST /v1/coach` | proof, `shot`, `siblings` (up to 5 recent shots) | `{suggestion, quota}`. Pro only. |
| `POST /v1/compare` | proof, `a` and `b` (shots as for analyze, each with its `rating` and `note`) | `{comparison: {model, created_at, markdown}, quota}`. Pro only. The same pair is charged once, in either order. |
| `POST /v1/profile-name` | proof, `profile` (the machine's profile JSON), `current_name` | `{suggestion: {model, created_at, name, reason}, quota}`. Pro only. |
| `POST /v1/bean-text` | proof, `text` (up to 4000 characters the phone read off a bag; the photo stays on the phone) | `{bean: {name, roaster, origin, process, roast_level, roast_date, notes, confidence}, model, quota}`. Pro only. |

`501 {"error":"not_available"}` is a service built without that helper. Errors: `401 {"error":"unverified"}`, `402 {"error":"quota","reason":"free_used"|"pro_required"|"pro_daily_cap"}`, `400` (`bad_shot`, `bad_profile`, `bad_text`) for a bad
request, `503` when the AI provider is busy, `502` otherwise. A failed model call is not counted, and asking again about the same shot in
the same period is not counted twice. A resend still calls the model, so each charged request may be sent again 3 times in its period for free (retries, "analyze again");
every resend after that is charged like a new call, and when the allowance is spent it gets the normal `402`.

A `shot` is `{id, name, profile_name, source, taste, dose_g, grind, rating, note, bean, profile, samples}` where `source` is
`meticulous`, `decent_scale` or `bookoo` and each sample is `{t, w, f, p, temp}` (seconds, grams, g/s, bar, °C). Scale shots are analyzed
with weight and flow only.

## What it stores

One SQLite table of counts: a hash of who (the app transaction id or the subscription's original transaction id), the day or month, the
feature and a hash of the shot id. No shot data, names or notes. Rows older than three months are deleted daily.

## Running it

```sh
COACH_BUNDLE_ID=dev.apohor.caffeine \
COACH_PRODUCTS=dev.apohor.caffeine.pro.monthly,dev.apohor.caffeine.pro.yearly \
COACH_ENVIRONMENT=Sandbox \
ANTHROPIC_API_KEY=... \
go run ./cmd/caffeine-coach
```

| Variable | Default | |
| --- | --- | --- |
| `COACH_BUNDLE_ID` | | Required. The app's bundle id. |
| `COACH_PRODUCTS` | | Required. Comma-separated Pro product ids. |
| `COACH_ENVIRONMENT` | `Production` | `Sandbox` accepts TestFlight and sandbox purchases. Run one service per environment. |
| `COACH_FREE_PER_MONTH` | `5` | Free analyses per Apple account per month. `0` turns the free tier off. |
| `COACH_PRO_PER_DAY` | `40` | Fair-use cap per subscriber per day, analysis and coach together. |
| `COACH_DB` | `coach.db` | SQLite file. |
| `ADDR` | `:8080` | |
| `AI_PROVIDER` | first with a key | `anthropic`, `openai` or `gemini`, with `*_API_KEY` and optional `*_MODEL`. |

`Dockerfile.coach` builds a distroless image. The service must sit behind HTTPS (the app only accepts an https `COACH_URL`); terminate
TLS at the ingress or load balancer.

`build.yml` publishes it as `ghcr.io/apohor/caffeine-coach` on every `vX.Y.Z` tag. On Kubernetes (k3s, Argo CD), use the chart in
[`deploy/helm/caffeine-coach`](../deploy/helm/caffeine-coach/README.md).
