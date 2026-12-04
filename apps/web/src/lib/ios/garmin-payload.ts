import type { GarminRunMetrics } from "@/lib/db/garmin";
import type { GarminRunExtras } from "@/lib/garmin/run-metrics";
import type {
  GarminLap,
  GarminRoute,
  GarminSeries,
  GarminSessionEffort,
  GarminStreams,
} from "@/lib/garmin/streams";

// The optional `garmin` object on GET /api/ios/workouts/[id]. Pure shaping of
// what `lib/db/garmin.ts` already reads; the route decides whether to call it
// (GARMIN=1 and a linked activity). Every key but `activity_id` and `extras` is
// omitted when absent, so the app decodes it with optionals and an older build
// that never asks for it is unaffected.
//
// Privacy: `route` is the athlete's own GPS track, returned only to their own
// authenticated app (the same data the signed-in workout page renders). It must
// never be logged, shared, or placed on a public surface.

export type IosGarminPayload = {
  activity_id: string;
  type_key?: string;
  distance_m?: number;
  avg_hr?: number;
  max_hr?: number;
  /** Seconds per km. */
  avg_pace_sec_per_km?: number;
  avg_cadence_spm?: number;
  elevation_gain_m?: number;
  /** Seconds in Garmin HR zones 1..5. */
  hr_zone_seconds?: number[];
  extras: GarminRunExtras;
  series?: GarminSeries;
  route?: GarminRoute;
  laps?: GarminLap[];
  session?: GarminSessionEffort;
};

function num(v: number | null | undefined): number | undefined {
  return v != null && Number.isFinite(v) ? v : undefined;
}

export function buildIosGarminPayload(
  metrics: GarminRunMetrics,
  streams: GarminStreams | null,
): IosGarminPayload {
  const out: IosGarminPayload = {
    activity_id: metrics.activity_id,
    extras: metrics.extras,
  };
  if (metrics.type_key) out.type_key = metrics.type_key;
  const scalars = {
    distance_m: num(metrics.distance_m),
    avg_hr: num(metrics.avg_hr),
    max_hr: num(metrics.max_hr),
    avg_pace_sec_per_km: num(metrics.avg_pace_sec_per_km),
    avg_cadence_spm: num(metrics.avg_cadence_spm),
    elevation_gain_m: num(metrics.elevation_gain_m),
  };
  for (const [k, v] of Object.entries(scalars)) {
    if (v !== undefined) (out as Record<string, unknown>)[k] = v;
  }
  if (metrics.hr_zone_seconds && metrics.hr_zone_seconds.length >= 5) {
    out.hr_zone_seconds = metrics.hr_zone_seconds.slice(0, 5);
  }
  if (streams) {
    if (streams.series) out.series = streams.series;
    if (streams.route) out.route = streams.route;
    if (streams.laps.length > 0) out.laps = streams.laps;
    if (streams.session) out.session = streams.session;
  }
  return out;
}
