import "server-only";
import { todayInTz } from "@/lib/analytics/calendarDate";
import { getSavedTimeZone } from "@/lib/db/user_settings";
import { resolveRangeWindow } from "@/lib/range";

// Strict range validation for the iOS API surface. `lib/range.ts:parseDays`
// is permissive (defaults to 30d on any unknown value) — fine for web URL
// params, but the iOS contract returns 400 on garbage so the app can surface
// the bad call. Keep this separate so the web behaviour is untouched.

export const IOS_RANGES = ["7d", "14d", "30d", "90d"] as const;
export type IosRange = (typeof IOS_RANGES)[number];

const RANGE_DAYS: Record<IosRange, number> = {
  "7d": 7,
  "14d": 14,
  "30d": 30,
  "90d": 90,
};

export function parseRange(req: Request): { days: number; range: IosRange } | Response {
  const raw = new URL(req.url).searchParams.get("range") ?? "30d";
  if (!(IOS_RANGES as readonly string[]).includes(raw)) {
    return Response.json(
      { error: `Invalid range. Expected one of: ${IOS_RANGES.join(", ")}` },
      { status: 400 },
    );
  }
  const range = raw as IosRange;
  return { days: RANGE_DAYS[range], range };
}

export function rangeLabel(range: IosRange): string {
  return `${range.replace("d", "")} days`;
}

/** Local server date `YYYY-MM-DD` — same convention as the strain page. */
export function localToday(d = new Date()): string {
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, "0");
  const day = String(d.getDate()).padStart(2, "0");
  return `${y}-${m}-${day}`;
}

function isCalendarDate(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || value.startsWith("0000-")) return false;
  const date = new Date(`${value}T00:00:00Z`);
  return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value;
}

/** Resolve an optional account-local end. Omitted ends retain the original server-local window. */
export function parseHistoryWindow(req: Request, userId: number, fallbackZone = "UTC") {
  const parsed = parseRange(req);
  if (parsed instanceof Response) return parsed;

  const now = new Date();
  // Match the originating page: Today uses UTC without onboarding settings,
  // Activity uses the timezone from the signed-in account in that case.
  const zone = getSavedTimeZone(userId) ?? fallbackZone;
  const accountToday = todayInTz(now, zone);
  const rawEnd = new URL(req.url).searchParams.get("end");
  const end = rawEnd === "today" ? accountToday : rawEnd;

  if (end !== null && !isCalendarDate(end)) {
    return Response.json({ error: "Invalid end. Expected today or a real day as YYYY-MM-DD" }, { status: 400 });
  }
  if (end !== null && end > accountToday) {
    return Response.json({ error: "Invalid end. It is after today" }, { status: 400 });
  }
  return { end, accountToday, zone, window: resolveRangeWindow(parsed.range, end ?? localToday(now)) };
}
