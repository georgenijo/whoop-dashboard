<picture><source media="(prefers-color-scheme: dark)" srcset="docs/banner-dark.svg"><img src="docs/banner.svg" alt="Coach OS — a training coach across Whoop, Apple Watch and Garmin" width="100%"></picture>

# Coach OS

A personal training coach that runs on your own wearable data. Coach OS
gathers recovery, sleep, heart rate variability, resting heart rate and
workouts from **Whoop, Apple Watch (Apple Health) or Garmin** into one store.
It shows you what today should look like, answers questions from your own
numbers with the AI model of your choice, and sends structured workouts to
your Garmin watch.

It started as a Whoop dashboard (hence the repository name) and has grown into
a multi-user, multi-device product: a Next.js web app and API, a native SwiftUI
app for iPhone and iPad, and an LLM Coach that reads and writes your data through
tools. Public site: <https://coachos.georgenijo.com>.

> Coach OS is an independent, invite-only project, not a turnkey hosted
> service. The checked-in infrastructure, Apple identifiers and hostnames belong
> to the current deployment. Whoop, Apple and Garmin are trademarks of their
> owners; Coach OS is not affiliated with or endorsed by them.

## What it does

**One picture of your day, from whichever device you wear**

- Pick a main device (Whoop, Apple Watch or Garmin). Daily sleep, HRV, resting
  heart rate and activity come from it, and every screen and Coach tool reads
  from that source.
- Whoop: OAuth sync, signed real-time webhooks and a replayable dead-letter
  queue.
- Apple Health: the iOS app uploads workouts, heart rate, sleep and daily
  measurements through HealthKit with background delivery. Apple has no
  recovery, strain or sleep score, so Coach calculates its own on Whoop's
  scales, each compared with your own history, and labels them as calculated.
- Garmin: daily sleep, HRV and resting HR; activities with FIT-file heart
  rate, pace and elevation streams, route maps, lap splits, running dynamics
  and VO2 max.
- Workouts recorded by more than one device merge by time overlap, with source
  badges on each row.

**A coach you can ask**

- Persistent Coach threads on web and iOS, with image attachments, inline
  charts, a live work status and expandable receipts of every tool call.
