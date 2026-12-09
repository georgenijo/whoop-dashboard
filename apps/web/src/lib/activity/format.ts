import type { DistanceUnit } from "@/lib/coach/distance-unit";

/**
 * Words and numbers for the Activity pages: distance, pace and climb in the
 * user's unit, durations, counts and calendar-day names. A port of
 * `ActivityUnits` and `ActivityWords` in apps/ios/Sources/Activity/ActivityUnits.swift
 * and the `CalendarDay` formatting in ActivityLog.swift. Pure, so every
 * sentence is tested.
 *
 * Days are `YYYY-MM-DD` keys with no timezone; names come from UTC noon, so a
 * date reads the same wherever the server runs.
 */

export const METERS_PER_MILE = 1609.344;
const FEET_PER_METER = 3.28084;

export function unitMeters(unit: DistanceUnit): number {
  return unit === "mi" ? METERS_PER_MILE : 1000;
}

export function distanceIn(meters: number, unit: DistanceUnit): number {
  return meters / unitMeters(unit);
}

/** "5.85", "19.8": `digits` fraction digits with grouping. */
export function distanceText(meters: number, unit: DistanceUnit, digits = 2): string {
  return new Intl.NumberFormat("en-US", {
    minimumFractionDigits: digits,
    maximumFractionDigits: digits,
  }).format(distanceIn(meters, unit));
}

/** "5.85 mi". */
export function distanceWithUnit(meters: number, unit: DistanceUnit, digits = 2): string {
  return `${distanceText(meters, unit, digits)} ${unit}`;
}

/** "/mi" or "/km". */
export function paceLabel(unit: DistanceUnit): string {
  return unit === "mi" ? "/mi" : "/km";
}

/** Seconds per mile or per km, from seconds per km. */
export function paceFromSecPerKm(secPerKm: number, unit: DistanceUnit): number {
  return unit === "mi" ? (secPerKm * METERS_PER_MILE) / 1000 : secPerKm;
}

/** Seconds per unit from a time and a distance; null when either is unusable. */
export function paceFromTime(durationSec: number, meters: number, unit: DistanceUnit): number | null {
  if (!(durationSec > 0) || !(meters > 0)) return null;
  return durationSec / distanceIn(meters, unit);
}

