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

## Feature flags

**Runtime overrides (Settings → Features).** Every flag below is the
*default*; the admin account (`ADMIN_APPLE_SUB`) can override any of the
user-facing flags in `src/lib/feature-flags.ts` from Settings → Features on
web or iOS, with no restart. Overrides are rows in `app_settings`
(`feature_flag:<ENV_VAR>` = `1`/`0`); "Reset" deletes the row so the env value
applies again. Gates read the override per call through `isFeatureEnabled()`.
API: `GET`/`POST /api/feature-flags` (admin-only, 404 for everyone else).
Each change is logged to `server_logs` (`module = 'feature-flags'`).

- `STRAIN_TARGET=1` — shows a **Today's strain target** card on `/strain`
  (above the Today tiles and charts): a recommended day-strain range on
  Whoop's 0–21 scale, a bar of today's strain so far against it, and a
  one-line reason. Computed in `src/lib/analytics/strainTarget.ts` from
  today's recovery band (falls back to the latest scored day up to 3 days
  back, and says so), the 7-day average strain, training-stress balance
  (the same CTL/ATL EWMA as the TSB chart), and capped by the existing
  illness (`illness.ts`) and overtraining (`ots.ts`) signals. Thresholds are
  named, documented constants in that file. Pure computation: no network or
  LLM calls; the only extra read is 28 days of the user's recovery rows via
  `getRecoveryRange`. Unset (default) or any other value: `/strain` renders
  exactly as before and does no extra reads. Guidance only, not medical
  advice — the card says so.
