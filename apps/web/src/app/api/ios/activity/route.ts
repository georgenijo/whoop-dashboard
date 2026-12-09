import { requireAuth } from "@/lib/auth";
import {
  getDailyMovementRange,
  getRecoveryRange,
  getSleepRange,
  getUserSettings,
  getWorkoutRowsRange,
  getWorkoutSourceMarkers,
} from "@/lib/db";
import { getGarminLinkedWorkoutIds, getGarminRouteWorkoutIds } from "@/lib/db/garmin";
import { asleepHours } from "@/lib/analytics/weekly";
import { isGarminEnabled } from "@/lib/garmin-flag";
import {
  DEFAULT_WEEKS,
  MAX_WEEKS,
  RUN_SERIES_WEEKS,
  buildActivity,
  dateInTz,
  newestWeekStart,
} from "@/lib/ios/activity";
import { shiftDate } from "@/lib/range";
import { buildWorkoutSourceMap } from "@/lib/workout-sources";
import type { ActivityResponse } from "./contract";

export const dynamic = "force-dynamic";

const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/;

function isRealDate(s: string): boolean {
  if (!ISO_DATE.test(s)) return false;
  const d = new Date(`${s}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
}

function badRequest(error: string): Response {
  return Response.json({ error }, { status: 400 });
}

export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);

    const params = new URL(req.url).searchParams;
    let weeks = DEFAULT_WEEKS;
    const rawWeeks = params.get("weeks");
    if (rawWeeks !== null) {
      if (!/^\d+$/.test(rawWeeks) || Number(rawWeeks) < 1) {
        return badRequest("Invalid weeks. Expected an integer of 1 or more");
      }
      weeks = Math.min(Number(rawWeeks), MAX_WEEKS);
    }
    const before = params.get("before");
    if (before !== null && !isRealDate(before)) {
      return badRequest("Invalid before. Expected YYYY-MM-DD");
    }

    // Same "today" convention as /api/ios/dashboard: the saved timezone, then
    // the account's, then UTC.
    const tz = getUserSettings(user.id)?.tz ?? user.timezone ?? "UTC";
    const now = new Date();
    const today = dateInTz(now, tz);

    // The same session selection as /api/ios/workouts (getWorkoutRowsRange:
    // Whoop rows are SCORED-only at write time, HealthKit and Garmin rows are
    // merged into them). The whole history is one read: records need all of it.
    // Pad the end a day: a row's stored date and its local start can differ.
    const horizon = shiftDate(today, 1);
    const rows = getWorkoutRowsRange(user.id, "0000-01-01", horizon);

    // The weeks on this page, padded a day each side (stored vs local dates).
    const newest = newestWeekStart(today, before);
    const pageStart = shiftDate(newest, -7 * (weeks - 1) - 1);
    const pageEnd = shiftDate(newest, 7);
    const pageIds = rows
      .filter((r) => r.date >= pageStart && r.date <= pageEnd)
      .map((r) => r.id);

    const garmin = isGarminEnabled();
    const sources = buildWorkoutSourceMap(
      pageIds,
      getWorkoutSourceMarkers(user.id, pageStart, pageEnd),
      garmin ? getGarminLinkedWorkoutIds(user.id) : new Set<string>(),
    );
    const routeIds = garmin ? getGarminRouteWorkoutIds(user.id, pageIds) : new Set<string>();

    // Row origins over all history: records and the year need them too.
    const healthKitOnlyIds = new Set<string>();
    for (const [id, m] of getWorkoutSourceMarkers(user.id, "0000-01-01", horizon)) {
      if (m.source === "healthkit") healthKitOnlyIds.add(id);
    }

    const recovery = getRecoveryRange(user.id, pageStart, pageEnd);
    const sleep = getSleepRange(user.id, pageStart, pageEnd).map((s) => ({
      date: s.date,
      hours: asleepHours(s),
    }));

    // Steps for the page and the 12-week series behind it.
    const stepsStart = shiftDate(newest, -7 * (RUN_SERIES_WEEKS - 1));
    const steps = getDailyMovementRange(user.id, stepsStart < pageStart ? stepsStart : pageStart, pageEnd);

    const body: ActivityResponse = buildActivity({
      now,
      tz,
      rows,
      weeks,
      before,
      sources,
      routeIds,
      healthKitOnlyIds,
      recovery,
      sleep,
      steps,
    });
    return Response.json(body);
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
