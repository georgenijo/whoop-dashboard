/**
 * Open-Meteo client for the Environment page (flag `ENVIRONMENT_PAGE=1`).
 *
 * Open-Meteo is a keyless public API — no account, no token, nothing to put
 * in env. Three endpoints are used:
 *
 *   - archive   (`archive-api.open-meteo.com/v1/archive`)  — reanalysis
 *     history, a few days behind real time. Source of record for any date
 *     older than `ARCHIVE_LAG_DAYS`.
 *   - forecast  (`api.open-meteo.com/v1/forecast`, `past_days`) — the last
 *     week plus today, so recent nights are not blank while the archive
 *     catches up. These rows are marked `forecast` and replaced by archive
 *     values once the archive covers them.
 *   - air quality (`air-quality-api.open-meteo.com/v1/air-quality`) — hourly
 *     PM2.5 and US AQI (CAMS model). Reduced here to a daily mean PM2.5 and
 *     the day's worst-hour US AQI. Older years come back as nulls; those
 *     dates simply have no air-quality value.
 *
 * Everything is requested in the LOCATION's timezone, so a "day" is the
 * local calendar day at the location regardless of server or user zone.
 *
 * Pure URL builders and parsers are exported for fixture tests; the only
 * network call is `fetchOpenMeteoJson`, which takes an injectable `fetch`.
 */

export type EnvironmentLocation = {
  /** Stable cache key — rows in `environment_daily` are keyed by it. */
  key: string;
  name: string;
  latitude: number;
  longitude: number;
  timezone: string;
};

/** Norwood, Massachusetts (town centre). The only location for now. */
export const NORWOOD_MA: EnvironmentLocation = {
  key: "norwood-ma",
  name: "Norwood, MA",
  latitude: 42.1945,
  longitude: -71.1995,
  timezone: "America/New_York",
};

/** Dates at least this many days old are fetched from the archive. */
export const ARCHIVE_LAG_DAYS = 6;
/** The forecast endpoint's look-back used for the recent window. */
export const FORECAST_PAST_DAYS = 7;
/** Per-request timeout. */
export const FETCH_TIMEOUT_MS = 15_000;

const ARCHIVE_URL = "https://archive-api.open-meteo.com/v1/archive";
const FORECAST_URL = "https://api.open-meteo.com/v1/forecast";
const AIR_QUALITY_URL = "https://air-quality-api.open-meteo.com/v1/air-quality";

const DAILY_VARS = [
  "temperature_2m_max",
  "temperature_2m_min",
  "precipitation_sum",
  "sunrise",
  "sunset",
  "daylight_duration",
].join(",");
const HOURLY_AQ_VARS = "pm2_5,us_aqi";

export type WeatherDay = {
  date: string;
  temp_min_c: number | null;
  temp_max_c: number | null;
  precip_mm: number | null;
  /** True instant as UTC ISO (`YYYY-MM-DDTHH:MM:SSZ`). */
  sunrise: string | null;
  sunset: string | null;
  daylight_h: number | null;
};

export type AirQualityDay = {
  date: string;
  /** Mean of the day's non-null hourly PM2.5 values, µg/m³. */
  pm25_mean: number | null;
  /** Worst hourly US AQI of the day. */
  us_aqi_max: number | null;
};

function baseParams(loc: EnvironmentLocation): URLSearchParams {
  return new URLSearchParams({
    latitude: String(loc.latitude),
    longitude: String(loc.longitude),
    timezone: loc.timezone,
  });
}

export function buildArchiveUrl(loc: EnvironmentLocation, start: string, end: string): string {
  const p = baseParams(loc);
  p.set("start_date", start);
  p.set("end_date", end);
  p.set("daily", DAILY_VARS);
  return `${ARCHIVE_URL}?${p.toString()}`;
}

export function buildForecastUrl(loc: EnvironmentLocation): string {
  const p = baseParams(loc);
  p.set("past_days", String(FORECAST_PAST_DAYS));
  p.set("forecast_days", "1");
  p.set("daily", DAILY_VARS);
  return `${FORECAST_URL}?${p.toString()}`;
}