- `DATA_EXPORT=1` — enables `GET /api/export` and the "Export my data" card on
  `/settings` (CSV/JSON download of the signed-in user's own data). Off by
  default: the route 404s and the settings page is unchanged. See
  `../../docs/data-export.md`.
### `SLEEP_PLAN=1` — "Tonight" sleep plan on `/sleep`

Off by default. Server-side env var, read on every request (restart
`whoop-web` after changing it in the service environment).

- **Off (unset or anything other than `1`)**: `/sleep` renders exactly as
  before and makes no extra DB reads.
- **On**: `/sleep` gains a "Tonight" card above the cumulative sleep-debt
  chart, with a recommended bedtime, a wind-down time 45 min earlier, the
  sleep that bedtime yields, a one-line reason, and a strip comparing the
  plan with your last 7 bedtimes. It costs two extra user-scoped reads
  (`getSleepRange` and `getRecoveryRange` over the last 30 days), runs no
  network or LLM calls, sends no notifications, and doesn't write anything.

The logic lives in `src/lib/analytics/sleepPlan.ts` (pure, unit-tested):

- wake time = circular median of the last 14 wake times
- sleep target = baseline need plus a payback of half the last 7 nights' sleep
  debt, capped at 1 h
- time in bed = sleep target ÷ typical efficiency
- the bedtime is corrected for a DST change overnight, using the server's time
  zone, the same assumption `localToday()` makes
- when your earlier nights went with higher recovery, the bedtime moves up to
  60 min earlier
- with fewer than 5 nights the card shows only a hint, and when wake times
  vary by more than about ±45 min (median absolute deviation) it calls the
  schedule irregular
- `RECOVERY_DRIVERS=1` — shows a **What moves your recovery** card near the
  top of `/recovery`: the user's own habits ranked by how strongly they line
  up with their recovery score over the last 120 days (independent of the
  range picker). Drivers: previous night's sleep duration, bedtime regularity
  (minutes from the user's median bedtime), previous day's strain, workout vs
  rest day, deep-sleep share, and weekend vs weekday. Each gets a plain-terms
  effect (top vs bottom third, or yes vs no), a Pearson/point-biserial r with
  a weak/moderate/strong label, and its sample size. A driver is only shown
  as a finding when it has ≥21 days, ≥5 days per compared group, |r| ≥ 0.2,
  t ≥ 2 (≈ p < 0.05), a gap of ≥3 recovery points, and a sign that agrees
  with r; everything else reads "not enough data" or "no clear pattern". Top
  3 are ranked with a bar; fewer than 21 scored recovery days shows an empty
  state. Labelled as association, not causation. Pure computation in
  `src/lib/analytics/recoveryDrivers.ts` (thresholds are named constants
  there); four extra user-scoped reads (`getRecoveryRange`, `getSleepRange`,
  `getStrainRange`, `getWorkoutRowsRange`), no network or LLM calls. Unset
  (default) or any other value: `/recovery` renders exactly as before and
  does no extra reads.
- `RECOVERY_OUTLOOK=1` — shows a **Tomorrow's recovery outlook** card at the
  top of `/recovery`: a likely band for tomorrow's recovery (e.g. 55–72%)
  built only from the user's own last 90 days (independent of the range
  picker). Each past day is tagged with its night's sleep-need-met bucket
  (<70 / 70–84 / 85%+, Whoop's performance colours) and its prior day's
  strain bucket (<10 / 10–13.9 / 14+). The band is the 25th–75th percentile
  of recovery on past days matching tonight's assumed sleep (the user's usual
  bucket over the last 14 nights) × today's strain so far; with fewer than 5
  matching days it falls back to the sleep bucket alone, then to all days
  with a wider 10th–90th band. Also shown: the band for each sleep scenario,
  the two biggest levers (robust Theil–Sen slopes, e.g. "+1 h of sleep
  tonight — typically +6 pts for you"; only for changes inside the user's own
  observed range), the number of similar days, a low/medium/high confidence
  label by sample size, and explicit "not a prediction of Whoop's score"
  wording. Fewer than 14 scored days shows "not enough data". Pure
  computation in `src/lib/analytics/recoveryOutlook.ts` (thresholds are named
  constants there); three extra user-scoped reads (`getRecoveryRange`,
  `getSleepRange`, `getStrainRange`), no network or LLM calls. Unset
  (default) or any other value: `/recovery` renders exactly as before and
  does no extra reads.
- `RECOVERY_CALENDAR=1` — shows a **Recovery calendar** card on `/recovery`
  (below the overtraining card): a GitHub-style heatmap of the trailing 12
  months of daily recovery (53 week columns x 7 days, Monday-first per
  `WEEK_START_DAY`), each cell colored by the shared `recoveryBand`
  thresholds (High >=67, Mid 34–66, Low <34) with a hover tooltip (date,
  score, HRV, RHR). Below it: a text legend with per-band counts, the current
  and longest run of consecutive green days, best and worst month by average
  (months with at least 7 scored days), and days-scored coverage. The grid is
  `role="img"` with a one-sentence summary, backed by visually hidden monthly
  and daily data tables for screen readers. Built by
  `src/lib/analytics/recoveryCalendar.ts` from one extra user-scoped
  `getRecoveryRange` read over the 12-month window; no network or LLM calls,
  no client JS. Unset (default) or any other value: `/recovery` renders
  exactly as before and does no extra reads.
Server-side env flags, read at request time. Each is **off unless set to
exactly `1`**; when off, nothing new is reachable or rendered and no extra DB
reads run.

| Flag | Effect when `1` |
|---|---|
| `MORNING_BRIEF` | Adds a "Today" morning-brief card to the top of the Overview (`/`): readiness (recovery score, zone, vs the prior 7-day average), last night's sleep (hours vs need, performance, bed → wake), yesterday's strain and workouts, at most one "watch out" (illness signal from `lib/analytics/illness.ts`, else overtraining from `lib/analytics/ots.ts`), and one fixed-rule suggestion. Pure rules in `src/lib/analytics/morningBrief.ts`; reads via `readOverviewMorningBriefInputs` in `src/lib/db/morning-brief.ts` (existing user-scoped range readers, 30-day look-back). No AI, no network. If today's recovery is not scored yet it shows the latest scored day and says so; stale data shows the same "Last synced … · N days ago" banner as `/strain`. |
Server-side env flags, off by default, read per request.

### `GOALS_PAGE=1` — Personal Goals page (`/goals`)

- **Off (default, any value other than `1`):** `/goals` returns 404 before
  any auth or DB read, no Sidebar or BottomNav entry renders, and no other
  page changes.
- **On:** adds "Goals" to the Sidebar's Dashboard group and the BottomNav
  "More" drawer. The user turns on a few weekly targets — average sleep
  hours, average sleep performance, recovery ≥ X% on N days, workouts a week,
  total weekly day strain, average resting HR ≤ Z — and each shows a progress
  ring, an on track / behind / met status for the current week, the current
  and best streak of consecutive weeks met, and a week-by-week strip. Weeks
  start on Monday (there is no week-start setting yet); all date math is on
  calendar dates, so DST changes can't shift a week.
  The server does one bounded, user-scoped read (`getDailySummary` over the
  last 90 days); the evaluation is pure (`src/lib/analytics/goals.ts`).
  **Goals are stored only in the browser** (`localStorage` key
  `whoop.goals.v1`, strictly validated on read; corrupt or out-of-range
  values fall back to the defaults). No tables, migrations, server writes or
  network calls.

### `RECORDS_PAGE=1` — Personal Records page (`/records`)

- **Off (default, any value other than `1`):** `/records` returns 404 before
  any auth or DB read, no Sidebar or BottomNav entry renders, and no other
  page changes.
- **On:** adds "Records" to the Sidebar's Dashboard group and the BottomNav
  "More" drawer. The page is plain server-rendered markup (no client JS). For
  best HRV, lowest resting HR, best recovery, highest day strain, longest
  sleep (time asleep), best sleep performance, longest workout and most steps
  it shows the standing record and its date, how it compares with the median
  of the user's last 90 days, the previous three records it replaced, and the
  days since it was last set or matched — plus the existing streak records.
  Reads are the user's own rows only (`getRecordSeries` in
  `src/lib/db/prs.ts`); the history logic is pure
  (`src/lib/analytics/records.ts`). No tables, migrations or network calls.
Server-side env flags; anything other than the exact value `1` is off.

