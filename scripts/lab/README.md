# Coach Lab scripts

**LAB ONLY. This branch (`lab/*`) must never be merged to `main` or deployed to production.**

Helpers for a throwaway "Coach Lab" copy of the app: a lab server (`apps/web`
with `COACH_LAB_MCP=1`) that serves a sanitized, single-user database and a
read-only MCP endpoint (`POST /api/mcp`) for a bridge running on the user's own
computer.

| Script | Purpose |
| --- | --- |
| `make-lab-db` (`make-lab-db.mjs`) | Sanitized single-user copy of a SQLite DB |
| `run-lab-server` | Generate lab env, `next build`, `next start` |
| `mint-lab-session` (`.mts`) | Bearer token for one user of the lab DB |

Needs Node >= 20.20 and `npm ci` done in `apps/web` (`run-lab-server` does it if
`node_modules` is missing). Compatible with macOS bash 3.2.

```sh
scripts/lab/make-lab-db --source /path/to/whoop_data.db --out ~/coach-lab/coach-lab.db --keep-user 1
scripts/lab/run-lab-server --db ~/coach-lab/coach-lab.db        # builds, then serves 127.0.0.1:3790
scripts/lab/mint-lab-session --db ~/coach-lab/coach-lab.db --user 1 --out ~/coach-lab/bridge.token
```

## make-lab-db

`--source <sqlite> --out <path> --keep-user <id> [--force]`

* Opens the source **read-only**, copies with SQLite's online backup API
  (consistent with WAL), and scrubs only the copy. The copy is built as
  `<out>.partial` and renamed to `<out>` only after every step and check
  succeeded, so a failed run never leaves an unscrubbed file at `<out>`.
* Refuses if `--out` is the source file, if `--out` exists without `--force`, or
  if the `--out` filename does not contain `lab`.
* Prints table names and row counts only, never values. Output file is `0600`
  and `VACUUM`ed (no freed pages holding old values).

### What it wipes

Tables emptied entirely:

| Table | Why |
| --- | --- |
| `sessions` | legacy opaque bearer tokens (`token`) |
| `device_tokens` | APNs push tokens (`token`) |
| `integrations` | Whoop **and Garmin** OAuth tokens/credentials (`access_token`, `refresh_token`, `raw`; Garmin lives in the same table with `provider='garmin'`) |
| `webhook_events` | raw Whoop webhook payloads for every user; has no `user_id`, so it cannot be filtered |
| `credential_health` | provider credential probe state (`credential`); meaningless without credentials |
| `ai_generation_state` | failure backoff keyed by a hash of the API key (`key_hash`) |
| `environment_daily` | ownerless weather cache keyed by `location_key` (a coarse location); refetched on demand |
| `server_logs`, `client_logs`, `route_logs`, `perf_metrics` | free-text diagnostics that can echo URLs, headers or error bodies |

Columns set to `NULL` on the kept user's row:

* `user_settings.anthropic_key`, `anthropic_key_version`, `cursor_key`,
  `cursor_key_version` (per-user Anthropic / Cursor API keys; the rest of the
  row, e.g. timezone, goals, system prompt, is kept).

Other users' data:

* every row with `user_id` different from `--keep-user` (or `NULL`) in **every**
  table that has a `user_id` column;
* `chat_messages` / `chat_message_attachments`, which have no `user_id` but hang
  off `chat_threads`, are pruned to the kept user's threads;
* `app_settings` per-user markers (`...:<other id>`); feature-flag overrides and
  other global settings are kept;
* `users` rows other than `--keep-user` (the kept row keeps `apple_sub`, because
  Apple's `sub` is stable per team, so Sign in with Apple from the lab app maps
  to the same user).

