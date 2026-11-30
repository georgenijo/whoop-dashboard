import "server-only";
/**
 * Keeps the `environment_daily` cache current for one location (flag
 * `ENVIRONMENT_PAGE=1`). Called from the Environment page in `after()`, so a
 * page view never waits on Open-Meteo; the page renders whatever is cached.
 *
 * Each run:
 *   1. Archive: dates in [backfillStart, today - ARCHIVE_LAG_DAYS] with no
 *      archive values that the archive has not been asked for yet (or, for
 *      the last ARCHIVE_RECHECK_DAYS, not supplied yet), grouped into spans
 *      of at most CHUNK_DAYS. The first run after the flag is turned on
 *      backfills the user's Whoop history (capped at MAX_BACKFILL_DAYS).
 *   2. Forecast: one request for the last week plus today, so recent nights
 *      have values before the archive catches up. Never overwrites archive.
 *   3. Air quality: every date never asked before, plus the last
 *      AQ_REFRESH_RECENT_DAYS (hours still filling in).
 *
 * A span that fails permanently (4xx, or a malformed body) is marked as
 * checked so it cannot block later spans; a transient failure is retried on
 * the next run. A step that fails is logged and recorded; the others still
 * run. Frequency is bounded by a cooldown in `app_settings` (6h after
 * success, 1h after a failure, 10 min while historical dates are still
 * unasked). A cross-process setting lock (lease REFRESH_LOCK_TTL_MS) guards
 * each run, the cooldown is rechecked under it, and a run stops starting new
 * requests after RUN_BUDGET_MS so it always finishes inside its lease.
 */
import { shiftDate } from "@/lib/range";
import { parseDate } from "@/lib/whoop/upsert";
import { forModule } from "@/lib/logger";
import {
  acquireSettingLock,
  getEnvironmentRange,
  getSetting,
  markEnvironmentArchiveChecked,
  releaseSettingLock,
  setSetting,
  upsertEnvironmentAirQuality,
  upsertEnvironmentWeather,
  type EnvironmentDayRow,
} from "@/lib/db";
import {
  ARCHIVE_LAG_DAYS,
  FETCH_TIMEOUT_MS,
  FORECAST_PAST_DAYS,
  buildAirQualityUrl,
  buildArchiveUrl,
  buildForecastUrl,
  fetchOpenMeteoJson,
  isTransientOpenMeteoError,
  parseAirQualityHourly,
  parseWeatherDaily,
  type EnvironmentLocation,
  type FetchLike,
} from "./open-meteo";

const log = forModule("environment");

export const REFRESH_OK_COOLDOWN_MS = 6 * 60 * 60 * 1000;
export const REFRESH_FAIL_COOLDOWN_MS = 60 * 60 * 1000;
/** While historical dates have never been asked for. */
export const REFRESH_GAP_COOLDOWN_MS = 10 * 60 * 1000;
/** Lock lease. Must exceed RUN_BUDGET_MS plus one worst-case request. */
export const REFRESH_LOCK_TTL_MS = 10 * 60 * 1000;
/** No new request starts after this long; the rest waits for the next run. */
export const RUN_BUDGET_MS = 4 * 60 * 1000;
/** ~5 years: the most history a backfill will ask for. */
export const MAX_BACKFILL_DAYS = 1827;
/** With no Whoop history yet, still show the last quarter's weather. */
export const DEFAULT_BACKFILL_DAYS = 90;
/** Maximum days per archive / air-quality request. */
export const CHUNK_DAYS = 366;
/** Bound on requests per step per run; the rest waits for the next run. */
export const MAX_CHUNKS_PER_STEP = 6;
/** Re-ask air quality for this many most-recent days on every run. */
export const AQ_REFRESH_RECENT_DAYS = 3;
/**
 * Archive dates this recent are re-asked until the archive supplies them;
 * older dates are asked once (the archive does not fill in years later).
 */
export const ARCHIVE_RECHECK_DAYS = 30;
/** Gaps of up to this many cached days are fetched through, not split. */
const MERGE_GAP_DAYS = 30;

// Worst case for one request is two timed-out attempts plus the retry pause.
const WORST_REQUEST_MS = 2 * FETCH_TIMEOUT_MS + 5_000;
if (RUN_BUDGET_MS + WORST_REQUEST_MS >= REFRESH_LOCK_TTL_MS) {
  throw new Error("environment refresh: run budget does not fit inside the lock lease");
}

export type RefreshState = {
  last_attempt: string;
  last_ok: string | null;
  status: "ok" | "error";
  error: string | null;
  /**
   * Where the next run resumes each backfill sweep: the day after the last
   * span a run actually started (null = from the oldest). Spans a run had to
   * skip — over budget — come first next time.
   */
  archive_cursor: string | null;
  aq_cursor: string | null;
};

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const cursorOf = (v: unknown): string | null => (typeof v === "string" && DATE_RE.test(v) ? v : null);