- Each account brings its own inference: an Anthropic API key, a Cursor key
  (Claude, GPT and the other models in Cursor's catalog, via `cursor-agent`), or a personal
  ChatGPT plan connection. Models load from each provider's live catalog, with
  per-model reasoning effort.
- A provider-neutral tool registry gives every provider the same tools, all
  bound to the signed-in user (see [Coach](#coach)).
- A daily brief written when new data arrives, in your own units (km or
  miles) and local time.

**Plans that reach your watch**

- Coach writes recovery-aware workout plans that are shared between web and
  iOS.
- It builds structured Garmin workouts (warm-up, intervals with pace targets,
  recoveries, cool-down) and schedules them onto your Garmin calendar so the
  watch guides each step.

**Around it**

- Sign in with Apple (web cookie, iOS bearer token), per-user encrypted
  credentials, invite-only accounts.
- Today, Activity (training log, run detail, metric history, year) and Plans
  on web and iOS, with a shared Coach design system. The iOS app supports
  iPhone, iPad and folding layouts, plus a Coach Lab demo target with fake data.
- Push notifications, failure alerts, structured server and client logs
  (including iOS hangs and crashes), web vitals and a production build
  identity.
- A read-only Home Assistant bridge for a morning brief on a wall frame.

## Architecture

```mermaid
flowchart LR
    whoop["Whoop API<br/>OAuth, sync, webhooks"] --> api["Next.js web + API"]
    garmin["Garmin<br/>Personal API + Connect"] <--> api
    health["Apple HealthKit<br/>workouts, HR, sleep"] --> ios["SwiftUI app<br/>iPhone + iPad"]
    ios --> api
    web["Web client"] --> api
    api --> db[("SQLite<br/>shared/whoop_data.db")]
    api --> coach["Coach provider runner<br/>+ tool registry"]
    coach --> anthropic["Anthropic API"]
    coach --> cursor["cursor-agent ACP + MCP"]
    coach --> chatgpt["ChatGPT plan"]
```

SQLite is the canonical store. Health data, integrations, settings, chat
history, encrypted attachments, plans, scheduled workouts, logs and device
tokens all live in one database, scoped by `user_id`.

## Stack

| Layer | Technology |
|---|---|
| Web and API | Next.js 16.2.4 App Router · React 19.2 · TypeScript 5 · Tailwind 4 · Hono + zod-openapi |
| Native app | SwiftUI · iOS 17+ (iPhone and iPad) · HealthKit · AuthenticationServices · APNs |
| Charts, maps, UI | Recharts 3.8 · MapLibre GL · Lucide · Geist |
| Coach | Anthropic SDK · Agent Client Protocol (`cursor-agent`) · ChatGPT OAuth · stdio MCP server |
| Device data | Whoop API · Garmin Personal API and FIT SDK · Garmin Connect · HealthKit |
| Content and images | marked · DOMPurify · Sharp |
| Data | SQLite WAL via better-sqlite3 12 |
| Auth and encryption | Sign in with Apple · JOSE · TweetNaCl secretbox |
| Operations | GitHub Actions CI · pull-based auto-deploy · Xcode Cloud / TestFlight · user systemd · Cloudflare Tunnel · Fleet |

## Repository layout

```text
apps/
├── web/                 Next.js web app, API, device syncs, Coach, and DB layer
└── ios/                 SwiftUI app (and Coach Lab target) generated from project.yml
site/coachos/            Static public site, privacy policy and terms
shared/                  Canonical SQLite database location
scripts/                 Deploy, Coach inspection, benchmarks, and migrations
streamlit/whoop/         Retained Python helpers for scripts and tests only
tests/                   Python helper tests
docs/                    Architecture, decisions, contracts, and operations
infra/terraform/         Retired Oracle Cloud provisioning history
systemd/                 opti web, keepalive and auto-deploy units
prompts/                 Repository task and build prompts
```

`shared/whoop_data.db` and its WAL sidecars are intentionally gitignored.
`tokens.json` is a legacy, gitignored migration source; encrypted
`integrations` rows are the runtime source of truth.

## Local web development

### Prerequisites

- Node.js 20 and npm
- A Whoop developer application for OAuth and live sync (or use Apple Health
  or Garmin as the main device)
- Sign in with Apple web credentials for an interactive authenticated session
- A Coach credential for your account: an Anthropic or Cursor key, or a
  ChatGPT connection, added in Settings
- Python 3 only if you need the retained migration utilities or Python tests

### Setup

```bash
git clone https://github.com/georgenijo/whoop-dashboard.git
cd whoop-dashboard

# The file is not committed. openWrite() owns schema creation and migrations,
# but intentionally refuses to create an absent database file.
test -e shared/whoop_data.db || touch shared/whoop_data.db

cp .env.example apps/web/.env.local
cd apps/web
npm ci
npm run dev
```

Open <http://localhost:3000>. Build and test commands do not require production
secrets, but using the application does require a valid authenticated user.

For a complete local flow:

1. Fill the Sign in with Apple, `JWT_SIGNING_KEY`, and `PUBLIC_ORIGIN`
   variables in `apps/web/.env.local`. For browser sign-in during local
   development, use a public HTTPS origin or tunnel registered with Apple.
2. Set the web Services ID callback to
   `${PUBLIC_ORIGIN}/api/auth/apple-web/callback`.
3. Add `WHOOP_CLIENT_ID`, `WHOOP_CLIENT_SECRET`, `WHOOP_STATE_SECRET`, and
   `VAULT_KEY`.
4. Set the Whoop developer callback to
   `http://localhost:3000/api/auth/callback`.
5. Configure `ANTHROPIC_API_KEY` and/or `CURSOR_API_KEY`. Cursor turns also
   require `cursor-agent` on the service path or
   `COACH_CURSOR_AGENT_BIN` set to its absolute path.
6. Sign in, complete the onboarding flow, connect Whoop, and run the first
   sync.

The auth proxy is dormant when `APPLE_SERVICES_ID` is unset so builds and
limited diagnostics remain possible, but protected pages and API routes still
have no development-user bypass.

See [`.env.example`](.env.example) for generation commands and
[the environment and deployment guide](docs/operations/environment-and-deploy.md)
for the full variable inventory and secret boundaries.

### Commands

Run web commands from `apps/web/`.

| Command | Purpose |
|---|---|
| `npm run dev` | Start the development server on port 3000 |
| `npm test` | Run the Vitest suite once |
| `npm run test:watch` | Run Vitest in watch mode |
| `npm run lint` | Run ESLint |
| `npm run build` | Build the Coach MCP bundle and production Next.js app |
| `npm run start` | Start a completed production build |
| `npm run build:mcp` | Build only the Cursor Coach MCP server |

The load-bearing DB test rejects unscoped SQL against the health-domain
tables. A production build is required before repository changes are merged.

### Optional Python helpers

```bash
python3 -m venv venv
source venv/bin/activate
pip install -r requirements.txt
pytest tests/
```

These dependencies support vault/integration tests, migrations, and maintenance
scripts. There is no active Python sync service or Streamlit UI.

## iOS development

The native app lives in `apps/ios/`. `Coach.xcodeproj` is generated and
gitignored; `project.yml` is the source of truth.

```bash
brew install xcodegen
cd apps/ios
xcodegen generate
open Coach.xcodeproj
```

Select the `Coach` scheme in Xcode and run it on an iOS 17+ simulator or signed
device. The app currently targets `https://coach-api.georgenijo.com` by default;
`APIClient.swift` and `ClientLogger.swift` own those endpoints. A Debug-only
`COACH_DEBUG_TOKEN` environment variable can seed a simulator session.

For the shared development simulator, use the launcher instead of signing in
with Apple:

```bash
apps/ios/scripts/run-dev-simulator.sh [simulator-udid]
```

The launcher mints a normal 30-day session on Fleet node `opti`,
validates it against the production API, builds a signed Debug app, and injects
the session only into that simulator process. It never prints the signing key or
session token, and Release builds continue to require Sign in with Apple. Set
`COACH_DEV_USER_ID` to target a different development user.

The iOS app has Today, Coach, Activity and Plans tabs, with Settings one tap
away from each (devices, Garmin Connect, Coach models and keys, units). It
registers for push notifications and incrementally uploads HealthKit data with
anchored background delivery. The `CoachLab` target is a side-by-side demo
build with fake data and no sign-in.

Xcode Cloud regenerates the project after cloning and archives changes under
`apps/ios/**` from `main`. See [the iOS CI guide](apps/ios/CI.md) for the
current workflow and signing identifiers.

## Web surfaces

| Path | Purpose |
|---|---|
| `/` | Today: recovery, sleep, today's workouts and the daily brief |
| `/activity` | Training log by week, with run detail at `/workouts/[id]` |
| `/activity/year` | The year in training |
| `/history/[metric]` | History of one metric: recovery, HRV, resting HR, sleep, strain, steps |
| `/coach` | Coach threads, images, model picker and tool work receipts |
| `/plans` | Coach-authored plans and workouts scheduled to the watch |
| `/settings` | Devices, connections, Coach providers/models/keys, units, account |
| `/logs` | Sync, chat, route, server, client and webhook diagnostics |
| `/perf` | Web performance metrics |
| `/welcome` | First run: goals, main device and first sync |

## Coach

`POST /api/chat` supports streaming SSE and non-streaming JSON responses.
Conversations persist complete provider content blocks, tool calls and
results, encrypted image attachments and a bounded, user-visible work receipt.

One runner (`apps/web/src/lib/coach/provider-runner.ts`) drives three
providers:

| Provider | How a turn runs | Credential |
|---|---|---|
| Anthropic | Messages API loop in the Next.js process | the account's Anthropic API key |
| Cursor | persistent `cursor-agent acp` sessions per user, thread and credential; tools over the bundled stdio MCP server in `apps/web/src/coach-mcp/` | the account's Cursor key |
| ChatGPT | the account's own ChatGPT plan, connected by OAuth | the account's ChatGPT connection |

Inference always runs on the requesting account's own credentials. Shared
server keys serve only accounts `COACH_SHARED_KEYS` allows, and Coach never
falls back to another account's key or connection; when access is missing it
asks rather than switching provider.

The tool registry (`apps/web/src/lib/coach/tool-registry.ts`) is
provider-neutral, and each account can choose which tool groups Coach gets:

- Health data: `query_recovery`, `query_sleep`, `query_strain`,
  `query_workouts`, `query_naps`, `query_steps`, `query_journal`,
  `query_daily_snapshot`, `trigger_whoop_sync`
- Plans: `query_workout_plans`, `save_workout_plan`
- Garmin workouts: `schedule_garmin_workouts`, `list_scheduled_workouts`,
  `remove_scheduled_workout`

Every tool is bound to the authenticated user. Coach reasons and replies in
the user's local time and distance unit.

## Data and authentication flow

1. Sign in with Apple creates or resolves a user and issues a signed JWT. Web
   clients receive it in the `__Host-coach_session` cookie; iOS sends it as a
   bearer token.
2. Whoop OAuth carries the local user through an HMAC-signed state value.
   Access and refresh tokens are encrypted into the user’s `integrations` row.
3. `runWhoopSync({ userId })` fetches the latest seven days of cycles,
   recovery, sleep, workouts, and body measurements in parallel, then upserts
   tenant-scoped rows and recomputes `daily_summary`.
4. Signed Whoop webhooks map the provider user ID back to a local user and
   update or delete individual resources. Failures remain replayable in
   `webhook_events`.
5. The iOS HealthKit pipeline uploads workouts, heart rate, sleep and daily
   measurements. Workouts are matched by time and sport, enrich existing rows
   with heart-rate streams where possible, and otherwise insert as
   HealthKit-only workouts. For an Apple Watch main device, Coach calculates
   recovery, strain and sleep scores from the raw measurements.
6. Garmin syncs with a personal API key: daily sleep, HRV and resting HR,
   activities with FIT-file streams, and VO2 max. Garmin Connect is signed into
   once to keep encrypted OAuth tokens (the password is never stored) and
   carries Coach's structured workouts to the watch.
7. Web pages, iOS routes and Coach tools read through the same user-scoped DB
   helpers, from the account's chosen main device.

The public auth exemptions are deliberately narrow: sign-in/auth callbacks,
the signed Whoop webhook, admin routes with their own bearer gate, static
assets, and build-only `/api/health`.

## Database rules

- Keep the canonical database at `shared/whoop_data.db`; use `WHOOP_DB_PATH`
  only when an environment intentionally stores it elsewhere.
- Schema changes live in `apps/web/src/lib/db/connection.ts` and run lazily
  through `openWrite()`.
- Domain reads go through `forUser(userId)`; direct unscoped domain SQL is
  blocked by tests.
- Only scored Whoop recovery, cycle, and sleep records count. Workouts
  do not use the same score-state gate.
- Naps are stored but excluded from nightly sleep queries.
- Schema changes are additive and safe to replay: the production database is
  never recreated.
- The database runs in WAL mode. Never back up a live deployment with a raw
  file copy; use SQLite’s online backup API.

## Production and deployment

Production runs on the Fleet node `opti`. `whoop-web.service` runs
`next start` on `127.0.0.1:8501` from a git checkout, and the shared
`cloudflared.service` tunnel publishes the web and API hostnames outbound-only.
Sign in with Apple and the app JWT protect the application; there is no inbound
port.

**Merging to `main` is a release.** GitHub Actions runs CI only. On opti, a
pull-based deployer (`scripts/auto-deploy`, on a ~2-minute timer) deploys
`main`'s HEAD once its Web CI run succeeds. The deploy itself is
`scripts/deploy --ref <sha>`: it takes a host lock, backs up the live SQLite
database with the online backup API, builds in place with the Node version
from `.nvmrc` (keeping the previous build), restarts the service, and verifies
the running SHA and public health. A failed deploy opens a GitHub issue.

```bash
scripts/deploy --check              # read-only main/live drift report
scripts/deploy --contains <sha>     # exit 0 only if the live build contains <sha>
scripts/deploy --ref <full-sha>     # deploy a CI-validated revision by hand
scripts/coach deploys               # auto-deploy history and pause state
```

iOS ships through Xcode Cloud to TestFlight from `main`; `scripts/ios-beta.py`
follows the build that contains a given commit.

Do not reproduce the deploy sequence with ad hoc SSH or Git commands. Runtime
secrets and the canonical database stay on `opti`; CI never contains them.
The runbook, including pausing auto-deploy and rolling back, is
[`docs/operations/environment-and-deploy.md`](docs/operations/environment-and-deploy.md).
The public site's hosting is described in [`site/coachos/README.md`](site/coachos/README.md).

## Operations and debugging

`scripts/coach` is a read-only inspector for local or production Coach state:

```bash
scripts/coach users                  # every account: sync health, data, Coach turns/tokens, own credentials
scripts/coach users --user 2 --days 7
scripts/coach threads --limit 10     # --user N for one account
scripts/coach thread 49 --tools
scripts/coach logs 49                # one thread; or `logs --user N [--status error]` across threads
scripts/coach syncs --status error   # --user N for one account
scripts/coach why 82
scripts/coach --local threads
```

Every account's rows carry its `user_id`, so these filters are how one
person's Whoop data, syncs and Coach use are tracked apart from another's.
`users` reports credentials as presence flags only; no key or ChatGPT grant
leaves the database.

Production queries use one-shot `fleet exec opti` calls. The compatibility
`login` and `logout` subcommands only check Fleet reachability and do not open a
persistent session.

The Cursor latency harness is documented in
[`scripts/BENCH.md`](scripts/BENCH.md). Production configuration and recovery
procedures live in
[`docs/operations/environment-and-deploy.md`](docs/operations/environment-and-deploy.md).
The read-only Home Assistant bridge for the frame Morning page is documented
in [`docs/operations/frame-morning-brief.md`](docs/operations/frame-morning-brief.md).

## Legacy boundaries

- The Streamlit application and Python daily sync are retired.
  `streamlit/whoop/` remains only because Python migrations and tests share its
  vault/integration wire format.
- `tokens.json` is not read by the active application. It exists only as an
  input to the one-shot encrypted-token migration.
- `systemd/whoop-web.service` is the active production unit, with the
  `whoop-web-refresh` keepalive timer installed alongside it.
  `systemd/whoop-cloudflared.service` is historical; ingress now uses `opti`'s
  shared `cloudflared.service`. Retired Streamlit, Python sync, nginx, and
  Oracle service definitions remain available only in Git history.
- `infra/terraform/` is the retired Oracle baseline. Do not apply it to create
  or modify the current production environment. The VM it describes is still
  running other, unrelated services, so do not destroy it from here either.
- The rebuild documents under `docs/archive/rebuild/` describe historical migration
  work, not current implementation guidance.

## Project guidance

Before changing code, read [`AGENTS.md`](AGENTS.md) and the current Next.js
documentation bundled under `apps/web/node_modules/next/dist/docs/`. Most repo
rules are tests; `cd apps/web && npm test` reports any you break. Architectural and process decisions
are recorded one file each in [`docs/decisions/`](docs/decisions/README.md); entries up to
2026-12-10 are in the closed log [`docs/decisions/DECISIONS.md`](docs/decisions/DECISIONS.md).

Repository changes must be made on a branch and merged through a pull request.
At minimum, web changes must pass:

```bash
cd apps/web
npm test
npm run build
```
