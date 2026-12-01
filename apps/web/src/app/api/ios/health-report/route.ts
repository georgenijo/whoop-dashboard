import { requireAuth } from "@/lib/auth";
import {
  getRecoveryRange,
  getSleepRange,
  getStrainRange,
  getWorkoutRowsRange,
} from "@/lib/db";
import { localToday } from "@/lib/date";
import {
  REPORT_DAY_OPTIONS,
  computeHealthReport,
  parseReportDays,
  reportWindow,
  type NotableDay,
  type Stat,
} from "@/lib/analytics/healthReport";
import { isHealthReportEnabled } from "@/lib/health-report-flag";

export const dynamic = "force-dynamic";

type NotableOut = { date: string; value: number } | null;

type StatOut = {
  avg: number;
  min: number;
  max: number;
  min_date: string;
  max_date: string;
  n: number;
};

export type IosHealthReportResponse = {
  days: number;
  day_options: number[];
  start: string;
  end: string;
  coverage: {
    days: number;
    recovery_days: number;
    sleep_nights: number;
    strain_days: number;
  };
  metrics: {
    key: string;
    label: string;
    unit: string;
    decimals: number;
    stat: StatOut | null;
  }[];
  skin_temp_max_deviation: NotableOut;
  workouts: { count: number; total_sec: number };
  notable: {
    best_recovery: NotableOut;
    worst_recovery: NotableOut;
    longest_sleep: NotableOut;
  };
  empty: boolean;
};

function stat(s: Stat | null): StatOut | null {
  if (!s) return null;
  return { avg: s.avg, min: s.min, max: s.max, min_date: s.minDate, max_date: s.maxDate, n: s.n };
}

function notable(d: NotableDay | null): NotableOut {
  return d ? { date: d.date, value: d.value } : null;
}

/**
 * iOS twin of the web /report page (HEALTH_REPORT=1). Same flag, same
 * `?days=` allowlist (7/30/90, anything else falls back to 30), same
 * user-scoped readers and the same `computeHealthReport` math; only the
 * envelope is snake_case JSON instead of HTML.
 */
export async function GET(req: Request) {
  // Gate first: with the flag off this route does no auth or DB work at all,
  // matching the web page's notFound() before requireAuthOrSignin.
  if (!isHealthReportEnabled()) {
    return Response.json({ error: "not_found" }, { status: 404 });
  }
  try {
    const { user } = await requireAuth(req);
    const raw = new URL(req.url).searchParams.getAll("days");
    const days = parseReportDays(raw.length === 1 ? raw[0] : raw.length === 0 ? undefined : raw);
    const today = localToday();
    const { start, end } = reportWindow(today, days);

    const report = computeHealthReport({
      today,
      days,
      recovery: getRecoveryRange(user.id, start, end),
      sleep: getSleepRange(user.id, start, end),
      cycles: getStrainRange(user.id, start, end),
      workouts: getWorkoutRowsRange(user.id, start, end),
    });

    const out: IosHealthReportResponse = {
      days: report.days,
      day_options: [...REPORT_DAY_OPTIONS],
      start: report.start,
      end: report.end,
      coverage: {
        days: report.coverage.days,
        recovery_days: report.coverage.recoveryDays,
        sleep_nights: report.coverage.sleepNights,
        strain_days: report.coverage.strainDays,
      },
      metrics: report.metrics.map((m) => ({
        key: m.key,
        label: m.label,
        unit: m.unit,
        decimals: m.decimals,
        stat: stat(m.stat),
      })),
      skin_temp_max_deviation: notable(report.skinTempMaxDeviation),
      workouts: { count: report.workouts.count, total_sec: report.workouts.totalSec },
      notable: {
        best_recovery: notable(report.notable.bestRecovery),
        worst_recovery: notable(report.notable.worstRecovery),
        longest_sleep: notable(report.notable.longestSleep),
      },
      empty: report.empty,
    };
    return Response.json(out);
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