export function refreshStateKey(loc: EnvironmentLocation): string {
  return `environment_refresh:${loc.key}`;
}

export function refreshLockKey(loc: EnvironmentLocation): string {
  return `environment_refresh_lock:${loc.key}`;
}

export function readRefreshState(loc: EnvironmentLocation): RefreshState | null {
  const raw = getSetting(refreshStateKey(loc));
  if (!raw) return null;
  try {
    const v = JSON.parse(raw) as Partial<RefreshState>;
    if (typeof v.last_attempt !== "string") return null;
    return {
      last_attempt: v.last_attempt,
      last_ok: typeof v.last_ok === "string" ? v.last_ok : null,
      status: v.status === "error" ? "error" : "ok",
      error: typeof v.error === "string" ? v.error : null,
      archive_cursor: cursorOf(v.archive_cursor),
      aq_cursor: cursorOf(v.aq_cursor),
    };
  } catch {
    return null;
  }
}

/** Today's calendar date at the location. */
export function locationToday(loc: EnvironmentLocation, now: Date): string {
  return parseDate(now.toISOString(), loc.timezone);
}

/**
 * Where the cache should start: the day BEFORE the user's first Whoop day
 * (so that day can pair with its prior-day exposures), capped.
 */
export function backfillStartFor(earliestWhoopDate: string | null, today: string): string {
  const floor = shiftDate(today, -(MAX_BACKFILL_DAYS - 1));
  // No history: DEFAULT_BACKFILL_DAYS shown, plus the same one-day lead.
  if (!earliestWhoopDate) return shiftDate(today, -DEFAULT_BACKFILL_DAYS);
  const start = shiftDate(earliestWhoopDate, -1);
  return start < floor ? floor : start;
}

export type Span = { start: string; end: string };

function daysBetween(a: string, b: string): number {
  return Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86_400_000);
}

/**
 * Turn a sorted list of needed dates into request spans: runs separated by
 * at most MERGE_GAP_DAYS are merged (re-fetching a few cached days is cheaper
 * than another request), then each run is cut into CHUNK_DAYS pieces.
 */
export function datesToSpans(dates: string[]): Span[] {
  const runs: Span[] = [];
  for (const d of dates) {
    const last = runs[runs.length - 1];
    if (last && daysBetween(last.end, d) <= MERGE_GAP_DAYS + 1) last.end = d;
    else runs.push({ start: d, end: d });
  }
  const out: Span[] = [];
  for (const r of runs) {
    let s = r.start;
    while (s <= r.end) {
      const e = shiftDate(s, CHUNK_DAYS - 1);
      out.push({ start: s, end: e < r.end ? e : r.end });
      s = shiftDate(s, CHUNK_DAYS);
    }
  }
  return out;
}

export function eachDate(start: string, end: string): string[] {
  const out: string[] = [];
  for (let d = start; d <= end; d = shiftDate(d, 1)) out.push(d);
  return out;
}

type Needed = { archive: string[]; airQuality: string[] };

function neededDates(rows: EnvironmentDayRow[], backfillStart: string, today: string): Needed {
  const byDate = new Map(rows.map((r) => [r.date, r]));
  const archiveEnd = shiftDate(today, -ARCHIVE_LAG_DAYS);
  const recheckFrom = shiftDate(today, -ARCHIVE_RECHECK_DAYS);
  const archive =
    backfillStart <= archiveEnd
      ? eachDate(backfillStart, archiveEnd).filter((d) => {
          const r = byDate.get(d);
          // Final only when it holds everything the page uses; an older,
          // incomplete archive row is asked again (once, if historical).
          const complete =
            r?.weather_source === "archive" &&
            r.temp_min_c != null &&
            r.temp_max_c != null &&
            r.daylight_h != null;
          if (complete) return false;
          return !r?.archive_checked_at || d >= recheckFrom;
        })
      : [];
  const aqRecentStart = shiftDate(today, -(AQ_REFRESH_RECENT_DAYS - 1));
  const airQuality = eachDate(backfillStart, today).filter(
    (d) => d >= aqRecentStart || !byDate.get(d)?.aq_fetched_at,
  );
  return { archive, airQuality };
}

export type RefreshPlan = { archive: Span[]; airQuality: Span[]; forecast: boolean };

export type RefreshCursors = { archive?: string | null; airQuality?: string | null };

/**
 * Resume a date-ordered sweep at `cursor`: start at the first span that ends
 * on or after it, wrapping to the oldest when none does (or no cursor).
 */
function resumeAt(spans: Span[], cursor: string | null | undefined): Span[] {
  const i = cursor ? spans.findIndex((sp) => sp.end >= cursor) : 0;
  return i <= 0 ? spans : [...spans.slice(i), ...spans.slice(0, i)];
}