- `SIMILAR_WORKOUTS=1` — "Compared with similar sessions" card on
  `/workouts/[id]`: this session vs your previous (up to 5) sessions of the
  same sport within ±25% of its duration — avg/max HR, strain, distance, pace
  and Z0–2 / Z3 / Z4–5 zone mix with deltas, plus a plain-language verdict
  ("Higher intensity than usual", "Longest running this month"). Costs one
  extra bounded, user-scoped read (`getSimilarWorkoutCandidates`, past year
  through the end of the session's month, ≤250 rows). Also adds a small
  "vs usual" chip to the `/workouts` table, computed from the rows that page
  already loads (no extra query; comparisons only see the selected range).
  Off: no extra reads, no card, no chip, identical markup. Logic lives in
  `src/lib/analytics/similarWorkouts.ts`.

### `TRAINING_LOAD=1` — Training Load balance page (`/load`)

- **Off (default, any value other than `1`):** `/load` returns 404 before any
  auth or DB read, no Sidebar or BottomNav entry renders, and no other page
  changes.
- **On:** adds "Load" to the Sidebar's Dashboard group and the BottomNav
  "More" drawer. The page (server-rendered, no client JS) shows the
  acute:chronic workload ratio from daily Whoop strain: acute = mean daily
  strain over the last 7 calendar days, chronic = mean over the last 28,
  counting only days with strain data. Zones: undertrained < 0.8, sweet spot
  0.8–1.3, caution 1.3–1.5, high > 1.5 (constants in
  `src/lib/analytics/trainingLoad.ts`). It also shows a 12-week ratio chart
  with the zone bands, the projected ratio for tomorrow after a rest day
  (strain 4) or a hard day (strain 16), and a one-line suggestion. With fewer
  than 28 days of history it shows "building baseline"; a zero baseline shows
  no ratio. "Today" is the user's `user_settings.tz` date. Reads go through
  the existing user-scoped `getStrainRange`; the math is pure. No tables,
  migrations, LLM or network calls.

### `DATA_HEALTH=1` — Data health page (`/data-health`)

- **Off (default, any value other than `1`):** `/data-health` returns 404
  before any auth or DB read, no Sidebar or BottomNav entry renders, and no
  other page changes.
- **On:** adds "Data health" just above Logs in the Sidebar's Intelligence
  group and the BottomNav "More" drawer. The page (server-rendered, no client
  JS) shows how complete the user's data is over the last 30 or 90 days
  (`?window=30|90`, default 30):
  - a one-cell-per-day strip for recovery score, HRV, resting HR, respiratory
    rate, skin temperature, SpO2, sleep, day strain and workouts, with the
    coverage %, longest gap and gap count. Today counts as "pending" (not
    missing) until its data lands. Workouts are activity days, so a rest day
    is never "missing". A sensor that never reported in the window (often
    SpO2/skin temp) shows "Not recorded" instead of a red strip;
  - what the gaps affect, plus minimum-history checks for flag-gated
    features that are switched on (Training Load, sleep plan, recovery
    drivers, weekly review), using those modules' own exported constants;
  - duplicate/overlap warnings: two main sleeps on one date (charts keep the
    longest, the same rule as `SLEEP_DEDUP_WHERE`) and overlapping
    sleep/nap intervals;
  - the last successful and failed sync per source from `sync_logs`
    (token keepalive rows ignored).
  Days are the user's `user_settings.tz` calendar days (UTC fallback). Reads
  go through the existing user-scoped readers (`getRecoveryRange`,
  `getSleepRangeRaw`, `getNaps`, `getStrainRange`, `getWorkoutRowsRange`,
  `getSyncLogs`, 120 days); the logic is pure in
  `src/lib/analytics/dataHealth.ts`. No tables, migrations, LLM or network
  calls.

### `SHARE_CARD=1` — Shareable daily snapshot card (`/share/today`)

- **Off (default, any value other than `1`):** `/share/today` and
  `/api/share/today` return 404 before any auth or DB read, no Sidebar or
  BottomNav entry renders, and no other page changes.
- **On:** adds "Share today" as the last item in the Sidebar's main group and
  the first item in the BottomNav "More" drawer. The page (server-rendered, no
  client JS) shows a 4:5 card meant to be screenshotted: recovery (ring + Whoop
  band), sleep (time asleep + Whoop performance band), strain so far (+ Whoop
  strain category and workout count), HRV and resting HR (each compared with
  the user's own median over the 30 days before the card's day; at least 7
  readings, ±5% reads as "Usual"), and a one-line recap. If today has nothing
  synced yet, the card shows yesterday, labelled "Yesterday".
  - `?hide=1` hides every number (bands and colours only; workout count
    becomes "a workout"/"workouts"); `?theme=light` picks the light theme
    (dark is the default). Both are plain links on the page.
  - "Download PNG" fetches `/api/share/today` with the same options: a
    1080 x 1350 PNG rendered by `next/og` `ImageResponse` from the same JSX
    tree as the page, sent `Content-Disposition: attachment` with
    `Cache-Control: no-store, private`.
  - Privacy: both routes need the normal signed-in session (the page
    redirects to `/signin`, the image route returns 401) and only ever read
    the session user's own rows. There are no share links, tokens or public
    URLs. The card carries no name, email, ids, sport names or journal text;
    every string is generated ASCII, so the PNG uses `next/og`'s bundled font
    and never fetches a fallback font or emoji glyph.
  Reads go through the existing user-scoped readers (`getRecoveryRange` for
  32 days, `getSleepRange`, `getStrainRange`, `getWorkoutRowsRange` for today
  and yesterday) in the user's tz (`getInsightTimezone`, UTC fallback). The
  per-day shaping reuses the Day detail model (`buildDayDetail`), so the
  numbers match `/day/[date]`; the card model is pure in
  `src/lib/share/todayCard.ts`. No tables, migrations, dependencies, LLM or
  network calls.

## Design tokens

- `src/app/theme.css` — verbatim copy of the Whoop+ design kit's
  `colors_and_type.css` (minus the Google Fonts `@import`, since Geist is
  loaded via `next/font/google` in `src/app/(dashboard)/layout.tsx`). Kept byte-identical
  to the kit source so future kit refreshes diff cleanly.
- `src/app/globals.css` — aurora / glass / layout / card / chart styles
  ported from the kit's `ui_kits/dashboard/styles.css`.

## Feature flags

### `WEEKLY_REVIEW=1` — Weekly Review page (`/weekly`)

Off by default. Server-side env flag, read per request (`src/lib/weekly-flag.ts`);
only the exact value `1` enables it.

- **Off (unset or any other value):** `/weekly` renders Next's not-found page
  before any auth or DB read, no Sidebar or BottomNav entry is rendered, and no
  other page changes.
- **On:** adds "Weekly review" to the Sidebar's Intelligence group and the
  BottomNav "More" drawer. The page compares the last 7 days (today plus the 6
  dates before, server-local date) with the 7 days before that: average
  recovery, HRV, resting HR, sleep duration, sleep performance and efficiency,
  and day strain, plus best/worst recovery day, nights under 7 h, bed/wake
  spread (the Sleep page's `computeBedtimePatterns`, needs 5+ nights), and
  workout count, time, and zone-2 minutes. It also shows 2–4 rule-based
  highlights (no AI).
- **Noise thresholds:** changes smaller than recovery 5 pts, HRV 3 ms, RHR
  2 bpm, sleep 20 min, sleep performance 3 pts, efficiency 2 pts, or strain 1.0
  read as "no real change". Week-over-week deltas need at least 4 scored
  recovery days in each week, and at least 4 values per metric. Otherwise only
  the current week is shown.
- **Print:** the page has a Print button, and `@media print` styles
  (`src/styles/weekly.css`) hide the app chrome and print black on white.
- No new tables, migrations, dependencies, network calls, or LLM calls. It
  reads through the existing user-scoped `getRecoveryRange`, `getSleepRange`,
  `getStrainRange`, and `getWorkoutRowsRange` readers. All of the logic is in
  `src/lib/analytics/weekly.ts`, which is pure.

To enable it in production, add `Environment=WEEKLY_REVIEW=1` to the
`whoop-web` systemd drop-in and restart the service. That is an operator
action; this change does not enable it anywhere.
### `PERIOD_COMPARE=1` — Compare periods (`/compare`)

Off by default. With the flag unset (or any value other than exactly `1`),
`/compare` returns 404 before any auth lookup or data read in the page, the
Sidebar and mobile "More" drawer show no Compare entry, and nothing else
changes visually.

With `PERIOD_COMPARE=1` in the server environment, a **Compare** nav entry
appears and `/compare` shows two date ranges side by side: average and change
for recovery, HRV, resting HR, sleep duration / performance / consistency, day
strain, and workouts and workout minutes (as per-week rates), each with a
direction-aware arrow, a per-metric "about the same" noise band, and a paired
daily sparkline.

- Presets: `?preset=month` (month-to-date vs last month), `?preset=30d`
  (default; last 30 days vs the 30 before), `?preset=year` (year-to-date vs
  the same dates last year).
- Custom: `?a_from=YYYY-MM-DD&a_to=…&b_from=…&b_to=…` via the plain GET form.
  Reversed ends are swapped, future ends are clamped to today, spans longer
  than 400 days are shortened to the most recent 400, and an invalid or
  wholly-future range falls back to the preset with an error shown.
- Pure logic lives in `src/lib/analytics/comparePeriods.ts`; reads use the
  existing user-scoped `get*Range` readers. No new tables, network calls, or
  client JavaScript.
Server-side environment flags. Each one is **off unless set to exactly `1`**;
with the flag off the feature is unreachable, renders nothing, and does no
extra DB reads.

| Flag | Enables |
|---|---|
| `YEAR_REVIEW=1` | **Year in Review** at `/year` (`?y=YYYY`, defaults to the current year in the user's timezone; out-of-range or malformed years fall back to it) plus a "Year in review →" link on `/stats`. A printable annual summary: days scored, yearly and per-month averages (recovery, HRV, RHR, sleep), best/toughest month, longest green-recovery streak, highest-strain day, workout totals with HR-zone minutes and top sports, sleep-consistency trend, personal bests, and 3–5 deterministic highlight sentences. Pure computation in `src/lib/analytics/yearReview.ts` over the existing user-scoped range readers, bounded to one calendar year. Flag off → `/year` is a 404 and the Stats link is absent. |
### `HEALTH_ALERTS=1` — Health Alerts center (`/alerts`)

Off by default. Server-side env flag, read per request
(`src/lib/health-alerts-flag.ts`); only the exact value `1` enables it.

- **Off:** `/alerts` returns 404 before any auth or DB read, the Sidebar and
  the mobile More drawer show no Alerts entry, and the dashboard layout does no
  extra reads.
- **On:** adds "Alerts" to the Sidebar's Intelligence group (with a count badge
  for `watch`/`act` alerts; `info` never badges) and to the mobile More drawer.
  The page lists the signals the app already computes, most urgent first, each
  with severity (`info` / `watch` / `act`), a one-line explanation with the
  numbers, since-when, and what usually helps. With nothing current it shows
  "Nothing to flag" and the per-check status.

Rules live in `src/lib/analytics/healthAlerts.ts` (pure, no AI, no network) and
reuse the existing analytics so an alert never disagrees with its card:
illness signal (`illness.ts`), overtraining score (`ots.ts`), HRV below the
30-day 1.5σ band (`trends.ts`, same as `HRVTrend`), resting HR above the 14-day
baseline, skin-temp run (`skinTemp.ts`, shared with `SkinTempDeviationCard`),
respiratory rate outside ±2 br/min, Whoop's sleep-debt figure, and data
freshness. When the illness alert fires it absorbs the per-metric RHR / HRV /
skin-temp / resp alerts it is built from. Reads are the last 60 days through the
user-scoped `getRecoveryRange` / `getSleepRange` / `getStrainRange` plus
`getLastSuccessfulSyncAt`, deduped per request with `cache()`. Guidance only,
not medical advice.

To enable it in production, add `Environment=HEALTH_ALERTS=1` to the
`whoop-web` service drop-in and restart the service.
### `HEALTH_REPORT=1` — printable health summary (`/report`)

(`src/lib/health-report-flag.ts`); only the exact value `1` enables it.

- **Off (unset or any other value):** `/report` renders Next's not-found page
- **On:** adds "Health report" to the Sidebar's Intelligence group and the
  BottomNav "More" drawer. The page summarizes the last 7, 30 (default) or 90
  days (`?days=`, validated against that allowlist; anything else falls back to
  30) for sharing with a coach or clinician: average, min and max (with dates)
  of recovery, HRV, resting HR, sleep duration (light + deep + REM, main sleep
  only), sleep efficiency and performance, day strain, respiratory rate, and
  skin temperature when Whoop recorded it (plus the largest deviation from the
  period's own mean); workout count and total time; best/worst recovery and
  longest sleep; and data coverage (`27/30 days scored recovery`).
- **Print:** "Print / Save as PDF" calls `window.print()`. `@media print`
  styles (`src/styles/report.css`, imported only by this page) hide the app
  chrome and the period picker, print black on white, and avoid breaking
  sections and table rows across pages.
- No CSV link: there is no CSV export on `main` to reuse yet.
  `getStrainRange`, and `getWorkoutRowsRange` readers; the logic is in
  `src/lib/analytics/healthReport.ts`, which is pure.

To enable it in production, add `Environment=HEALTH_REPORT=1` to the
Server-side env flags, read at request time. Default OFF; only the exact value
`1` enables a flag.

| `COMMAND_PALETTE=1` | Cmd/Ctrl-K quick-jump palette plus a search button in the desktop header. You can fuzzy-search the nav pages and quick actions ("Go to today", "Show last 30 days", …) or type a date (`2026-11-02`, `yesterday`, `last monday`, `nov 2`). A date opens a dashboard page at the smallest `?range=` window that contains it. Navigation only: no network calls, no data reads. With the flag off, the dashboard layout never references the component, so no JS ships and no key listener or button appears. Logic: `src/lib/ui/palette.ts`; UI: `src/components/chrome/CommandPalette.tsx`. |
## Feature flag: `DAY_DETAIL=1` — Day detail page (`/day/[date]`)

Server-side env flag, off by default, read per request.

- **Off (default, any value other than `1`):** `/day` and `/day/<date>` return
  404 before any auth or DB read, and no link to them renders anywhere (the
  workout detail page's date stays plain text).
- **On:** `/day/YYYY-MM-DD` shows everything synced for that date: recovery
  (score + band, HRV, resting HR, respiratory rate, skin temp, SpO₂), the
  night's sleep (filed on its wake day — duration, bed/wake time,
  performance, efficiency, consistency, disturbances, need, stage split,
  naps), day strain (calories, avg/max HR), that day's workouts (each linking
  to `/workouts/<id>`), journal entries when the optional `journal` table has
  any, and a plain-language one-line recap. Previous/next-day buttons (next is
  disabled on today), a no-JS date picker (a GET form to `/day?date=…`)
  listing the last 365 days that have data, and a "no data for this day"
  state with links to the nearest earlier/later day with data. The date is
  validated strictly (`YYYY-MM-DD`, a real calendar date, not after today in
  the user's timezone); anything else 404s. The workout detail page's date
  becomes a link to its day.
- Reads go through the existing user-scoped readers only
  (`src/lib/day-detail.ts`); the model is pure
  (`src/lib/analytics/dayDetail.ts`). No tables, migrations, AI calls or
  network calls.

## Feature flag: `TODAY_HOME=1` — Today home page (`/`)

Server-side env flag, off by default, read per request; also toggleable in
Settings → Features.

- **Off (default):** `/` renders the overview exactly as before.
- **On:** `/` shows the user's current local date only (timezone from their
  settings, UTC if unset): the AI recommendation, then today's recovery,
  last night's sleep, strain so far and steps (each linking to its page),
  today's workouts newest first (each linking to `/workouts/<id>`), and
  today's journal entries when there are any. Nothing falls back to an older
  date; missing values show an empty state, and the page empties itself at
  local midnight. The recovery trend and personal records sit in a
  collapsed History section. The top bar, sidebar and bottom nav call the
  page "Today", and the top bar hides its range picker there. With `DAY_DETAIL=1` the header also links to
  yesterday and offers an earlier-days picker; without it no `/day` link
  renders.
- Reads go through the existing user-scoped readers only
  (`src/lib/today-home.ts` → `loadDayDetail`, `getStepsRange`,
  `getWorkoutSourceMarkers`). No tables, migrations or network calls.

## Feature flag: `CHART_MARKERS=1` — event markers on the recovery charts

Server-side env flag, off by default, read per request.

- **Off (default, any value other than `1`):** `/recovery` does no extra
  reads, and the "Recovery score" and "HRV trend" charts render byte-identical
  markup (pinned by baseline HTML in
  `src/components/charts/__fixtures__/`).
- **On:** both charts gain a marker lane under the plot and a legend toggle
  row (**Workouts**, **Journal**, **Big drops**, each with a count). Markers:
  ▲ workout day (sized by the day's highest workout strain: <10 small,
  10–14 medium, ≥14 large), ◆ high-strain day (cycle strain ≥ 14, with or
  without a logged workout), ■ journal entry (title / tags / mood), ▼ big drop
  (recovery fell ≥ 20 points from the previous calendar day; a gap never
  counts). Every kind has its own shape and a text label, so colour is never
  the only cue. Each marker is a button: Tab reaches it, focus or hover shows
  a tooltip naming the event and date, and its `aria-label` carries the same
  sentence. Each category has its own row, so same-day events never overlap;
  in dense ranges, neighbours closer than 2.5% of the chart width merge into
  one counted marker whose label lists every event. A marker sits on its
  date's plotted point, so a date with no score on that chart shows no marker.
- Cost: two window-bounded, user-scoped reads (`getWorkoutRowsRange`,
  `getJournalRange`; the journal read returns nothing when the optional
  `journal` table is absent). Strain and recovery come from rows the page
  already loads. Logic: `src/lib/analytics/chartMarkers.ts` (pure, string
  dates, DST-proof). UI: `src/components/charts/ChartMarkers.tsx`. No tables,
  migrations, AI calls or network calls.
## Feature flag: `SLEEP_REGULARITY=1` — Sleep regularity page (`/sleep/regularity`)

Server-side env flag, off by default, read per request
(`src/lib/sleep-regularity-flag.ts`); only the exact value `1` enables it.

- **Off (default, any other value):** `/sleep/regularity` returns 404 before
  any auth or DB read, `/sleep` renders no link to it and makes no extra
  reads, and no nav entry exists.
- **On:** `/sleep` gains a "Sleep regularity →" link card at the top. The page
  (server-rendered, no client JS) covers the last 30 days by default, or 14
  with `?window=14` (any other value falls back to 30). It shows:
  - the **Sleep Regularity Index** (Phillips et al. 2017):
    `SRI = 200 × P(match) − 100`, where P(match) is the chance that the
    sleep/wake state in a 5-minute local clock slot is the same 24 h later.
    Only back-to-back nights that both have data are compared (a missing
    night counts as missing, not as a night awake). It needs 5 such pairs;
    "asleep" means inside Whoop's in-bed window.
  - bedtime and wake-time consistency: median, SD in minutes, and the
    earliest/latest time with its date (circular around midnight via the
    20:00 bedtime anchor shared with `bedtime.ts`)
  - weekday-vs-weekend **social jetlag**: the gap in mean mid-sleep between
    nights waking Sat/Sun and the other nights
  - a per-night bedtime→wake range chart (inline SVG, 6 pm–2 pm axis),
    plus a plain-language rating and one schedule tip
  - "Not enough data yet" below 7 nights in the window
- **Data:** a single user-scoped `getSleepRange` read: non-nap,
  one row per wake day via `SLEEP_DEDUP_WHERE`. No writes, network or LLM
  calls. Times are local wall-clock, so a DST night reads an hour
  longer/shorter but stays aligned to the clock. Logic is in
  `src/lib/analytics/sleepRegularity.ts` (pure, unit-tested).

To enable it in production, add `Environment=SLEEP_REGULARITY=1` to the
`whoop-web` service environment and restart the service.

## Feature flag: `ENVIRONMENT_PAGE=1` — Environment page (`/environment`)

Server-side env flag, off by default, read per request
(`src/lib/environment-flag.ts`); only the exact value `1` enables it.

- **Off (default, any other value):** `/environment` returns 404 before the
  page's own auth, DB reads or any network request (as for every page in the
  dashboard group, the shared layout still requires a signed-in session); the
  Recovery page renders no link to it; nothing is fetched from Open-Meteo and
  the `environment_daily` table stays empty (it is created by `openWrite()`
  like every other lazy table).
- **On:** an "Environment →" card at the top of `/recovery` opens a
  server-rendered page (no client JS) that puts daily weather, daylight and
  air quality for **Norwood, MA** next to the user's recovery, HRV, resting HR
  and sleep performance. Window `?window=90|180|365|all` (default 365).
  - **Charts:** daily low–high temperature with the overnight low above 7-day
    sleep performance; daylight hours above 7-day recovery; daily PM2.5 above
    7-day HRV (when air-quality data exists). Inline SVG.
  - **Correlations:** six pairs — overnight low vs sleep performance and vs
    resting HR, prior-day daylight vs recovery and vs HRV, prior-day high vs
    recovery, prior-day PM2.5 vs HRV. Each shows Pearson r (centered sums)
    and the sample size n, plus an approximate 95% interval (Fisher z)
    computed from an **effective** sample size: consecutive days are not
    independent, so n is shrunk by the lag-1 autocorrelation of both series
    (n·(1 − ρx·ρy)/(1 + ρx·ρy), capped at n; no range at all when there are
    too few back-to-back days to estimate the carryover). When that interval spans zero
    the card says "could easily be chance" — which is what a smooth seasonal
    trend gets, however high its r. A lowest-third vs highest-third comparison
    is shown in plain words unless tied values make the thirds overlap.
    Fewer than 20 matched days, or no spread in either series → no r. A
    **"Correlation isn't causation"** card explains seasonal confounding and
    that the weather is for the town, not the bedroom.
  - **Pairing:** recovery and sleep are dated by wake day. The overnight low
    is the wake day's daily minimum at the location; daylight, the day's high
    and PM2.5 come from the day before. Days are matched as calendar dates,
    which assumes the user lives in the location's time zone.
- **Data source:** [Open-Meteo](https://open-meteo.com/) — keyless public
  API, no account, no env var. Archive (reanalysis) for anything older than
  6 days, the forecast endpoint (`past_days=7`) for the last week, and the
  air-quality endpoint (CAMS, hourly PM2.5 + US AQI → daily mean PM2.5 and
  worst-hour AQI). Older years have no air-quality coverage and stay blank.
  Open-Meteo applies the request-time UTC offset to the whole range, so
  sunrise/sunset are stored as UTC instants with that offset undone.
- **Cache:** `environment_daily`, keyed by `(location_key, date)` — public
  place data, no `user_id`; the join to Whoop rows is done at read time over
  the usual `forUser` reads. A null in a response never overwrites a cached
  value, a day without both temperatures and daylight is not cached as final, and a
  forecast never overwrites an archive value.
- **Refresh:** the page never waits on the network: when the cache is due it
  schedules `refreshEnvironmentInBackground()` in `after()` and renders what
  is cached. The first run backfills from the day before the user's first
  recovery date (capped at ~5 years; 90 days with no Whoop history), at most
  six 366-day requests per endpoint per run. Each date is asked of the
  archive once (`archive_checked_at`), or until supplied if it is within the
  last 30 days, so dates the archive does not cover cannot be re-asked
  forever; air quality is asked newest-first and every date in an answered
  span is marked asked, so old gaps cannot crowd out the recent days. A span
  that fails permanently (4xx, a complete non-JSON or malformed body) is
  marked asked, while a transient failure (network, an aborted body, 429,
  5xx — each retried once) is retried next run; when more spans are needed
  than fit in one run, each run resumes a date-ordered sweep where the last
  one stopped (a per-endpoint cursor in the refresh state: the day after the
  last span actually started), so failing spans cannot starve the rest and a
  span the run budget skipped goes first next time. An archive row counts as final only when it has
  both temperatures and daylight. Cooldown in
  `app_settings` (`environment_refresh:norwood-ma`): 6 h after success, 1 h
  after a failure, 10 min while any historical date is still unasked. A
  cross-process setting lock (10-min lease) guards each run, the cooldown is
  re-checked under it, and a run starts no new request after 4 minutes, so
  it always finishes inside its lease. Logic:
  `src/lib/environment/{open-meteo,refresh}.ts`,
  `src/lib/analytics/environment.ts` (pure, unit-tested with fixtures).

To enable it in production, add `Environment=ENVIRONMENT_PAGE=1` to the
`whoop-web` service environment and restart the service. The host needs
outbound HTTPS to `*.open-meteo.com`.

## Feature flag: `BASELINES_PAGE=1` — Your baselines page (`/baselines`)

Server-side env flag, off by default, read per request
(`src/lib/baselines-flag.ts`); only the exact value `1` enables it.

- **Off (default, any other value):** `/baselines` returns 404 before any auth
  or DB read, no Sidebar or More-drawer entry is rendered, and no other page
  changes or reads anything extra.
- **On:** a "Baselines" nav entry (Sidebar Dashboard group and the mobile More
  drawer) opens a server-rendered page (no client JS) that answers "what is
  normal for me?" for HRV, resting HR, respiratory rate, skin temperature,
  sleep duration (light + deep + REM), sleep performance, recovery and day
  strain. The window is 30 days by default, or `?window=60` / `?window=90`
  (any other value falls back to 30). Per metric:
  - **Baseline** = median of the daily values in the window.
  - **Normal range** = 25th–75th percentile (linear interpolation, the
    existing `percentile` helper from `recoveryOutlook.ts`) — the middle half
    of your days, shaded on an inline-SVG sparkline with the baseline dashed.
    Values on an edge count as within.
  - **Latest value** (no older than 3 days) and whether it is below / within /
    above the range, in plain words. Skin temperature is shown as a signed
    deviation from the baseline. Day strain uses yesterday, because today's
    strain is still accumulating.
  - **Baseline trend**: today's baseline vs the same-length window that ended
    60 days ago; a move under max(metric minimum, ¼ of the band width) is
    "steady". HRV/sleep/recovery up and RHR down read as positive;
    respiratory rate, skin temperature and strain stay neutral.
  - A short "what this means" sentence, plus "Building baseline — N of 14
    days" until a metric has 14 values in the window.
- **Data:** three user-scoped range reads (`getRecoveryRange`,
  `getSleepRange` — non-nap, one row per wake day — and `getStrainRange`)
  covering the window plus the 60-day trend look-back. No writes, tables,
  migrations, network or LLM calls. Dates are local `YYYY-MM-DD` shifted with
  UTC arithmetic, so DST never adds or drops a day. Logic is in
  `src/lib/analytics/baselines.ts` (pure, unit-tested).

To enable it in production, add `Environment=BASELINES_PAGE=1` to the
`whoop-web` service environment and restart the service.

## Feature flag: `RECOVERY_DRIVERS_PAGE=1` — Recovery drivers page (`/recovery/drivers`)

Server-side env flag, off by default, read per request
(`src/lib/recovery-drivers-page-flag.ts`); only the exact value `1` enables it.

- **Off (default, any other value):** the page returns 404 before it does any
  auth or DB read of its own, and nothing links to it. Because the route
  exists, the shared hooks of every dashboard page still apply: the proxy's
  session-cookie check (no cookie → `/signin`), the `(dashboard)` layout's
  sign-in check (an invalid or expired session → `/signin`), and the
  layout's usual route log, which it schedules with `after()`. A signed-in
  user gets the 404 page. This is
  the same gate placement as the other flagged pages (`/baselines`,
  `/sleep/regularity`).
- **On:** the page (server-rendered, no client JS) shows, for each of the
  user's own factors, how next-day recovery differs when the factor is high
  vs low, over the last 90 days by default or `?window=30` / `?window=180`
  (any other value falls back to 90). **Finding it:** with
  `RECOVERY_DRIVERS=1` also on, the drivers card on `/recovery` links to it
  ("See every factor, by window →"); with only this flag, open
  `/recovery/drivers` directly. (No `/recovery` link of its own, to stay out
  of `recovery/page.tsx` while other PRs change it.)
  - **Pairing (by Whoop id, not by date):** each scored recovery is paired
    with the sleep session it was scored from (the recovery's `sleep_id`:
    duration, Whoop sleep consistency %, bedtime) and with the completed
    Whoop cycle that ended where the recovery's own cycle (`cycle_id`) began
    (strain, workout vs rest, Whoop steps). Cycles are keyed by local start
    day and start at sleep onset, so "the cycle dated D-1" would be the
    recovery's own unfinished cycle whenever bedtime is before midnight.
    Without the ids, or when the two cycles are not contiguous (±2 h), the
    day is unknown. Journal tags and mood and Apple Health steps use the
    calendar day before; HRV and resting HR the previous morning. Same-
    morning HRV/RHR are left out on purpose: they are inputs to Whoop's
    recovery score.
  - **Comparison:** continuous factors split at the tertile cuts into
    "Higher" vs "Lower" days (bedtime: "Later" vs "Earlier"); days tied at a
    cut stay together, so a group can exceed a third. Each group shows its
    actual value span, e.g. `7.4–8.6 h asleep`. Yes/no factors split into
    yes vs no. Each shows mean recovery per group with
    its day count, the effect (high minus low, in points) with a 95% range
    (Welch SE, normal approximation; bounds shown signed, to one decimal or
    more when needed so a nonzero bound never reads as zero), and r over
    every paired day. A "clear
    pattern" needs the `/recovery` card's correlation gates (|r| ≥ 0.2,
    t ≥ 2, sign agrees, `recoveryDrivers.ts`) **and** a gap of ≥ 3 points
    whose 95% range excludes zero.
  - **Not enough data:** the whole page below 20 scored recovery days in the
    window; a single factor below 20 paired days, 6 days per group, or with
    too little variation to split.
  - **Steps:** one source for the whole history (`getStepsRange`'s
    resolution), never blended: Whoop cycle steps pair by cycle id (partial
    cycles skipped); Apple Health daily steps by calendar day.
  - **Journal (optional `journal` table):** tags parse as a JSON array or a
    comma- or semicolon-separated list (parser shared with Day Detail,
    `journalTags.ts`, which keeps its comma-only default), case-folded; up to
    six of the most frequent become factors, comparing tagged with untagged
    journal days. Mood is a score when ≥ 80% of logged moods are numbers,
    otherwise up to three frequent mood words, each vs the other logged
    moods. A day with no entry or no mood is unknown, not "without". With no
    journal table, no tag factors appear and mood reads "not enough data".
  - The page states that these are correlations in the user's own data, not
    causes, and that consecutive days are not independent.
- **Data:** six user-scoped reads from two days before the window: the new
  `src/lib/db/recovery-drivers.ts` readers (recovery / sleep sessions /
  cycles with their Whoop ids from `raw`, plus cycle boundaries from the
  id-keyed `whoop_cycle_steps` so a cycle the date-keyed `cycles` table
  overwrote can still be joined; all through `forUser`) plus
  `getWorkoutRowsRange`, `getStepsRange` and `getJournalRange`. No writes,
  migrations, network or LLM calls. Logic is in
  `src/lib/analytics/recoveryDriversView.ts` (pure, unit-tested).

To enable it in production, add `Environment=RECOVERY_DRIVERS_PAGE=1` to the
`whoop-web` service environment and restart the service.

## Feature flag: `GARMIN=1` — Garmin activities (Personal API)

Server-side env flag, off by default, read per call
(`src/lib/garmin-flag.ts`); only the exact value `1` enables it.

- **Off (default):** `/api/connectors/garmin` returns 404 before auth,
  `/api/sync` never touches Garmin, the Settings page has no Garmin card, and
  the Whoop write paths skip the Garmin overlay, so behavior is identical to a
  build without the feature.
- **On:** Garmin activities are pulled through Garmin's official Personal API
  and merged into `workouts`. Whoop stays the source for sleep, recovery, HRV,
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
    authenticated page, never in the share card. The Coach's `query_workouts`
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

To enable it in production, add `Environment=GARMIN=1` to the `whoop-web`
service environment and restart the service. The host needs outbound HTTPS to
`personal.connectapi.garmin.com`; viewers' browsers need it to
`tiles.openfreemap.org` for the map.
