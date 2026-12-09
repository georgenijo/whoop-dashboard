import type { WorkoutSource } from "@/lib/workout-sources";

/**
 * Wire contract of `GET /api/ios/activity?weeks=6&before=YYYY-MM-DD`: the
 * Activity tab's training log, one calendar week (Monday to Sunday, in the
 * user's timezone) per entry. snake_case like every other iOS route; the iOS
 * client decodes this type one-to-one.
 *
 * - `weeks`: 1..26, default 6. A larger value is clamped to 26.
 * - `before`: only weeks that START strictly before this date are returned.
 *   Pass the previous page's `next_before` to page further back.
 */
export type ActivitySession = {
  /** `workouts.id`. */
  id: string;
  /** User-local calendar date of the session start. */
  date: string;
  /** UTC ISO start time. Null only for a row that carries no timestamp. */
  start: string | null;
  sport: string;
  duration_sec: number;
  /** Meters; null when the session has none. */
  distance_m: number | null;
  strain: number | null;
  avg_hr: number | null;
  /** Data origins, same classification as /api/ios/workouts `sources`. */
  sources: WorkoutSource[];
  /** A linked Garmin activity has stream route points. */
  has_route: boolean;
};

export type ActivityWeek = {
  /** Monday, `YYYY-MM-DD`. */
  start: string;
  /** Sunday, `YYYY-MM-DD`. */
  end: string;
  is_current: boolean;
  /** Newest first. */
  sessions: ActivitySession[];
  totals: {
    sessions: number;
    duration_sec: number;
    run_distance_m: number;
  };
  /** Mean SCORED recovery over the week's days up to today; null with none. */
  recovery_avg: number | null;
  /** Mean non-nap sleep hours over the week's days up to today; null with none. */
  sleep_avg_hours: number | null;
  /**
   * Everyday walking: one entry per day with a step count, oldest first.
   * `distance_m` is Apple Health's walking + running distance (null without it).
   */
  steps: { date: string; steps: number; distance_m: number | null }[];
};

export type ActivityResponse = {
  /** User-local today. */
  today: string;
  week_start_day: "monday";
  /** Newest first. */
  weeks: ActivityWeek[];
  /** The 12 weeks ending with the newest returned week, oldest first. */
  run_distance_by_week: { start: string; distance_m: number }[];
  /** Mean daily steps for the same 12 weeks, oldest first; null for a week with no step data. */
  steps_by_week: { start: string; avg_steps: number | null }[];
  records: {
    /** Longest single run on record. */
    longest_run: {
      workout_id: string;
      date: string;
      distance_m: number;
      /** Longest run before this one; null when it is the first run. */
      previous_best_m: number | null;
    } | null;
    /** Biggest running week within the current calendar year. */
    biggest_run_week: {
      start: string;
      distance_m: number;
      /** Biggest earlier week of the same year; null when there is none. */
      previous_best_m: number | null;
    } | null;
  };
  /** The current calendar year, in the user's timezone. */
  year: {
    year: number;
    sessions: number;
    duration_sec: number;
    run_distance_m: number;
    /** Most sessions first. */
    sports: { sport: string; sessions: number }[];
    previous_year_sessions: number;
  };
  /** Pass as `?before=` for the next page back; null when history is exhausted. */
  next_before: string | null;
};