export function buildAirQualityUrl(loc: EnvironmentLocation, start: string, end: string): string {
  const p = baseParams(loc);
  p.set("start_date", start);
  p.set("end_date", end);
  p.set("hourly", HOURLY_AQ_VARS);
  return `${AIR_QUALITY_URL}?${p.toString()}`;
}

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

function num(v: unknown): number | null {
  return typeof v === "number" && Number.isFinite(v) ? v : null;
}

function str(v: unknown): string | null {
  return typeof v === "string" && v.length > 0 ? v : null;
}

function arrayAt(obj: Record<string, unknown>, key: string): unknown[] {
  const v = obj[key];
  return Array.isArray(v) ? v : [];
}

/**
 * Open-Meteo applies the REQUEST-time UTC offset (`utc_offset_seconds`) to
 * every timestamp in the range, so a summer sunrise fetched in winter comes
 * back an hour early as a local wall time. Undo that offset to get the true
 * instant, stored as UTC ISO (`…Z`). Date boundaries of the daily
 * aggregates use the same offset; an hour's shift in a daily min/max is
 * within the approximation the page already states.
 */
function toUtcIso(local: unknown, offsetSec: number): string | null {
  const s = str(local);
  if (!s || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(s)) return null;
  const ms = Date.parse(`${s}:00Z`) - offsetSec * 1000;
  return Number.isFinite(ms) ? new Date(ms).toISOString().replace(".000Z", "Z") : null;
}

/**
 * Parse an archive or forecast `daily` response. Throws on a response that
 * is not shaped like one (an API error body, a proxy page). A day is kept
 * only when both temperatures AND daylight are present (the values the
 * page uses): a partial day (e.g. precipitation
 * but no temperatures, as the archive returns while it catches up) is
 * dropped, so it is neither cached as final nor allowed to blank out values
 * already cached for that date.
 */
export function parseWeatherDaily(json: unknown): WeatherDay[] {
  if (!json || typeof json !== "object") throw new Error("open-meteo: response is not an object");
  const body = json as Record<string, unknown>;
  if (body.error) throw new Error(`open-meteo: ${String(body.reason ?? "error")}`);
  const daily = body.daily;
  if (!daily || typeof daily !== "object") throw new Error("open-meteo: response has no daily block");
  const offsetSec = num(body.utc_offset_seconds) ?? 0;
  const d = daily as Record<string, unknown>;
  const time = arrayAt(d, "time");
  const tmax = arrayAt(d, "temperature_2m_max");
  const tmin = arrayAt(d, "temperature_2m_min");
  const precip = arrayAt(d, "precipitation_sum");
  const sunrise = arrayAt(d, "sunrise");
  const sunset = arrayAt(d, "sunset");
  const daylight = arrayAt(d, "daylight_duration");
  const out: WeatherDay[] = [];
  time.forEach((t, i) => {
    if (typeof t !== "string" || !DATE_RE.test(t)) return;
    const daylightSec = num(daylight[i]);
    const day: WeatherDay = {
      date: t,
      temp_min_c: num(tmin[i]),
      temp_max_c: num(tmax[i]),
      precip_mm: num(precip[i]),
      sunrise: toUtcIso(sunrise[i], offsetSec),
      sunset: toUtcIso(sunset[i], offsetSec),
      daylight_h: daylightSec == null ? null : daylightSec / 3600,
    };
    if (day.temp_min_c == null || day.temp_max_c == null || day.daylight_h == null) return;
    out.push(day);
  });
  return out;
}

/**
 * Parse an hourly air-quality response into one row per local date. Dates
 * whose hours are all null are still returned (with null values) so the
 * caller can record that they were checked and not re-ask every refresh;
 * the upsert never lets a null replace a reading already cached.
 */