/**
 * Pure: what to fetch, given what is cached. Spans are capped per step.
 * When more spans are needed than the cap allows, each run resumes a
 * date-ordered sweep where the previous one stopped — the cursor is the day
 * after the last span a run actually *started*, persisted in the refresh
 * state. Keyed by date, not by run count or wall clock, it cannot alias with
 * the retry cadence, cannot skip a span when earlier ones fill in and leave
 * the list, and a span the run budget deferred comes first next run. So
 * spans that keep failing transiently cannot starve the rest.
 */
export function planRefresh(
  rows: EnvironmentDayRow[],
  backfillStart: string,
  today: string,
  cursors: RefreshCursors = {},
): RefreshPlan {
  const needed = neededDates(rows, backfillStart, today);
  const archive = datesToSpans(needed.archive);
  // The newest air-quality span (the recent days re-asked every run) always
  // goes first; the older gaps sweep behind it in the remaining slots.
  const aqSpans = datesToSpans(needed.airQuality);
  const newestAq = aqSpans.pop();
  return {
    archive: resumeAt(archive, cursors.archive).slice(0, MAX_CHUNKS_PER_STEP),
    airQuality: newestAq
      ? [newestAq, ...resumeAt(aqSpans, cursors.airQuality).slice(0, MAX_CHUNKS_PER_STEP - 1)]
      : [],
    forecast: true,
  };
}


/**
 * True while any historical date (older than the recheck / recent windows)
 * has never been asked of the archive or the air-quality API — i.e. the
 * backfill is not finished. Interior gaps count, not just the first date.
 */
export function hasBackfillGap(rows: EnvironmentDayRow[], backfillStart: string, today: string): boolean {
  const needed = neededDates(rows, backfillStart, today);
  const archiveHistoric = shiftDate(today, -ARCHIVE_RECHECK_DAYS);
  const aqHistoric = shiftDate(today, -AQ_REFRESH_RECENT_DAYS);
  return (
    needed.archive.some((d) => d < archiveHistoric) || needed.airQuality.some((d) => d < aqHistoric)
  );
}

/** Pure cooldown decision. */
export function isRefreshDue(
  state: RefreshState | null,
  now: Date,
  backfillGap: boolean,
): boolean {
  if (!state) return true;
  const last = Date.parse(state.last_attempt);
  if (!Number.isFinite(last)) return true;
  const elapsed = now.getTime() - last;
  if (state.status === "error") return elapsed >= REFRESH_FAIL_COOLDOWN_MS;
  if (backfillGap) return elapsed >= REFRESH_GAP_COOLDOWN_MS;
  return elapsed >= REFRESH_OK_COOLDOWN_MS;
}

export type RefreshResult = {
  ran: boolean;
  archiveDays: number;
  forecastDays: number;
  airQualityDays: number;
  /** Requests not started because the run budget ran out. */
  deferred: number;
  errors: string[];
};

function errText(err: unknown): string {
  const msg = err instanceof Error ? err.message : String(err);
  return msg.slice(0, 300);
}

/**
 * Run one refresh now. Holds a cross-process setting lock; returns
 * `ran: false` if another run holds it, or — with `onlyIfDue` — if the
 * cooldown (re-read under the lock) says a run already happened.
 */
