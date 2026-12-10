import { addDays } from "@/lib/analytics/calendarDate";
import { unitAtX, type Layout, type Sample } from "./landform-shape";

/**
 * What a landform can say about the unit (a day, or a week) under a pointer:
 * the reading itself, not the smoothed ridge. A port of `LandformReadings` in
 * apps/ios/Sources/Shared/LandformScrub.swift. Pure and serializable, so the
 * server page builds it and the client landform only looks things up.
 */
export type Reading = {
  /** Index in the window, 0 the oldest. */
  unit: number;
  /** The raw value as a figure: "63", "8.4", "6,240". */
  figure: string;
  /** "%", "mi", "ms"; null for a bare count. */
  unitText: string | null;
  /** The day ("Thu, Nov 26") or the week ("Nov 23 to 29"). */
  title: string;
};

export type LandformReadings = {
  /** Length of the window the ground is drawn over. */
  days: number;
  /** One reading per unit that has one, oldest first. */
  readings: Reading[];
};

/** "63%", "8.4 mi", "41 ms", "6,240". */
export function readingValueText(reading: Reading): string {
  if (reading.unitText === null) return reading.figure;
  return reading.unitText === "%" ? `${reading.figure}%` : `${reading.figure} ${reading.unitText}`;
}

/** The reading on `unit`, or when that unit has none (a gap in the data) the nearest one; the newer of two equally near. */
export function readingNearestToUnit(readings: LandformReadings, unit: number): Reading | null {
  let best: Reading | null = null;
  for (const r of readings.readings) {
    if (best === null) {
      best = r;
      continue;
    }
    const dr = Math.abs(r.unit - unit);
    const db = Math.abs(best.unit - unit);
    if (dr < db || (dr === db && r.unit > best.unit)) best = r;
  }
  return best;
}

export function readingAtX(readings: LandformReadings, x: number, layout: Layout): Reading | null {
  return readingNearestToUnit(readings, unitAtX(x, readings.days, layout));
}

/** "63", "8.4", "6,240": `digits` fraction digits with grouping. */
export function numberText(value: number, digits: number): string {
  return new Intl.NumberFormat("en-US", {
    minimumFractionDigits: digits,
    maximumFractionDigits: digits,
    useGrouping: true,
  }).format(value);
}

/** A `YYYY-MM-DD` day as "Thu, Nov 26". */
export function dayTitle(day: string): string {
  const [y, m, d] = day.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d)).toLocaleDateString("en-US", {
    timeZone: "UTC",
    weekday: "short",
    month: "short",
    day: "numeric",
  });
}

/**
 * Daily readings over a window of `days` ending on `lastDay` (`YYYY-MM-DD`):
 * the raw value, never the smoothed ridge, and the date.
 */
export function dailyReadings(
  samples: readonly Sample[],
  days: number,
  lastDay: string,
  unitText: string | null,
  digits = 0,
): LandformReadings {
  const byUnit = new Map<number, number>();
  for (const s of samples) byUnit.set(s.day, s.value);
  const readings: Reading[] = [];
  for (const [unit, value] of byUnit) {
    if (!Number.isInteger(unit) || unit < 0 || unit >= days || !Number.isFinite(value)) continue;
    readings.push({
      unit,
      figure: numberText(value, digits),
      unitText,
      title: dayTitle(addDays(lastDay, unit - (days - 1))),
    });
  }
  return { days, readings: readings.sort((a, b) => a.unit - b.unit) };
}