Kept on purpose, with a reason in `BENIGN_SUSPICIOUS` in the script:
`chat_attachments.ciphertext/key_version` (images encrypted with the production
`VAULT_KEY`, undecryptable on the lab's fresh key), `app_settings.key`,
`chat_threads.context_tokens`, `user_settings.monthly_token_cap`,
`garmin_activities.type_key`, `users.apple_sub`.

**Fail closed:** after scrubbing, the script scans every column name of every
non-wiped table for credential-looking names
(`token|secret|passw|cookie|credential|cipher|api_key|key|auth|sub`). A match
that is neither wiped, nulled nor listed as benign aborts the run with the
column name and no output file, so a future schema change cannot silently leak
a new credential column.

## run-lab-server

`--db <lab db> [--env <file>] [--port 3790] [--host 127.0.0.1] [--public-origin <url>] [--rotate] [--no-build]`

* Refuses a DB whose filename lacks `lab`, and refuses to run if
  `apps/web/.env`, `.env.local`, `.env.production` or `.env.production.local`
  exist (Next.js would load them into the lab process).
* Writes a lab env file (default: `<db without extension>.env`, mode `0600`) once,
  with fresh random `JWT_SIGNING_KEY` and `VAULT_KEY`. Re-running reuses it;
  `--rotate` regenerates it (and invalidates minted sessions).
* Runs `npm ci` if `node_modules` is absent, then `next build --webpack`, then
  `next start`, all under `env -i`: the server sees **only** the variables
  below; nothing from the calling shell (Whoop/Garmin client secrets, APNs key,
  LLM keys…) is inherited.

### Env vars the lab server gets

| Variable | Value | Why |
| --- | --- | --- |
| `COACH_LAB_MCP` | `1` | enables `POST /api/mcp` |
| `APPLE_BUNDLE_ID` | `com.georgenijo.coach.lab` | audience for Sign in with Apple from the lab iOS app |
| `WHOOP_DB_PATH` | the lab DB | which SQLite file to open |
| `JWT_SIGNING_KEY` | random, base64, 32 bytes | signs/verifies session bearer tokens (only thing needed to authenticate) |
| `VAULT_KEY` | random, base64, 32 bytes | encrypts new per-user secrets if any are ever written; fresh, so no production ciphertext decrypts |
| `PUBLIC_ORIGIN` | `https://georges-mac-mini-1.tail1fdfb0.ts.net:8790` | origin used for redirects behind the tailnet proxy |
| `PORT`, `HOSTNAME` | `3790`, `127.0.0.1` | listener |
| `NEXT_TELEMETRY_DISABLED` | `1` | |
| `PATH`, `HOME`, `TMPDIR`, `LANG` | passthrough | node/npm |

Deliberately **unset**: `WHOOP_CLIENT_ID/SECRET`, `WHOOP_STATE_SECRET`,
`WHOOP_REDIRECT_URI`, `WHOOP_REFRESH_SECRET`, `APNS_*`, `ANTHROPIC_API_KEY`,
`CURSOR_API_KEY`, `ADMIN_APPLE_SUB`, `WHOOP_REAUTH_PUSH`, `COACH_FAILURE_ALERTS`,
`GARMIN`, and `APPLE_SERVICES_ID`. With `APPLE_SERVICES_ID` unset the web
sign-in gate in `src/proxy.ts` is dormant (no web sign-in on the lab), so an
unauthenticated `POST /api/mcp` reaches the route and gets the JSON-RPC 401
instead of the proxy's `{"error":"unauthorized"}`. Every API route still calls
`requireAuth`.

### Nothing here can refresh tokens or push

* The `integrations` table is empty, so `getValidAccessToken` returns `null`
  before any refresh is attempted (no `refresh_token` to send) and
  `WHOOP_CLIENT_SECRET` is never read.
* `iOS POST /api/sync` against the lab server: auth succeeds, `runWhoopSync`
  finds no Whoop credentials and returns `success:false`, and the route replies
  `500 {"ok":false,"error":"..."}` and writes a `sync_logs` error row. It makes no
  outbound Whoop request and does not crash. The Garmin path is off (`GARMIN`
  unset; also `runGarminSync` never throws). The Coach tools exposed by
  `/api/mcp` exclude `trigger_whoop_sync`.
* Push: `device_tokens` is empty, so every sender's per-device loop has nothing to
  send to and never reaches APNs (`sendAlertToToken` would throw
  `ApnsConfigError` with `APNS_*` unset, but is never called), and the
  reauth/failure push modes (`WHOOP_REAUTH_PUSH`, `COACH_FAILURE_ALERTS`)
  default off. The iOS app may register a lab device token in the lab DB
  (`POST /api/devices/register`); that still cannot send, since the lab holds no
  APNs key.
* Verified end to end: `POST /api/sync` with a lab session returns
  `500 {"ok":false,"error":"auth: No valid Whoop token; re-auth required"}` in
  ~2 ms and the server stays up.

## mint-lab-session

`--db <lab db> --user <id> --out <file> [--env <lab env file>]`

Signs a session JWT with the app's own `signSessionToken` (the code behind
`/api/auth/apple`) using `JWT_SIGNING_KEY` from the lab env file (default
`<db without extension>.env`), after checking the user exists in the lab DB.
Writes the token to `<file>` with mode `0600`; the token is never printed.
Refuses a DB whose filename lacks `lab`. The token only validates against the
lab server that owns that env file (30-day expiry).

## `POST /api/mcp` contract (for bridge authors)

See `apps/web/src/coach-mcp/lab-http.ts`. Stateless MCP Streamable HTTP:
one JSON-RPC 2.0 message per `POST`, `application/json` responses, no SSE,
`Mcp-Session-Id` accepted and ignored, `GET` → 405. Auth is
`Authorization: Bearer <session token>` only (cookies are ignored); missing or
bad → HTTP 401 with a JSON-RPC error body. Disabled (404) unless
`COACH_LAB_MCP=1`. Tools: `query_recovery`, `query_sleep`, `query_strain`,
`query_workouts`, `query_naps`, `query_steps`, `query_journal`,
`query_daily_snapshot`, `query_workout_plans` (`COACH_LAB_MCP_TOOL_NAMES` in
`src/coach-mcp/tool-policy.ts`).