/** "13:56": minutes and seconds per unit. */
export function paceText(secondsPerUnit: number): string {
  if (!Number.isFinite(secondsPerUnit) || secondsPerUnit <= 0) return "—";
  const total = Math.round(secondsPerUnit);
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`;
}

/** Climb as "281 ft" or "86 m". */
export function climbText(meters: number, unit: DistanceUnit): string {
  return unit === "mi" ? `${Math.round(meters * FEET_PER_METER)} ft` : `${Math.round(meters)} m`;
}

/** Rounds half away from zero, as Swift's `.rounded()` does (JS rounds half up). */
export const round = (value: number): number => Math.sign(value) * Math.round(Math.abs(value));

/** "1 h 28 min", "38 min", "2 h 00 min": minutes are padded once there are hours. */
export function duration(seconds: number): string {
  const minutes = round(Math.max(0, seconds) / 60);
  const h = Math.floor(minutes / 60);
  const m = minutes % 60;
  return h > 0 ? `${h} h ${String(m).padStart(2, "0")} min` : `${m} min`;
}

/** "1h 28m", "45m", "2h": the short form for scannable lines. */
export function compactDuration(seconds: number): string {
  const minutes = round(Math.max(0, seconds) / 60);
  const h = Math.floor(minutes / 60);
  const m = minutes % 60;
  if (h === 0) return `${m}m`;
  return m === 0 ? `${h}h` : `${h}h ${m}m`;
}

/** A duration as a hero figure: "6.6 h", or "38 min" under an hour. */
export function durationFigure(seconds: number): { figure: string; unit: string } {
  if (seconds < 3600) return { figure: String(round(seconds / 60)), unit: "min" };
  return { figure: (seconds / 3600).toFixed(1), unit: "h" };
}

/** "5 sessions", "1 run": a count with its noun, in digits. */
export function count(n: number, one: string, many: string): string {
  return `${n} ${n === 1 ? one : many}`;
}

const SMALL = [
  "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
  "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen", "twenty",
];

/** "six", up to twenty; digits after that. */
export function numberWord(n: number): string {
  return n >= 0 && n <= 20 ? SMALL[n] : String(n);
}

/** "Six", for the start of a sentence. */
export function capitalizedNumber(n: number): string {
  const word = numberWord(n);
  return word.charAt(0).toUpperCase() + word.slice(1);
}

/** "Running", "Weightlifting", "Trail Running": the sport as a name. */
export function sportName(raw: string | null | undefined): string {
  if (!raw) return "Workout";
  return raw
    .replace(/_/g, " ")
    .toLowerCase()
    .replace(/(^|[\s\-/])(\p{L})/gu, (_m, sep: string, ch: string) => sep + ch.toUpperCase());
}

export type SportKind = "run" | "walk" | "other";

export function sportKind(raw: string | null | undefined): SportKind {
  const s = (raw ?? "").toLowerCase();
  if (s.includes("run")) return "run";
  if (s.includes("walk")) return "walk";
  return "other";
}

// ---------- Calendar days ----------

const parts = (day: string): [number, number, number] => {
  const [y, m, d] = day.slice(0, 10).split("-").map(Number);
  return [y, m, d];
};

const dateOf = (day: string): Date => {
  const [y, m, d] = parts(day);
  return new Date(Date.UTC(y, m - 1, d, 12));
};

export function isDayKey(value: string | null | undefined): value is string {
  return typeof value === "string" && /^\d{4}-\d{2}-\d{2}/.test(value);
}

export function addDaysKey(day: string, n: number): string {
  const d = dateOf(day);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

/** Whole days from `a` to `b`. */
export function daysBetween(a: string, b: string): number {
  return Math.round((dateOf(b).getTime() - dateOf(a).getTime()) / 86_400_000);
}

/** The Monday of the calendar week holding `day`. */
export function mondayOf(day: string): string {
  const dow = dateOf(day).getUTCDay(); // 0 = Sunday
  return addDaysKey(day, -((dow + 6) % 7));
}

const fmt = (day: string, options: Intl.DateTimeFormatOptions): string =>
  dateOf(day).toLocaleDateString("en-US", { timeZone: "UTC", ...options });

/** "Dec 6". */
export const monthDay = (day: string): string => fmt(day, { month: "short", day: "numeric" });
/** "December 6". */
export const monthDayLong = (day: string): string => fmt(day, { month: "long", day: "numeric" });
/** "Sunday". */
export const weekdayLong = (day: string): string => fmt(day, { weekday: "long" });
/** "Sun". */
export const weekdayShort = (day: string): string => fmt(day, { weekday: "short" });
/** "Sunday, December 6". */
export const weekdayMonthDay = (day: string): string => fmt(day, { weekday: "long", month: "long", day: "numeric" });
/** "Sun, Dec 6". */
export const weekdayMonthDayShort = (day: string): string => fmt(day, { weekday: "short", month: "short", day: "numeric" });
/** The day of the month. */
export const dayNumber = (day: string): string => String(parts(day)[2]);

/**
 * "November 23 to 29", or "November 30 to December 6" across a month;
 * `abbreviated` gives "Nov 23 to 29" and "Nov 30 to Dec 6", for a note that
 * must stay on one line.
 */
export function weekRange(start: string, end: string, abbreviated = false): string {
  const first = abbreviated ? monthDay(start) : monthDayLong(start);
  const [sy, sm] = parts(start);
  const [ey, em] = parts(end);
  if (sy === ey && sm === em) return `${first} to ${dayNumber(end)}`;
  return `${first} to ${abbreviated ? monthDay(end) : monthDayLong(end)}`;
}
