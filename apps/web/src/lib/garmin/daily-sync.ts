import "server-only";
import { openWrite } from "@/lib/db/connection";
import { forModule } from "@/lib/logger";
import { GarminApiError } from "./client";
import {
  fetchBodyBattery,
  fetchDailySummaries,
  fetchHrvSummaries,
  fetchSleepSummaries,
  GARMIN_BODY_BATTERY_WINDOW_DAYS,
  GARMIN_SLEEP_WINDOW_DAYS,
} from "./daily-client";
import { garminDailyRange, writeGarminDays } from "./daily-store";
import {
  buildGarminDays,
  parseBodyBattery,
  parseDailySummaries,
  parseHrvSummaries,
  parseSleepSummaries,
} from "./daily";

const log = forModule("garmin-daily-sync");

/** First run (nothing stored) pulls this far back. Summaries and HRV accept 90
 *  days in one request; sleep and Body Battery go in 31-day chunks. */
export const GARMIN_DAILY_BACKFILL_DAYS = 90;
/** Later runs re-read this window (a night's score and HRV settle after wake). */
export const GARMIN_DAILY_INCREMENTAL_DAYS = 14;
/** Wall-clock budget for the whole daily phase of one run. */
export const GARMIN_DAILY_BUDGET_MS = 60_000;
/** A user whose history still stops short of the backfill window (a partial
 *  backfill, or a watch worn for a few weeks) retries the long pull at most
 *  this often per process. */
const BACKFILL_RETRY_MS = 24 * 3_600_000;
const backfillAttempt = new Map<number, number>();

/** Test hook. */
export function clearGarminDailyState(): void {
  backfillAttempt.clear();
}

function isoDaysAgo(days: number, now: Date): string {
  return new Date(now.getTime() - days * 86_400_000).toISOString().slice(0, 10);
}

function shift(date: string, days: number): string {
  return new Date(Date.parse(`${date}T00:00:00Z`) + days * 86_400_000).toISOString().slice(0, 10);
}

export type GarminDailySyncResult = { days: number; backfill: boolean };

/**
 * Pull Garmin's daily wellness (sleep, overnight HRV, resting HR, Body Battery)
 * into the `garmin_*` daily tables. The first run, and a retry once a day while
 * history stops short of the window, reads 90 days; every other run re-reads
 * the last 14. Sleep and Body Battery are cut into 31-day chunks, newest first,
 * so recent data lands even if an older chunk fails. Never throws: a rejected
 * credential or rate limit ends the phase quietly, any other failure is logged
 * by status and retried next tick.
 */
export async function syncGarminDaily(opts: {
  userId: number;
  accessToken: string;
  fetchImpl: typeof fetch;
  now?: Date;
  budgetMs?: number;
}): Promise<GarminDailySyncResult> {
  const { userId, accessToken, fetchImpl } = opts;
  const now = opts.now ?? new Date();
  const deadline = Date.now() + (opts.budgetMs ?? GARMIN_DAILY_BUDGET_MS);
  const result: GarminDailySyncResult = { days: 0, backfill: false };
  try {
    const today = isoDaysAgo(0, now);
    const backfillFrom = isoDaysAgo(GARMIN_DAILY_BACKFILL_DAYS - 1, now);
    const probe = openWrite();
    if (!probe) throw new Error("DB unavailable");
    let first: string | null;
    try {
      first = garminDailyRange(probe, userId).first;
    } finally {
      probe.close();
    }
    const lastAttempt = backfillAttempt.get(userId) ?? 0;
    // `first` within a week of the window start counts as fully backfilled.
    const short = first === null || first > shift(backfillFrom, 7);
    result.backfill = short && now.getTime() - lastAttempt >= BACKFILL_RETRY_MS;
    if (result.backfill) backfillAttempt.set(userId, now.getTime());
    const from = result.backfill ? backfillFrom : isoDaysAgo(GARMIN_DAILY_INCREMENTAL_DAYS - 1, now);

    // One request each, whatever the span (up to 90 days).
    const wellness = parseDailySummaries(await fetchDailySummaries(accessToken, from, today, fetchImpl));
    const hrv = parseHrvSummaries(await fetchHrvSummaries(accessToken, from, today, fetchImpl));

    const chunk = Math.min(GARMIN_SLEEP_WINDOW_DAYS, GARMIN_BODY_BATTERY_WINDOW_DAYS);
    for (let end = today; end >= from; end = shift(end, -chunk)) {
      if (Date.now() >= deadline) break;
      const windowStart = shift(end, -(chunk - 1));
      const start = windowStart < from ? from : windowStart;
      const sleep = parseSleepSummaries(
        await fetchSleepSummaries(accessToken, start, end, fetchImpl),
      ).filter((n) => n.date >= start && n.date <= end);
      const bodyBattery = parseBodyBattery(await fetchBodyBattery(accessToken, start, end, fetchImpl));
      const days = buildGarminDays({
        sleep,
        hrv: hrv.filter((h) => h.date >= start && h.date <= end),
        wellness: wellness.filter((w) => w.date >= start && w.date <= end),
        bodyBattery,
      });
      if (days.length === 0) continue;
      const db = openWrite();
      if (!db) throw new Error("DB unavailable");
      try {
        result.days += writeGarminDays(db, userId, days);
      } finally {
        db.close();
      }
    }
  } catch (err) {
    const status = err instanceof GarminApiError ? err.status : null;
    if (status !== 401 && status !== 403 && status !== 429) {
      log.warn(
        { user_id: userId, status, err: (err instanceof Error ? err.message : String(err)).slice(0, 200) },
        "garmin daily failed",
      );
    }
  }
  return result;
}
