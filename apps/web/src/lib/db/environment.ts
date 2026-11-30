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
  pm25_mean: number | null;
  us_aqi_max: number | null;
  aq_fetched_at: string | null;
};

const COLUMNS =
  "date, temp_min_c, temp_max_c, precip_mm, sunrise, sunset, daylight_h, " +
  "weather_source, weather_fetched_at, pm25_mean, us_aqi_max, aq_fetched_at";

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
 * final value for a date.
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
         temp_min_c = excluded.temp_min_c,
         temp_max_c = excluded.temp_max_c,
         precip_mm = excluded.precip_mm,
         sunrise = excluded.sunrise,
         sunset = excluded.sunset,
         daylight_h = excluded.daylight_h,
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

/** Upsert air-quality columns only (weather columns are left as they are). */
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
         pm25_mean = excluded.pm25_mean,
         us_aqi_max = excluded.us_aqi_max,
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
