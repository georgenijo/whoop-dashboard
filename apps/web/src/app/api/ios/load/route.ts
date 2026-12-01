import { requireAuth } from "@/lib/auth";
import {
  ACUTE_DAYS,
  CHRONIC_DAYS,
  LOAD_ZONES,
  type LoadPoint,
} from "@/lib/analytics/acwr";
import { isTrainingLoadEnabled } from "@/lib/training-load-flag";
import { loadSummaryForUser } from "@/lib/training-load-summary";

export const dynamic = "force-dynamic";

type IosLoadPoint = {
  date: string;
  acute: number | null;
  chronic: number | null;
  ratio: number | null;
  zone: string | null;
  status: string;
  acute_days: number;
  chronic_days: number;
};

function point(p: LoadPoint): IosLoadPoint {
  return {
    date: p.date,
    acute: p.acute,
    chronic: p.chronic,
    ratio: p.ratio,
    zone: p.zone,
    status: p.status,
    acute_days: p.acuteDays,
    chronic_days: p.chronicDays,
  };
}

/**
 * iOS twin of the `/load` page: the same `buildLoadSummary` model, snake_cased.
 * Flag off = 404 before auth or any DB read, exactly like the web page; the
 * iOS client treats that 404 as "feature off" and hides its entry point.
 */
export async function GET(req: Request) {
  if (!isTrainingLoadEnabled()) {
    return Response.json({ error: "not found" }, { status: 404 });
  }
  try {
    const { user } = await requireAuth(req);
    const s = loadSummaryForUser(user.id);
    return Response.json({
      today: s.today,
      acute_window_days: ACUTE_DAYS,
      chronic_window_days: CHRONIC_DAYS,
      current: point(s.current),
      series: s.series.map(point),
      history_days: s.historyDays,
      baseline_days_remaining: s.baselineDaysRemaining,
      projection: {
        date: s.projection.date,
        rest: point(s.projection.rest),
        hard: point(s.projection.hard),
        rest_strain: s.projection.restStrain,
        hard_strain: s.projection.hardStrain,
      },
      suggestion: s.suggestion,
      // Thresholds ship with the payload so the chart bands never drift from
      // the server classifier. `max: null` is the open-ended top zone.
      zones: LOAD_ZONES.map((z) => ({
        zone: z.zone,
        label: z.label,
        min: z.min,
        max: Number.isFinite(z.max) ? z.max : null,
      })),
    });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
