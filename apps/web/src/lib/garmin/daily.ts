// Pure parsing and mapping of Garmin's daily wellness payloads (Personal API)
// into the Whoop-shaped day rows `garmin_recovery`, `garmin_cycles`,
// `garmin_sleep` and `garmin_daily_summary`. No DB and no network here, so the
// mapping is testable from the response fixtures in __fixtures__/daily/.
//
// Mapping (all dates are the user's local calendar day, sleep on its wake day):
//   sleep   dailySleepSummariesByDate  stage seconds -> light/deep/rem/awake ms;
//           in_bed_ms = the sleep window; efficiency = asleep / in bed;
//           averageRespirationValue -> respiratory_rate; awakeCount ->
//           disturbances.
//   hrv     hrv/daily                  lastNightAvg (overnight average) -> hrv.
//           Garmin's overnight HRV is the RMSSD average, like Whoop's.
//   rhr     v2/dailysummaries          heartRate.restingValue -> rhr.
//   cycles  v2/dailysummaries          calories.burnedActive (kcal) -> kilojoule,
//           heartRate.maxValue -> max_hr.
//
// Recovery, strain, sleep need, sleep performance and consistency are not
// mapped from Garmin: Coach calculates them from the rows above, with the same
// formulas as for an Apple Watch (lib/scores/coach-scores.ts). Garmin's own
// figures are kept beside them in `raw`, under their own names, and never
// stand in for a score:
//   Sleep Score         sleepScores.overall.value   raw.garmin_sleep_score
//   sleep need          sleepNeed.actual (minutes)  raw.garmin_sleep_need_ms
//   Body Battery at wake  the first Body Battery sample at or after the
//                       night's sleep end, within 3 hours
//                                                   raw.body_battery_at_wake

export const BODY_BATTERY_WAKE_WINDOW_MS = 3 * 3_600_000;
const DAY_MS = 86_400_000;
const KJ_PER_KCAL = 4.184;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

export type GarminSleepNight = {
  /** Wake day, YYYY-MM-DD. */
  date: string;
  start_ms: number;
  end_ms: number;
  /** Local wall-clock times as YYYY-MM-DDTHH:MM:SS (no zone), or null. */
  start_local: string | null;
  end_local: string | null;
  in_bed_ms: number;
  light_ms: number;
  deep_ms: number;
  rem_ms: number;
  awake_ms: number;
  /** Garmin's own sleep need. Kept in `raw`; Coach calculates the stored need. */
  sleep_need_ms: number | null;
  /** Garmin's Sleep Score, 0-100. Kept in `raw`; it is not sleep performance. */
  score: number | null;
  efficiency: number | null;
  respiratory_rate: number | null;
  disturbances: number | null;
};

export type GarminHrvDay = { date: string; hrv: number };

export type GarminWellnessDay = {
  date: string;
  resting_hr: number | null;
  max_hr: number | null;
  active_kj: number | null;
  stress_avg: number | null;
  steps: number | null;
  body_battery_min: number | null;
  body_battery_max: number | null;
};

export type GarminBodyBatteryDay = {
  date: string;
  /** [epoch ms, level] samples with a non-null level, ascending. */
  samples: [number, number][];
};

/** What one calendar day writes into the four tables. Null fields stay NULL. */
export type GarminDayRow = {
  date: string;
  sleep: GarminSleepNight | null;
  hrv: number | null;
  resting_hr: number | null;
  /** Garmin's Body Battery at wake, 0-100, or null. Kept in `raw`; it is not the recovery score. */
  body_battery_at_wake: number | null;
  max_hr: number | null;
  active_kj: number | null;
  stress_avg: number | null;
  body_battery_min: number | null;
  body_battery_max: number | null;
  steps: number | null;
};

const obj = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;

function num(v: unknown, min: number, max: number): number | null {
  return typeof v === "number" && Number.isFinite(v) && v >= min && v <= max ? v : null;
}

