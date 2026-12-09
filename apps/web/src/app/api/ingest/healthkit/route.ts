import { requireAuth } from "@/lib/auth";
import { getUserSettings } from "@/lib/db";
import { ingestHealthKitWorkouts } from "@/lib/healthkit/ingest";
import { ingestHealthKitSteps } from "@/lib/healthkit/steps-ingest";
import {
  MAX_DAILY_METRICS_BATCH,
  ingestHealthKitDailyMetrics,
} from "@/lib/healthkit/daily-ingest";

export const dynamic = "force-dynamic";

// Defensive cap — an iOS backfill batches recent workouts, never thousands.
const MAX_BATCH = 500;
const MAX_DAILY_BATCH = 60;

type IngestBody = {
  workouts?: unknown;
  daily?: unknown;
  // Per-day Apple Health recovery/sleep/activity aggregates (Apple Watch as a
  // main device). Optional, so older app builds keep working unchanged.
  daily_metrics?: unknown;
};

export async function POST(req: Request) {
  let user: { id: number };
  try {
    ({ user } = await requireAuth(req));
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }

  let body: IngestBody;
  try {
    body = (await req.json()) as IngestBody;
  } catch {
    return Response.json({ error: "invalid_request" }, { status: 400 });
  }

  const workouts = body.workouts ?? [];
  const daily = body.daily ?? [];
  const dailyMetrics = body.daily_metrics ?? [];

  if (!Array.isArray(workouts)) {
    return Response.json({ error: "workouts_must_be_array" }, { status: 400 });
  }
  if (!Array.isArray(daily)) {
    return Response.json({ error: "daily_must_be_array" }, { status: 400 });
  }
  if (!Array.isArray(dailyMetrics)) {
    return Response.json({ error: "daily_metrics_must_be_array" }, { status: 400 });
  }
  if (workouts.length > MAX_BATCH) {
    return Response.json({ error: "batch_too_large" }, { status: 400 });
  }
  if (daily.length > MAX_DAILY_BATCH) {
    return Response.json({ error: "daily_batch_too_large" }, { status: 400 });
  }

  if (dailyMetrics.length > MAX_DAILY_METRICS_BATCH) {
    return Response.json({ error: "daily_metrics_batch_too_large" }, { status: 400 });
  }

  const tz = getUserSettings(user.id)?.tz ?? "UTC";

  try {
    const workoutsResult = ingestHealthKitWorkouts(workouts, user.id, tz);
    const stepsResult = ingestHealthKitSteps(daily, user.id);
    const dailyMetricsResult = ingestHealthKitDailyMetrics(dailyMetrics, user.id);
    return Response.json({
      ...workoutsResult,
      steps: stepsResult,
      daily_metrics: dailyMetricsResult,
    });
  } catch (err) {
    console.error(
      `[ingest/healthkit] failed: ${
        err instanceof Error ? err.message : String(err)
      }`,
    );
    return Response.json({ error: "ingest_failed" }, { status: 500 });
  }
}