export async function runEnvironmentRefresh(opts: {
  loc: EnvironmentLocation;
  backfillStart: string;
  now?: Date;
  fetchImpl?: FetchLike;
  onlyIfDue?: boolean;
  /** Test seam: wall clock used for the run budget. */
  clock?: () => number;
  retryDelayMs?: number;
}): Promise<RefreshResult> {
  const { loc, backfillStart } = opts;
  const now = opts.now ?? new Date();
  const fetchImpl = opts.fetchImpl ?? fetch;
  const clock = opts.clock ?? Date.now;
  const result: RefreshResult = {
    ran: false,
    archiveDays: 0,
    forecastDays: 0,
    airQualityDays: 0,
    deferred: 0,
    errors: [],
  };
  const lock = acquireSettingLock(refreshLockKey(loc), REFRESH_LOCK_TTL_MS);
  if (!lock) return result;
  try {
    const today = locationToday(loc, now);
    const rows = getEnvironmentRange(loc.key, backfillStart, today);
    if (
      opts.onlyIfDue &&
      !isRefreshDue(readRefreshState(loc), now, hasBackfillGap(rows, backfillStart, today))
    ) {
      return result;
    }
    result.ran = true;
    const fetchedAt = now.toISOString();
    const prevState = readRefreshState(loc);
    let archiveCursor = prevState?.archive_cursor ?? null;
    let aqCursor = prevState?.aq_cursor ?? null;
    const startedMs = clock();
    const get = (url: string) => fetchOpenMeteoJson(url, fetchImpl, FETCH_TIMEOUT_MS, opts.retryDelayMs);
    const overBudget = () => {
      if (clock() - startedMs < RUN_BUDGET_MS) return false;
      result.deferred += 1;
      return true;
    };

    try {
      const plan = planRefresh(rows, backfillStart, today, { archive: archiveCursor, airQuality: aqCursor });

      for (const span of plan.archive) {
        if (overBudget()) continue;
        archiveCursor = shiftDate(span.end, 1);
        const dates = eachDate(span.start, span.end);
        try {
          const days = parseWeatherDaily(await get(buildArchiveUrl(loc, span.start, span.end)));
          upsertEnvironmentWeather(loc.key, days, "archive", fetchedAt);
          markEnvironmentArchiveChecked(loc.key, dates, fetchedAt);
          result.archiveDays += days.length;
        } catch (err) {
          // A permanent failure would repeat every run and starve later spans.
          if (!isTransientOpenMeteoError(err)) markEnvironmentArchiveChecked(loc.key, dates, fetchedAt);
          result.errors.push(`archive ${span.start}..${span.end}: ${errText(err)}`);
        }
      }

      if (plan.forecast && !overBudget()) {
        try {
          const forecastStart = shiftDate(today, -FORECAST_PAST_DAYS);
          const days = parseWeatherDaily(await get(buildForecastUrl(loc))).filter(
            (d) => d.date >= forecastStart && d.date <= today,
          );
          upsertEnvironmentWeather(loc.key, days, "forecast", fetchedAt);
          result.forecastDays += days.length;
        } catch (err) {
          result.errors.push(`forecast: ${errText(err)}`);
        }
      }

      for (const [i, span] of plan.airQuality.entries()) {
        if (overBudget()) continue;
        // Index 0 is the reserved recent span; only the older gaps sweep.
        if (i > 0) aqCursor = shiftDate(span.end, 1);
        try {
          const days = parseAirQualityHourly(
            await get(buildAirQualityUrl(loc, span.start, span.end)),
          ).filter((d) => d.date >= span.start && d.date <= span.end);
          // Every date in the span was asked; ones the response left out get
          // a null reading (COALESCE keeps any cached value) so a span with
          // no coverage is not re-asked forever.
          const got = new Set(days.map((d) => d.date));
          const missing = eachDate(span.start, span.end)
            .filter((date) => !got.has(date))
            .map((date) => ({ date, pm25_mean: null, us_aqi_max: null }));
          upsertEnvironmentAirQuality(loc.key, [...days, ...missing], fetchedAt);
          result.airQualityDays += days.length;
        } catch (err) {
          if (!isTransientOpenMeteoError(err)) {
            upsertEnvironmentAirQuality(
              loc.key,
              eachDate(span.start, span.end).map((date) => ({ date, pm25_mean: null, us_aqi_max: null })),
              fetchedAt,
            );
          }
          result.errors.push(`air-quality ${span.start}..${span.end}: ${errText(err)}`);
        }
      }
    } catch (err) {
      result.errors.push(errText(err));
    }

    const ok = result.errors.length === 0;
    const state: RefreshState = {
      last_attempt: fetchedAt,
      last_ok: ok ? fetchedAt : prevState?.last_ok ?? null,
      status: ok ? "ok" : "error",
      error: ok ? null : result.errors[0],
      archive_cursor: archiveCursor,
      aq_cursor: aqCursor,
    };
    setSetting(refreshStateKey(loc), JSON.stringify(state));
  } finally {
    releaseSettingLock(lock);
  }

  if (!result.ran) return result;
  if (result.errors.length > 0) {
    log.warn({ location: loc.key, errors: result.errors.slice(0, 3) }, "environment_refresh_partial_failure");
  } else {
    log.info(
      {
        location: loc.key,
        archive_days: result.archiveDays,
        forecast_days: result.forecastDays,
        aq_days: result.airQualityDays,
        deferred: result.deferred,
      },
      "environment_refresh_ok",
    );
  }
  return result;
}

let inFlight: Promise<RefreshResult> | null = null;

/**
 * In-process de-dup around `runEnvironmentRefresh`; never throws. The
 * cooldown is re-checked under the lock, so a callback queued by an earlier
 * page view does not re-run right after another run finished.
 */
export function refreshEnvironmentInBackground(opts: {
  loc: EnvironmentLocation;
  backfillStart: string;
}): Promise<RefreshResult | null> {
  if (!inFlight) {
    inFlight = runEnvironmentRefresh({ ...opts, onlyIfDue: true }).finally(() => {
      inFlight = null;
    });
  }
  return inFlight.catch((err) => {
    log.error({ location: opts.loc.key, err: errText(err) }, "environment_refresh_failed");
    return null;
  });
}
