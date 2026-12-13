import { requireAuth } from "@/lib/auth";
import {
  getOverviewSnapshot,
  getStrainRange,
  getTodayStrainAggregate,
  getTodayWorkouts,
} from "@/lib/db";
import { buildKPITiles, type KPITile } from "@/lib/ios/kpi";
import { parseHistoryWindow } from "@/lib/ios/range";
import { rollingMean } from "@/lib/analytics/trends";
import { kJToKcal } from "@/lib/format";
import { toTodayWorkout, type TodayWorkout } from "@/lib/ios/today-workouts";

export const dynamic = "force-dynamic";

type TrendPoint = { date: string; raw: number | null; ma7: number | null };

type StrainResponse = {
  account_today: string;
  account_timezone: string;
  range_label: string;
  kpi: KPITile[];
  today: {
    date: string;
    total_kilojoule: number | null;
    total_kcal: number | null;
    avg_hr: number | null;
    max_hr: number | null;
    workout_count: number;
    workouts: TodayWorkout[];
  };
  strain_trend: TrendPoint[];
  avg_hr_trend: TrendPoint[];
};

export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    const parsed = parseHistoryWindow(req, user.id);
    if (parsed instanceof Response) return parsed;

    const { end, accountToday, window } = parsed;
    const today = window.end;
    const trend = getStrainRange(user.id, window.start, window.end);
    const overview = getOverviewSnapshot(user.id, "apple_health", end ? window : undefined);
    const todayAgg = getTodayStrainAggregate(user.id, today);
    const todayWorkouts = getTodayWorkouts(user.id, today);

    const strainSeries = trend.map((r) => r.strain);
    const strainMa7 = rollingMean(strainSeries, 7);
    const strain_trend: TrendPoint[] = trend.map((r, i) => ({
      date: r.date,
      raw: strainSeries[i],
      ma7: strainMa7[i],
    }));

    const hrSeries = trend.map((r) => r.avg_hr);
    const hrMa7 = rollingMean(hrSeries, 7);
    const avg_hr_trend: TrendPoint[] = trend.map((r, i) => ({
      date: r.date,
      raw: hrSeries[i],
      ma7: hrMa7[i],
    }));

    const workouts: TodayWorkout[] = todayWorkouts.map(toTodayWorkout);

    const body: StrainResponse = {
      account_today: accountToday,
      account_timezone: parsed.zone,
      range_label: window.label,
      kpi: buildKPITiles(overview),
      today: {
        date: today,
        total_kilojoule: todayAgg.total_kilojoule,
        total_kcal: kJToKcal(todayAgg.total_kilojoule),
        avg_hr: todayAgg.avg_hr,
        max_hr: todayAgg.max_hr,
        workout_count: todayAgg.workout_count,
        workouts,
      },
      strain_trend,
      avg_hr_trend,
    };
    return Response.json(body);
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
