import type { ActivityResponse } from "@/app/api/ios/activity/contract";
import type { DistanceUnit } from "@/lib/coach/distance-unit";
import type { Sample } from "@/lib/coach-ds/landform-shape";
import type { WorkoutDetailResponse } from "@/lib/ios/workout-detail";
import {
  addDaysKey,
  climbText,
  distanceIn,
  distanceText,
  duration,
  durationFigure,
  isDayKey,
  mondayOf,
  monthDay,
  paceFromSecPerKm,
  paceFromTime,
  paceLabel,
  paceText,
  round,
  sportKind,
  sportName,
  unitMeters,
  weekdayLong,
  weekdayMonthDay,
  weekRange,
} from "./format";
import {
  beadsFor,
  decimate,
  fastestSplit,
  heartRateAt,
  makeProfile,
  makeSplits,
  routePoints,
  segmentsFor,
  splitEdges,
  zoneOf,
  type RouteBead,
  type RoutePoint,
  type RouteSegment,
  type RunProfile,
  type Split,
} from "./run-geometry";

/**
 * Everything the run page says, as plain values: built from the workout detail
 * (the same payload `GET /api/ios/workouts/[id]` returns), the user's records
 * and unit. A port of `RunDetailBuilder` in apps/ios/Sources/Activity/RunDetailModel.swift.
 * Pure, so the sentences and the Whoop-versus-Garmin note are tested.
 */

export type RunHero = {
  figure: string;
  unit: string | null;
  /** The semibold clause: "In 1 h 28 min." */
  lead: string;
  rest: string | null;
  /** The quiet line: "Sunday at 9:40 in the morning." */
  quiet: string | null;
};

export type RunRow = {
  id: string;
  figure: string;
  unit: string | null;
  label: string;
  note: string | null;
};

export type ZoneRow = { zone: number; minutes: number; label: string };

/** A sport's weekly totals, oldest first: distance for runs, minutes otherwise. */
export type WeekGround = {
  samples: Sample[];
  days: number;
  /** This session's week, when it is inside the window. */
  markUnit: number | null;
  isRun: boolean;
  startLabel: string;
  endLabel: string;
  partialLast: boolean;
  /** What a pointer reads, week by week. */
  readings: { unit: number; figure: string; unitText: string | null; title: string }[];
};

export type RunDetailModel = {
  /** "Run", "Walk", or the sport's name. */
  title: string;
  /** "Sunday, December 6". */
  dateLine: string;
  hero: RunHero;
  rows: RunRow[];
  zones: ZoneRow[];
  /** The question Coach opens with. */
  coachPrompt: string;
  askCoachTitle: string;
  route: RoutePoint[];
  segments: RouteSegment[];
  beads: RouteBead[];
  profile: RunProfile;
  maxHr: number | null;
  averageHr: number | null;
  averageHrLabel: string | null;
  climbLabel: string | null;
  splits: Split[];
  splitPaceLabels: string[];
  paceUnit: string;
  /** Where each full split ends along the run (0 to 1). */
  splitEdges: number[];
  weekGround: WeekGround | null;
  hasRoute: boolean;
  hasHeartRate: boolean;
};

export type RunContext = {
  unit: DistanceUnit;
  /** Records from the Activity log. */
  records: ActivityResponse["records"] | null;
  /** The user's local today, for "last week" and "this week". */
  today: string | null;
  /** The weeks the log has loaded, newest first, and its 12-week running series. */
  weeks: ActivityResponse["weeks"];
  runDistanceByWeek: ActivityResponse["run_distance_by_week"];
  /** Whoop's strain for the whole day, when known. */
  dayStrain: number | null;
};

/** Whoop and Garmin disagree on a heart rate when they differ by this many bpm. */
export const DISAGREEMENT = 3;

const positive = (v: number | null | undefined): number | null => (v != null && v > 0 ? v : null);