function isRealDate(date: unknown): date is string {
  if (typeof date !== "string" || !DATE_RE.test(date)) return false;
  const ms = Date.parse(`${date}T00:00:00Z`);
  return Number.isFinite(ms) && new Date(ms).toISOString().slice(0, 10) === date;
}

/** Garmin's "local" epoch is the local wall clock read as if it were UTC. */
function localIso(ms: unknown): string | null {
  if (typeof ms !== "number" || !Number.isFinite(ms)) return null;
  return new Date(ms).toISOString().slice(0, 19);
}

/** Parse the dailySleepSummariesByDate array. Nights Garmin did not record
 *  (entries with every field null) and malformed ones are skipped. */
export function parseSleepSummaries(body: unknown): GarminSleepNight[] {
  if (!Array.isArray(body)) return [];
  const out = new Map<string, GarminSleepNight>();
  for (const item of body) {
    const o = obj(item);
    if (!o || !isRealDate(o.calendarDate)) continue;
    const startMs = num(o.sleepStartTimestampGMT, 1e11, 1e14);
    const endMs = num(o.sleepEndTimestampGMT, 1e11, 1e14);
    const deep = num(o.deepSleepSeconds, 0, 86_400);
    const light = num(o.lightSleepSeconds, 0, 86_400);
    const rem = num(o.remSleepSeconds, 0, 86_400);
    const awake = num(o.awakeSleepSeconds, 0, 86_400) ?? 0;
    if (startMs === null || endMs === null || endMs <= startMs || endMs - startMs > DAY_MS) continue;
    if (deep === null || light === null || rem === null) continue;
    const asleepMs = Math.round((deep + light + rem) * 1000);
    if (asleepMs <= 0) continue;
    const awakeMs = Math.round(awake * 1000);
    // The window can be a few seconds shorter than the stages add up to.
    const inBed = Math.max(endMs - startMs, asleepMs + awakeMs);
    const scores = obj(o.sleepScores);
    const need = obj(o.sleepNeed);
    const needMin = need ? num(need.actual, 1, 1440) : null;
    out.set(o.calendarDate, {
      date: o.calendarDate,
      start_ms: startMs,
      end_ms: endMs,
      start_local: localIso(o.sleepStartTimestampLocal),
      end_local: localIso(o.sleepEndTimestampLocal),
      in_bed_ms: inBed,
      light_ms: Math.round(light * 1000),
      deep_ms: Math.round(deep * 1000),
      rem_ms: Math.round(rem * 1000),
      awake_ms: awakeMs,
      sleep_need_ms: needMin === null ? null : Math.round(needMin * 60_000),
      score: num(obj(scores?.overall)?.value, 0, 100),
      efficiency: Math.min(100, (asleepMs / inBed) * 100),
      respiratory_rate: num(o.averageRespirationValue, 4, 60),
      disturbances: num(o.awakeCount, 0, 500),
    });
  }
  return [...out.values()].sort((a, b) => a.date.localeCompare(b.date));
}

/** Parse `{ hrvSummaries: [{ calendarDate, lastNightAvg }] }`. */
export function parseHrvSummaries(body: unknown): GarminHrvDay[] {
  const list = obj(body)?.hrvSummaries;
  if (!Array.isArray(list)) return [];
  const out: GarminHrvDay[] = [];
  for (const item of list) {
    const o = obj(item);
    if (!o || !isRealDate(o.calendarDate)) continue;
    const hrv = num(o.lastNightAvg, 0.1, 500);
    if (hrv !== null) out.push({ date: o.calendarDate, hrv });
  }
  return out;
}

