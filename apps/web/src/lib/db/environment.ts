import "server-only";
import { dateRangeClause, hasTable, openWrite, safeQuery } from "./connection";
import type { AirQualityDay, WeatherDay } from "@/lib/environment/open-meteo";

// Environment page (ENVIRONMENT_PAGE=1). `environment_daily` is bootstrapped
// lazily in openWrite() (connection.ts). It holds public, location-keyed
// weather/daylight/air-quality rows — no user data — so it is read with
// safeQuery, not the forUser() wrapper. The join to a user's Whoop rows
// happens in lib/analytics/environment.ts over separately user-scoped reads.

export type WeatherSource = "archive" | "forecast";

export type EnvironmentDayRow = {
  date: string;
  temp_min_c: number | null;
  temp_max_c: number | null;
  precip_mm: number | null;
  sunrise: string | null;
  sunset: string | null;
  daylight_h: number | null;
  weather_source: WeatherSource | null;
  weather_fetched_at: string | null;
  /** Last time the archive was asked for this date (even if it had no data). */
  archive_checked_at: string | null;
  pm25_mean: number | null;
  us_aqi_max: number | null;
  aq_fetched_at: string | null;
};

const COLUMNS =
  "date, temp_min_c, temp_max_c, precip_mm, sunrise, sunset, daylight_h, " +
  "weather_source, weather_fetched_at, archive_checked_at, pm25_mean, us_aqi_max, aq_fetched_at";

export function getEnvironmentRange(
  locationKey: string,
  startDate: string,
  endDate: string,
): EnvironmentDayRow[] {
  return (
    safeQuery((db) => {
      if (!hasTable(db, "environment_daily")) return [];
      const range = dateRangeClause(startDate, endDate);
      return db
        .prepare(
          `SELECT ${COLUMNS} FROM environment_daily
            WHERE location_key = ? AND ${range.clause}
            ORDER BY date ASC`,
        )
        .all(locationKey, ...range.params) as EnvironmentDayRow[];
    }) ?? []
  );
}

/**
 * Upsert weather columns only (air-quality columns are left as they are).
 * A `forecast` row never overwrites an `archive` row: the archive is the
 * final value for a date. A null in the incoming row never replaces a value
 * already cached (COALESCE), so a partial response cannot erase good data.
 */
export function upsertEnvironmentWeather(
  locationKey: string,
  days: WeatherDay[],
  source: WeatherSource,
  fetchedAt: string,
): number {
  if (days.length === 0) return 0;
  const db = openWrite();
  if (!db) return 0;
  try {
    const stmt = db.prepare(
      `INSERT INTO environment_daily
         (location_key, date, temp_min_c, temp_max_c, precip_mm, sunrise, sunset,
          daylight_h, weather_source, weather_fetched_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(location_key, date) DO UPDATE SET
         temp_min_c = COALESCE(excluded.temp_min_c, environment_daily.temp_min_c),
         temp_max_c = COALESCE(excluded.temp_max_c, environment_daily.temp_max_c),
         precip_mm = COALESCE(excluded.precip_mm, environment_daily.precip_mm),
         sunrise = COALESCE(excluded.sunrise, environment_daily.sunrise),
         sunset = COALESCE(excluded.sunset, environment_daily.sunset),
         daylight_h = COALESCE(excluded.daylight_h, environment_daily.daylight_h),
         weather_source = excluded.weather_source,
         weather_fetched_at = excluded.weather_fetched_at
       -- IS NOT, not "<>": a row created by the air-quality upsert has a NULL
       -- weather_source, and NULL <> 'archive' is NULL (the update would be
       -- skipped).
       WHERE excluded.weather_source = 'archive'
          OR environment_daily.weather_source IS NOT 'archive'`,
    );
    let changed = 0;
    db.transaction(() => {
      for (const d of days) {
        changed += stmt.run(
          locationKey,
          d.date,
          d.temp_min_c,
          d.temp_max_c,
          d.precip_mm,
          d.sunrise,
          d.sunset,
          d.daylight_h,
          source,
          fetchedAt,
        ).changes;
      }
    })();
    return changed;
  } finally {
    db.close();
  }
}

/**
 * Record that the archive was asked for every date in `dates` (whether or
 * not it returned data), so the planner does not re-ask old dates that the
 * archive simply does not cover.
 */
export function markEnvironmentArchiveChecked(
  locationKey: string,
  dates: string[],
  checkedAt: string,
): void {
  if (dates.length === 0) return;
  const db = openWrite();
  if (!db) return;
  try {
    const stmt = db.prepare(
      `INSERT INTO environment_daily (location_key, date, archive_checked_at)
       VALUES (?, ?, ?)
       ON CONFLICT(location_key, date) DO UPDATE SET
         archive_checked_at = excluded.archive_checked_at`,
    );
    db.transaction(() => {
      for (const d of dates) stmt.run(locationKey, d, checkedAt);
    })();
  } finally {
    db.close();
  }
}

/**
 * Upsert air-quality columns only (weather columns are left as they are).
 * A null reading never replaces a cached one; `aq_fetched_at` always moves.
 */
export function upsertEnvironmentAirQuality(
  locationKey: string,
  days: AirQualityDay[],
  fetchedAt: string,
): number {
  if (days.length === 0) return 0;
  const db = openWrite();
  if (!db) return 0;
  try {
    const stmt = db.prepare(
      `INSERT INTO environment_daily (location_key, date, pm25_mean, us_aqi_max, aq_fetched_at)
       VALUES (?, ?, ?, ?, ?)
       ON CONFLICT(location_key, date) DO UPDATE SET
         pm25_mean = COALESCE(excluded.pm25_mean, environment_daily.pm25_mean),
         us_aqi_max = COALESCE(excluded.us_aqi_max, environment_daily.us_aqi_max),
         aq_fetched_at = excluded.aq_fetched_at`,
    );
    let changed = 0;
    db.transaction(() => {
      for (const d of days) {
        changed += stmt.run(locationKey, d.date, d.pm25_mean, d.us_aqi_max, fetchedAt).changes;
      }
    })();
    return changed;
  } finally {
    db.close();
  }
}