export function buildRunDetail(workout: WorkoutDetailResponse, context: RunContext): RunDetailModel {
  const { unit } = context;
  const garmin = workout.garmin;
  const kind = sportKind(workout.sport);
  const day = isDayKey(workout.date) ? workout.date : null;

  const meters = positive(garmin?.distance_m) ?? positive(workout.distance_m);
  const timer = garmin?.extras?.moving_duration_s ?? garmin?.extras?.elapsed_duration_s ?? workout.duration_sec;

  // Heart rate, both sources.
  const hr = heartRate(positive(garmin?.avg_hr), workout.avg_hr);

  // Series, zones, splits.
  const profile = makeProfile(garmin?.series, workout.hr_series);
  const maxHr = zoneMaxHr(workout);
  const splits = makeSplits(garmin?.laps, garmin?.series, unitMeters(unit));
  const points = decimate(routePoints(garmin?.route?.points ?? []), 700);
  const segments =
    points.length >= 2 && maxHr != null
      ? segmentsFor(points, (x) => zoneOf(heartRateAt(profile, x) ?? 0, maxHr))
      : [];
  const beads = meters != null ? beadsFor(points, meters, unitMeters(unit)) : [];

  // Rows.
  const rows: RunRow[] = [];
  const avgPace = (() => {
    const sec = garmin?.avg_pace_sec_per_km;
    if (sec != null && sec > 0) return paceFromSecPerKm(sec, unit);
    if (meters != null && timer != null) return paceFromTime(timer, meters, unit);
    return null;
  })();
  if (avgPace != null && meters != null && (kind !== "other" || garmin)) {
    rows.push({
      id: "pace",
      figure: paceText(avgPace),
      // "/mi" is too wide for the figure column, so the unit is in the label.
      unit: null,
      label: `Average pace per ${unit === "mi" ? "mile" : "km"}`,
      note: fastestNote(splits, unit),
    });
  }
  if (hr) {
    rows.push({
      id: "hr",
      figure: String(round(hr.value)),
      unit: "bpm",
      label: "Average heart rate",
      note: hr.note,
    });
  }
  if (workout.strain != null) {
    rows.push({
      id: "strain",
      figure: workout.strain.toFixed(1),
      unit: null,
      label: "Strain",
      // A day cannot be easier than one of its sessions: a lower day strain is another cycle's (or a stale read), so it is not quoted.
      note: context.dayStrain != null && context.dayStrain >= workout.strain ? strainDayNote(context.dayStrain) : "Whoop",
    });
  }
  // A session with no route has no plate to carry the page, so it gets one more
  // real figure when there is one: the energy Whoop counted.
  if (points.length < 2) {
    const energy = energyRow(workout.kilojoule);
    if (energy) rows.push(energy);
  }

  const name = sportName(workout.sport);
  const heroModel = heroText(workout, name, meters, timer, day, context);
  const climb = positive(garmin?.elevation_gain_m);
  const title = kind === "other" ? name : kind === "run" ? "Run" : "Walk";
  const dateLine = day ? weekdayMonthDay(day) : workout.date;
  const hasHeartRate = profile.heartRate.length >= 2 && maxHr != null;

  return {
    title,
    dateLine,
    hero: heroModel,
    rows,
    zones: zoneRows(workout),
    coachPrompt: `Tell me about my ${name.toLowerCase()} on ${dateLine}. How did it go, and what should I take from it?`,
    askCoachTitle: kind === "run" ? "Ask Coach about this run" : "Ask Coach about this session",
    route: points,
    segments,
    beads,
    profile,
    maxHr,
    averageHr: hr?.value ?? null,
    averageHrLabel: hr ? `Average ${round(hr.value)} bpm, ${hr.source}` : null,
    climbLabel: climb != null ? `Climbed ${climbText(climb, unit)}` : null,
    splits,
    splitPaceLabels: splits.map((s) => paceText(s.seconds)),
    paceUnit: paceLabel(unit),
    splitEdges: splitEdges(splits.length, meters, unitMeters(unit)),
    weekGround: profile.heartRate.length >= 2 ? null : weekGround(workout.sport ?? "", day, context),
    hasRoute: points.length >= 2,
    hasHeartRate,
  };
}

// ---------- Week ground ----------