/** Parse `{ data: [{ calendarDate, heartRate, calories, stress, ... }] }`. */
export function parseDailySummaries(body: unknown): GarminWellnessDay[] {
  const list = obj(body)?.data;
  if (!Array.isArray(list)) return [];
  const out: GarminWellnessDay[] = [];
  for (const item of list) {
    const o = obj(item);
    if (!o || !isRealDate(o.calendarDate)) continue;
    const hr = obj(o.heartRate);
    const active = num(obj(o.calories)?.burnedActive, 0, 20_000);
    // Garmin reports -1 / absent for a stress average it could not compute.
    const stress = num(obj(o.stress)?.avgLevel, 0, 100);
    const bb = obj(o.bodyBattery);
    out.push({
      date: o.calendarDate,
      resting_hr: num(hr?.restingValue, 20, 250),
      max_hr: num(hr?.maxValue, 20, 250),
      active_kj: active !== null && active > 0 ? active * KJ_PER_KCAL : null,
      stress_avg: stress,
      steps: num(obj(obj(o.movement)?.steps)?.value, 0, 200_000),
      body_battery_min: num(bb?.minValue, 0, 100),
      body_battery_max: num(bb?.maxValue, 0, 100),
    });
  }
  return out;
}

/** Parse the bodyBattery reports array into per-day timestamped samples. */
export function parseBodyBattery(body: unknown): GarminBodyBatteryDay[] {
  if (!Array.isArray(body)) return [];
  const out: GarminBodyBatteryDay[] = [];
  for (const item of body) {
    const o = obj(item);
    if (!o || !isRealDate(o.date) || !Array.isArray(o.bodyBatteryValuesArray)) continue;
    const samples: [number, number][] = [];
    for (const pair of o.bodyBatteryValuesArray) {
      if (!Array.isArray(pair)) continue;
      const ts = num(pair[0], 1e11, 1e14);
      const level = num(pair[1], 0, 100);
      if (ts !== null && level !== null) samples.push([ts, level]);
    }
    samples.sort((a, b) => a[0] - b[0]);
    out.push({ date: o.date, samples });
  }
  return out;
}

/** Body Battery at wake: the first sample at or after the sleep end, within
 *  BODY_BATTERY_WAKE_WINDOW_MS. Null with no sleep or no sample in that window. */
export function bodyBatteryAtWake(samples: [number, number][], sleepEndMs: number): number | null {
  for (const [ts, level] of samples) {
    if (ts < sleepEndMs) continue;
    return ts - sleepEndMs <= BODY_BATTERY_WAKE_WINDOW_MS ? Math.round(level) : null;
  }
  return null;
}

/** Join the four parsed payloads into one row per calendar day. A day with no
 *  usable field at all produces no row. */
export function buildGarminDays(input: {
  sleep: GarminSleepNight[];
  hrv: GarminHrvDay[];
  wellness: GarminWellnessDay[];
  bodyBattery: GarminBodyBatteryDay[];
}): GarminDayRow[] {
  const days = new Map<string, GarminDayRow>();
  const row = (date: string): GarminDayRow => {
    let r = days.get(date);
    if (!r) {
      r = {
        date,
        sleep: null,
        hrv: null,
        resting_hr: null,
        body_battery_at_wake: null,
        max_hr: null,
        active_kj: null,
        stress_avg: null,
        body_battery_min: null,
        body_battery_max: null,
        steps: null,
      };
      days.set(date, r);
    }
    return r;
  };
  for (const n of input.sleep) row(n.date).sleep = n;
  for (const h of input.hrv) row(h.date).hrv = h.hrv;
  for (const w of input.wellness) {
    const r = row(w.date);
    r.resting_hr = w.resting_hr;
    r.max_hr = w.max_hr;
    r.active_kj = w.active_kj;
    r.stress_avg = w.stress_avg;
    r.steps = w.steps;
    r.body_battery_min = w.body_battery_min;
    r.body_battery_max = w.body_battery_max;
  }
  const samples = new Map(input.bodyBattery.map((d) => [d.date, d.samples]));
  for (const r of days.values()) {
    if (r.sleep) r.body_battery_at_wake = bodyBatteryAtWake(samples.get(r.date) ?? [], r.sleep.end_ms);
  }
  return [...days.values()]
    .filter(
      (r) =>
        r.sleep !== null ||
        r.hrv !== null ||
        r.resting_hr !== null ||
        r.max_hr !== null ||
        r.active_kj !== null,
    )
    .sort((a, b) => a.date.localeCompare(b.date));
}
