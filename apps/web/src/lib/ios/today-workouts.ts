import type { TodayWorkoutRow } from "@/lib/db";

/**
 * The wire shape of one of today's workouts. `/api/ios/strain` and
 * `/api/ios/dashboard` both serialize through `toTodayWorkout` so the iOS
 * client's single `TodayWorkout` decoder can't drift from either route.
 */
export type TodayWorkout = {
  id: string;
  sport: string | null;
  start_time_iso: string | null;
  duration_sec: number | null;
  distance_m: number | null;
  avg_hr: number | null;
  max_hr: number | null;
  strain: number | null;
};

export function toTodayWorkout(w: TodayWorkoutRow): TodayWorkout {
  return {
    id: w.id,
    sport: w.sport,
    // TodayWorkoutRow's `start_time` is sourced from raw JSON. Surface it
    // as an ISO string for the iOS client.
    start_time_iso: w.start_time ?? w.start_utc ?? null,
    duration_sec: w.duration_sec,
    distance_m: w.distance_m,
    avg_hr: w.avg_hr,
    max_hr: w.max_hr,
    strain: w.strain,
  };
}
