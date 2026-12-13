import { requireAuth } from "@/lib/auth";
import { getDailyMovementRange, getOverviewSnapshot, getStepsTrend } from "@/lib/db";
import { buildKPITiles, type KPITile } from "@/lib/ios/kpi";
import { parseHistoryWindow } from "@/lib/ios/range";
import { rollingMean } from "@/lib/analytics/trends";

export const dynamic = "force-dynamic";

type TrendPoint = { date: string; raw: number | null; ma7: number | null };
type Today = { date: string; steps: number | null; vs_7d_avg: number | null };
type StepsResponse = {
  account_today: string;
  account_timezone: string;
  range_label: string;
  kpi: KPITile[];
  steps_trend: TrendPoint[];
  today: Today;
};

function mean(values: (number | null)[]): number | null {
  const valid = values.filter((value): value is number => value != null && Number.isFinite(value));
  return valid.length > 0 ? valid.reduce((sum, value) => sum + value, 0) / valid.length : null;
}

export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    const activity = new URL(req.url).searchParams.get("source") === "activity";
    const parsed = parseHistoryWindow(req, user.id, activity ? user.timezone ?? "UTC" : "UTC");
    if (parsed instanceof Response) return parsed;

    const { end, accountToday, window } = parsed;
    const today = window.end;
    // Match the tapped row, including multiple WHOOP cycles on one date.
    // Existing clients and the Today tile use Apple Health.
    const trend = activity
      ? getDailyMovementRange(user.id, window.start, window.end)
      : getStepsTrend(user.id, window.start, window.end, "apple_health");
    const values = trend.map((row) => row.steps);
    const ma7 = rollingMean(values, 7);
    const steps_trend: TrendPoint[] = trend.map((row, index) => ({
      date: row.date,
      raw: values[index],
      ma7: ma7[index],
    }));

    const todaySteps = trend.find((row) => row.date === today)?.steps ?? null;
    const todayComparisonAverage = todaySteps == null ? null : mean(values.slice(-7));
    const body: StepsResponse = {
      account_today: accountToday,
      account_timezone: parsed.zone,
      range_label: window.label,
      kpi: buildKPITiles(
        getOverviewSnapshot(user.id, "apple_health", end ? window : undefined),
        activity ? { latestSteps: trend.at(-1) ?? null, previousSteps: trend.at(-2) ?? null } : undefined,
      ),
      steps_trend,
      today: {
        date: today,
        steps: todaySteps,
        vs_7d_avg: todayComparisonAverage,
      },
    };
    return Response.json(body);
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