export function parseAirQualityHourly(json: unknown): AirQualityDay[] {
  if (!json || typeof json !== "object") throw new Error("open-meteo-aq: response is not an object");
  const body = json as Record<string, unknown>;
  if (body.error) throw new Error(`open-meteo-aq: ${String(body.reason ?? "error")}`);
  const hourly = body.hourly;
  if (!hourly || typeof hourly !== "object") throw new Error("open-meteo-aq: response has no hourly block");
  const h = hourly as Record<string, unknown>;
  const time = arrayAt(h, "time");
  const pm = arrayAt(h, "pm2_5");
  const aqi = arrayAt(h, "us_aqi");
  const byDate = new Map<string, { pmSum: number; pmN: number; aqiMax: number | null }>();
  time.forEach((t, i) => {
    if (typeof t !== "string") return;
    const date = t.slice(0, 10);
    if (!DATE_RE.test(date)) return;
    let acc = byDate.get(date);
    if (!acc) {
      acc = { pmSum: 0, pmN: 0, aqiMax: null };
      byDate.set(date, acc);
    }
    const p = num(pm[i]);
    if (p != null) {
      acc.pmSum += p;
      acc.pmN += 1;
    }
    const a = num(aqi[i]);
    if (a != null) acc.aqiMax = acc.aqiMax == null ? a : Math.max(acc.aqiMax, a);
  });
  return [...byDate.entries()]
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
    .map(([date, acc]) => ({
      date,
      pm25_mean: acc.pmN > 0 ? acc.pmSum / acc.pmN : null,
      us_aqi_max: acc.aqiMax,
    }));
}

export type FetchLike = (url: string, init?: RequestInit) => Promise<Response>;

/** Pause before the one retry of a transient failure. */
export const RETRY_DELAY_MS = 1_000;

class RetryableError extends Error {}

/**
 * A failure that may succeed on a later run (transport error, 429, 5xx after
 * the retry). Anything else — a 4xx, or a 200 whose body is not what we
 * asked for — will fail the same way next time.
 */
export class TransientOpenMeteoError extends Error {}

export function isTransientOpenMeteoError(err: unknown): boolean {
  return err instanceof TransientOpenMeteoError;
}

/**
 * GET one Open-Meteo URL as JSON with a timeout. Throws on non-2xx. A
 * transport error, 429 or 5xx is retried once after `retryDelayMs`; a 4xx
 * (bad request) is not.
 */
export async function fetchOpenMeteoJson(
  url: string,
  fetchImpl: FetchLike = fetch,
  timeoutMs: number = FETCH_TIMEOUT_MS,
  retryDelayMs: number = RETRY_DELAY_MS,
): Promise<unknown> {
  try {
    return await fetchOnce(url, fetchImpl, timeoutMs);
  } catch (err) {
    if (!(err instanceof RetryableError)) throw err;
    await new Promise((r) => setTimeout(r, retryDelayMs));
    try {
      return await fetchOnce(url, fetchImpl, timeoutMs);
    } catch (second) {
      throw second instanceof RetryableError ? new TransientOpenMeteoError(second.message) : second;
    }
  }
}

async function fetchOnce(url: string, fetchImpl: FetchLike, timeoutMs: number): Promise<unknown> {
  let resp: Response;
  try {
    resp = await fetchImpl(url, {
      signal: AbortSignal.timeout(timeoutMs),
      headers: { Accept: "application/json" },
      cache: "no-store",
    });
  } catch (err) {
    const cause = (err as { cause?: { code?: unknown } })?.cause?.code;
    const msg = err instanceof Error ? err.message : String(err);
    throw new RetryableError(`open-meteo transport: ${msg}${typeof cause === "string" ? ` (${cause})` : ""}`);
  }
  if (!resp.ok) {
    let reason = "";
    try {
      const body = (await resp.json()) as { reason?: unknown };
      if (typeof body?.reason === "string") reason = `: ${body.reason.slice(0, 200)}`;
    } catch {
      // non-JSON error body — status alone is enough
    }
    const message = `open-meteo HTTP ${resp.status}${reason}`;
    throw resp.status === 429 || resp.status >= 500 ? new RetryableError(message) : new Error(message);
  }
  let text: string;
  try {
    text = await resp.text();
  } catch (err) {
    // The headers arrived but the body did not (stream aborted, timeout, cut
    // connection): worth another try, not a permanent answer.
    throw new RetryableError(`open-meteo body: ${err instanceof Error ? err.message : String(err)}`);
  }
  try {
    return JSON.parse(text);
  } catch {
    // A complete body that is not JSON (e.g. a proxy's HTML error page) is
    // an answer, just a useless one — treated like a malformed response.
    throw new Error(`open-meteo: response is not JSON (${text.slice(0, 60).replace(/\s+/g, " ")})`);
  }
}
