import { requireAuth } from "@/lib/auth";
import { getSleepRange, getUserSettings } from "@/lib/db";
import {
  MIN_NIGHTS,
  MIN_SRI_PAIRS,
  REGULARITY_WINDOWS,
  computeSleepRegularity,
  shiftDate,
  type RegularityNight,
  type RegularityTone,
  type RegularityWindow,
  type TimingStats,
} from "@/lib/analytics/sleepRegularity";
import { isSleepRegularityEnabled } from "@/lib/sleep-regularity-flag";
import { parseDate } from "@/lib/whoop/upsert";

export const dynamic = "force-dynamic";

/**
 * iOS mirror of `/sleep/regularity`. Same gate, same reader, same analytics
 * module as the web page; only the transport differs (bearer JSON, strict
 * `window` validation like the rest of the iOS surface).
 */

type NightJson = {
  date: string;
  bed_date: string;
  bed_from_anchor: number;
  wake_from_anchor: number;
  hours: number;
  weekend: boolean;
};

type TimingJson = {
  median: number;
  sd_min: number;
  earliest: { hour: number; date: string };
  latest: { hour: number; date: string };
};

type RegularityResponse = {
  status: "ok" | "insufficient";
  window_days: RegularityWindow;
  windows: number[];
  min_nights: number;
  min_sri_pairs: number;
  start: string;
  end: string;
  nights: NightJson[];
  sri: number | null;
  match_pct: number | null;
  sri_pairs: number | null;
  bedtime: TimingJson | null;
  wake: TimingJson | null;
  social_jetlag: {
    minutes: number;
    weekday_mid: number;
    weekend_mid: number;
    weekday_nights: number;
    weekend_nights: number;
  } | null;
  rating: { label: string; tone: RegularityTone; basis: "sri" | "timing" } | null;
  tip: string | null;
};

/** Today's calendar date in the user's zone; falls back to UTC on a bad tz. */
function userToday(tz: string | null | undefined, now: Date): string {
  try {
    return parseDate(now.toISOString(), tz || "UTC");
  } catch {
    return parseDate(now.toISOString(), "UTC");
  }
}

function parseWindow(req: Request): RegularityWindow | Response {
  const raw = new URL(req.url).searchParams.get("window");
  if (raw == null) return 30;
  const match = REGULARITY_WINDOWS.find((w) => String(w) === raw);
  if (match == null) {
    return Response.json(
      { error: `Invalid window. Expected one of: ${REGULARITY_WINDOWS.join(", ")}` },
      { status: 400 },
    );
  }
  return match;
}

function night(n: RegularityNight): NightJson {
  return {
    date: n.date,
    bed_date: n.bedDate,
    bed_from_anchor: n.bedFromAnchor,
    wake_from_anchor: n.wakeFromAnchor,
    hours: n.hours,
    weekend: n.weekend,
  };
}

function timing(t: TimingStats): TimingJson {
  return { median: t.median, sd_min: t.sdMin, earliest: t.earliest, latest: t.latest };
}

export async function GET(req: Request) {
  // Gate first: with the flag off this route does no auth or DB work, exactly
  // like the web page's notFound().
  if (!isSleepRegularityEnabled()) {
    return Response.json({ error: "Not found" }, { status: 404 });
  }
  try {
    const { user } = await requireAuth(req);
    const windowDays = parseWindow(req);
    if (windowDays instanceof Response) return windowDays;

    const today = userToday(getUserSettings(user.id)?.tz, new Date());
    const rows = getSleepRange(user.id, shiftDate(today, -(windowDays - 1)), today);
    const result = computeSleepRegularity(rows, today, windowDays);

    const base = {
      status: result.status,
      window_days: result.windowDays,
      windows: [...REGULARITY_WINDOWS],
      min_nights: MIN_NIGHTS,
      min_sri_pairs: MIN_SRI_PAIRS,
      start: result.start,
      end: result.end,
      nights: result.nights.map(night),
    };
    const body: RegularityResponse =
      result.status === "insufficient"
        ? {
            ...base,
            sri: null,
            match_pct: null,
            sri_pairs: null,
            bedtime: null,
            wake: null,
            social_jetlag: null,
            rating: null,
            tip: null,
          }
        : {
            ...base,
            sri: result.sri,
            match_pct: result.matchPct,
            sri_pairs: result.sriPairs,
            bedtime: timing(result.bedtime),
            wake: timing(result.wake),
            social_jetlag: result.socialJetlag
              ? {
                  minutes: result.socialJetlag.minutes,
                  weekday_mid: result.socialJetlag.weekdayMid,
                  weekend_mid: result.socialJetlag.weekendMid,
                  weekday_nights: result.socialJetlag.weekdayNights,
                  weekend_nights: result.socialJetlag.weekendNights,
                }
              : null,
            rating: result.rating,
            tip: result.tip,
          };
    return Response.json(body);
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
