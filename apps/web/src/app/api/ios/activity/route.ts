import { requireAuth } from "@/lib/auth";
import { getUserSettings } from "@/lib/db";
import { DEFAULT_WEEKS, MAX_WEEKS } from "@/lib/ios/activity";
import { loadActivity } from "@/lib/ios/activity-loader";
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
    const body: ActivityResponse = loadActivity(user.id, tz, { weeks, before });
    return Response.json(body);
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