/** The sport's last 12 weeks (this one included), or null when the log has not loaded them or the sport has nothing in them. */
export function weekGround(rawSport: string, day: string | null, context: RunContext): WeekGround | null {
  const { today, unit } = context;
  if (!today) return null;
  const kind = sportKind(rawSport);
  const thisWeek = mondayOf(today);
  const starts = Array.from({ length: 12 }, (_, i) => addDaysKey(thisWeek, -7 * (11 - i)));
  let values: number[];
  if (kind === "run") {
    // The server's series is the one source of weekly distance.
    const byStart = new Map(context.runDistanceByWeek.map((w) => [w.start, w.distance_m]));
    if (byStart.size === 0) return null;
    values = starts.map((s) => byStart.get(s) ?? 0);
  } else {
    if (context.weeks.length === 0) return null;
    const name = sportName(rawSport);
    const byStart = new Map(
      context.weeks.map((week) => [
        week.start,
        week.sessions
          .filter((s) => sportKind(s.sport) === kind && (kind !== "other" || sportName(s.sport) === name))
          .reduce((sum, s) => sum + s.duration_sec, 0) / 60,
      ]),
    );
    values = starts.map((s) => byStart.get(s) ?? 0);
  }
  if (!values.some((v) => v > 0)) return null;
  const mark = day ? starts.indexOf(mondayOf(day)) : -1;
  return {
    samples: values.map((value, i) => ({ day: i, value })),
    days: starts.length,
    markUnit: mark >= 0 ? mark : null,
    isRun: kind === "run",
    startLabel: monthDay(starts[0]),
    endLabel: "This week",
    partialLast: true,
    readings: values.map((value, i) => ({
      unit: i,
      figure: kind === "run" ? distanceText(value, unit, 1) : String(round(value)),
      unitText: kind === "run" ? unit : "min",
      title: weekRange(starts[i], addDaysKey(starts[i], 6), true),
    })),
  };
}

// ---------- Heart rate ----------

export type HeartRate = {
  value: number;
  /** "Garmin", "Whoop". */
  source: "Garmin" | "Whoop";
  note: string;
};

/**
 * The figure is Garmin's when there is one (it is the watch on the wrist for
 * the run). The note names both sources when they disagree.
 */
export function heartRate(garmin: number | null, whoop: number | null): HeartRate | null {
  if (garmin != null && whoop != null) {
    if (Math.abs(garmin - whoop) >= DISAGREEMENT) {
      return { value: garmin, source: "Garmin", note: `Whoop read ${round(whoop)}` };
    }
    return { value: garmin, source: "Garmin", note: "Garmin and Whoop agree" };
  }
  if (garmin != null) return { value: garmin, source: "Garmin", note: "Garmin" };
  if (whoop != null) return { value: whoop, source: "Whoop", note: "Whoop" };
  return null;
}

/** The highest heart rate the zones are measured against: the profile's max, else the highest the workout reached. */
export function zoneMaxHr(workout: WorkoutDetailResponse): number | null {
  const profileMax = workout.profile?.max_hr;
  if (profileMax != null && profileMax > 0) return profileMax;
  const seen = [workout.garmin?.max_hr, workout.max_hr].filter((v): v is number => v != null && v > 0);
  return seen.length > 0 ? Math.max(...seen) : null;
}

// ---------- Zones ----------

/** Garmin's own zone minutes are real only when some zone has time in it. */
export function hasZoneSeconds(seconds: readonly number[] | undefined): seconds is readonly number[] {
  return !!seconds && seconds.length >= 5 && seconds.some((s) => s > 0);
}

/** Minutes in each zone, highest first, hiding zones with none. Garmin's own minutes when the run has them, otherwise Whoop's. */
export function zoneRows(workout: WorkoutDetailResponse): ZoneRow[] {
  let seconds: number[];
  const g = workout.garmin?.hr_zone_seconds;
  if (hasZoneSeconds(g)) seconds = g.slice(0, 5);
  else if (workout.zones) {
    const z = workout.zones;
    seconds = [z.z1_ms, z.z2_ms, z.z3_ms, z.z4_ms, z.z5_ms].map((ms) => ms / 1000);
  } else return [];
  const rows: ZoneRow[] = [];
  for (let i = seconds.length - 1; i >= 0; i--) {
    const minutes = round(Math.max(0, seconds[i]) / 60);
    if (minutes > 0) rows.push({ zone: i + 1, minutes, label: `Zone ${i + 1}` });
  }
  return rows;
}

