# apps/web/

Next.js 16 app for the Whoop+ dashboard rebuild (Phase 1).

Runs alongside the legacy Streamlit app (which lives in `streamlit/` and serves
on port 8501) during the migration window.

## Setup

```bash
cd apps/web
cp ../../.env.example .env.local   # fill in the variables needed for your flow
npm install
npm run dev                        # http://localhost:3000
```

See `../../docs/operations/environment-and-deploy.md` for the canonical
variable inventory and production configuration locations.

Set the Whoop developer app's redirect URI to
`http://localhost:3000/api/auth/callback` if you intend to run the OAuth flow
from this app instead of Streamlit.

## Data

`src/lib/db/connection.ts` defaults to `../../shared/whoop_data.db` via `better-sqlite3`;
`WHOOP_DB_PATH` can override that default. Read-only dashboard queries use the
schema defined in `streamlit/whoop/db.py`, while app-owned tables such as chat,
settings, and sync logs are opened read-write. Deployments should not mount the
DB read-only, or those writes will fail. If the DB is missing or empty (e.g.
before the first Whoop sync), the Overview renders with muted empty states and
no runtime errors.

## Design tokens

- `src/app/theme.css` — verbatim copy of the Whoop+ design kit's
  `colors_and_type.css` (minus the Google Fonts `@import`, since Geist is
  loaded via `next/font/google` in `src/app/(dashboard)/layout.tsx`). Kept byte-identical
  to the kit source so future kit refreshes diff cleanly.
- `src/app/globals.css` — aurora / glass / layout / card / chart styles
  ported from the kit's `ui_kits/dashboard/styles.css`.

## Today (`/`)

The home page is Today for everyone. It
follows the Coach design system (`docs/design/coach-design-system.md`): the
recovery figure with a caption that says what is true (including when today's
reading has not arrived), rows for sleep against need, HRV and resting heart
rate against the 30-day average, yesterday's strain and steps so far, today's
workouts, and the 30-day recovery landform. Figures and sentences are built in
`src/lib/coach-ds/today-copy.ts` from `src/lib/today-page.ts`, which composes
the same user-scoped readers as `GET /api/ios/dashboard`, so the web and the
phone agree. 

## Garmin activities (Personal API)

Always on (there is no flag). Garmin activities are pulled through Garmin's
official Personal API and merged into `workouts`. Whoop stays the source for sleep, recovery, HRV,
  steps, strain and kJ; Garmin supplies sport, distance and run metrics (pace,
  cadence, elevation gain, Garmin HR zones). Activities only.
  - **Connect:** paste the personal API key in Settings → Garmin. It is
    validated with a token exchange (`POST …/personal-api-key/token` with
    `Authorization: ApiKey <key>`; the 24h JWT comes back as plain text), then
    stored encrypted in `integrations` (`provider='garmin'`) with the Whoop
    vault. Tokens are cached in memory only; the key is never logged or
    returned.
  - **Sync:** `runGarminSync({ userId })` (`src/lib/garmin/sync.ts`) runs after
    the Whoop sync in `/api/sync` (in `after()`, so it cannot delay or fail the
    Whoop result) and from the Settings card. First run backfills 90 days,
    later runs re-read 14. Each run writes a `sync_logs` row with
    `source='garmin'`.
  - **Matching:** a Garmin activity is merged into a Whoop/HealthKit workout
    when the two overlap by at least 50% of the shorter session. No match =
    a Garmin-only `garmin:<id>` workout row; if the Whoop workout arrives
    later it absorbs that row.
  - **Storage:** `garmin_activities` (tenant-scoped, `(user_id, activity_id)`)
    holds Garmin's record and the link to the workout. Garmin's sport and
    distance are re-stamped onto the workout after every Whoop write, because
    the Whoop sync rewrites the row with `INSERT OR REPLACE`.
  - **Original files, streams, route, laps:** each sync also downloads the
    activity's original file (`GET …/download-service/files/activity/{id}`, a
    zip holding one `.fit`), at most 10 per run (newest first; the rest, and
    activities stored before this existed, follow on later runs). The file is
    kept as downloaded in `garmin_activity_files`; `garmin_activity_streams`
    holds what is derived from it with `@garmin/fitsdk`: HR / speed / altitude /
    cadence / power / distance on a 5 s grid (at most 1,500 points), the route
    simplified to at most 2,000 points plus its bbox, and the laps. A 404 or an
    undecodable file leaves a tombstone row (`status` `no_file` /
    `parse_error`) so it is not retried every tick; a newer
    `GARMIN_STREAMS_PARSER_VERSION` re-derives from the stored file with no
    download. A file failure never fails the sync.
  - **Workout page:** a Garmin-linked workout shows Garmin's HR curve (in place
    of the HealthKit one), a route map, pace / elevation / cadence / power
    charts and a lap splits table. The map is MapLibre GL JS over
    [OpenFreeMap](https://openfreemap.org) vector tiles (free, no key); the
    viewer's browser fetches style, glyphs and tiles from
    `tiles.openfreemap.org`, and falls back to the bare route shape (SVG) when
    WebGL or the tiles are unavailable. Coordinates are shown only on this
    authenticated page. The Coach's `query_workouts`
    gets a compact `laps` array on the `garmin` object (no GPS).
  - **Run metrics:** the workout page's "Run metrics" card shows training
    effect / load, stride length, steps, fastest 1 km / mile / 5 km, moving vs
    elapsed time, Body Battery change, estimated sweat loss, the run's VO2 max,
    and the feel / RPE the athlete entered on the watch (FIT session message).
    The list fields are read from `garmin_activities.raw` (`lib/garmin/run-metrics.ts`),
    so every stored activity has them with no re-fetch; a missing value hides
    its cell. A Garmin-linked run shows Garmin's time-in-zone; other workouts
    keep Whoop's zones. A stride-length chart sits beside cadence. The Coach
    gets the same values as `run_metrics`, `feel` and `rpe` on the `garmin` object.
  - **VO2 max:** each sync reads Garmin's daily VO2 max estimate
    (`GET …/metrics-service/metrics/maxmet/daily/{from}/{to}`) into
    `garmin_vo2max` — a 364-day backfill in 28-day windows when nothing is stored
    (retried at most once a day per process while the user has none), then the
    last 28 days. `/stats` shows a "Garmin VO2 max (est.)" trend for the selected
    range, and `query_workouts` returns it as `garmin_vo2max` for the queried
    dates. A failure here never fails the sync.

The host needs outbound HTTPS to
`personal.connectapi.garmin.com`; viewers' browsers need it to
`tiles.openfreemap.org` for the map.