// ---------- Words ----------

/** "Whoop, on a 17.6 day"; "an" before a figure read with a vowel sound ("an 8.2", "an 11.0", "an 18.4"). */
export function strainDayNote(strain: number): string {
  const figure = strain.toFixed(1);
  const vowel = figure.startsWith("8") || figure.startsWith("11.") || figure.startsWith("18.");
  return `Whoop, on ${vowel ? "an" : "a"} ${figure} day`;
}

/** 2,400 kJ is 574 kcal: Whoop's energy for the session, null when it has none. */
export function energyRow(kilojoule: number | null): RunRow | null {
  if (kilojoule == null || !(kilojoule > 0)) return null;
  const kcal = round(kilojoule / 4.184);
  return { id: "energy", figure: kcal.toLocaleString("en-US"), unit: "kcal", label: "Energy", note: "Whoop" };
}

export function fastestNote(splits: readonly Split[], unit: DistanceUnit): string | null {
  const best = fastestSplit(splits);
  if (splits.length < 2 || !best) return null;
  return `Fastest ${unit === "mi" ? "mile" : "km"} ${paceText(best.seconds)}`;
}

export function heroText(
  workout: WorkoutDetailResponse,
  sport: string,
  meters: number | null,
  timer: number | null,
  day: string | null,
  context: RunContext,
): RunHero {
  const { unit, records, today } = context;
  const quiet = timeOfDayPhrase(workout.start_local, day);
  const time = timer != null ? duration(timer) : null;

  if (meters == null) {
    const { figure, unit: timeUnit } = durationFigure(timer ?? 0);
    return {
      figure,
      unit: timeUnit,
      lead: time ? `${time} of ${sport.toLowerCase()}.` : `${sport}.`,
      rest: null,
      quiet,
    };
  }
  const figure = distanceText(meters, unit);

  // The longest run yet.
  const longest = records?.longest_run;
  if (longest && longest.workout_id === workout.id) {
    let rest: string | null = null;
    if (longest.previous_best_m != null && meters > longest.previous_best_m) {
      const extra = distanceIn(meters - longest.previous_best_m, unit).toFixed(1);
      rest = `${extra} ${unit} farther than your previous longest${time ? `, in ${time}.` : "."}`;
    } else if (time) {
      rest = `In ${time}.`;
    }
    return { figure, unit, lead: "Your longest run yet.", rest, quiet };
  }

  let rest: string | null = null;
  const record = records?.biggest_run_week;
  if (day && today && record && record.start === mondayOf(day)) {
    rest = `It made ${whenPhrase(record.start, today)} your biggest running week this year.`;
  }
  return { figure, unit, lead: time ? `In ${time}.` : `${sport}.`, rest, quiet };
}

function whenPhrase(weekStart: string, today: string): string {
  const current = mondayOf(today);
  if (weekStart === current) return "this week";
  if (weekStart === addDaysKey(current, -7)) return "last week";
  return `the week of ${monthDay(weekStart)}`;
}

/** "Sunday at 9:40 in the morning." from the workout's local start. */
export function timeOfDayPhrase(startLocal: string | null | undefined, day: string | null): string | null {
  if (!startLocal || !day) return null;
  const time = startLocal.split(/[T ]/)[1] ?? startLocal;
  const [hh, mm] = time.split(":");
  const h = Number(hh);
  const m = Number(mm);
  if (!Number.isInteger(h) || !Number.isInteger(m) || h < 0 || h > 23) return null;
  const hour12 = h % 12 === 0 ? 12 : h % 12;
  const period = h >= 5 && h < 12 ? "in the morning" : h >= 12 && h < 17 ? "in the afternoon" : h >= 17 && h < 21 ? "in the evening" : "at night";
  return `${weekdayLong(day)} at ${hour12}:${String(m).padStart(2, "0")} ${period}.`;
}
