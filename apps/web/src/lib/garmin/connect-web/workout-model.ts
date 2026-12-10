// Structured workout model. Provider-neutral on purpose: the Garmin Connect
// web adapter turns it into workout-service JSON (workout-json.ts), and the
// official Training API adapter can do the same from the same model.
//
// Stored in SI: seconds, meters, metres per second, bpm. The Coach may speak
// in the user's distance unit (km or mi); `parseStructuredWorkout` converts at
// the boundary.

export type DistanceInputUnit = "m" | "km" | "mi";
export type PaceUnit = "km" | "mi";

const METERS_PER_MILE = 1609.344;

export type WorkoutSport = "running" | "cycling";
export type FlatStepKind = "warmup" | "interval" | "recovery" | "rest" | "cooldown";

export type EndCondition =
  | { type: "time"; seconds: number }
  | { type: "distance"; meters: number }
  | { type: "lap_button" };

export type StepTarget =
  | { type: "pace"; min_mps: number; max_mps: number }
  | { type: "hr_range"; min_bpm: number; max_bpm: number }
  | { type: "hr_zone"; zone: 1 | 2 | 3 | 4 | 5 };

export type FlatStep = {
  kind: FlatStepKind;
  end: EndCondition;
  target?: StepTarget;
  note?: string;
};

export type RepeatStep = {
  kind: "repeat";
  iterations: number;
  steps: FlatStep[];
};

export type WorkoutStep = FlatStep | RepeatStep;

export type StructuredWorkout = {
  sport: WorkoutSport;
  description?: string;
  steps: WorkoutStep[];
};

export class WorkoutValidationError extends Error {
  readonly path: string;
  constructor(path: string, message: string) {
    super(`${path}: ${message}`);
    this.name = "WorkoutValidationError";
    this.path = path;
  }
}

export const LIMITS = {
  maxTopSteps: 30,
  maxRepeatChildren: 8,
  minIterations: 2,
  maxIterations: 50,
  minSeconds: 5,
  maxSeconds: 6 * 3600,
  minMeters: 10,
  maxMeters: 100_000,
  /** 16:40 per km down to 2:05 per km. */
  minRunMps: 1.0,
  maxRunMps: 8.0,
  minBpm: 30,
  maxBpm: 230,
  maxNote: 200,
  maxDescription: 500,
} as const;

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function num(v: unknown, path: string): number {
  if (typeof v !== "number" || !Number.isFinite(v)) {
    throw new WorkoutValidationError(path, "must be a finite number");
  }
  return v;
}

function inRange(v: number, min: number, max: number, path: string, what: string): number {
  if (v < min || v > max) {
    throw new WorkoutValidationError(path, `${what} must be between ${min} and ${max}`);
  }
  return v;
}

/** "7:15" -> 435 seconds. Strict: minutes:seconds, seconds 00-59. */
export function parsePaceString(v: unknown, path: string): number {
  if (typeof v !== "string") throw new WorkoutValidationError(path, 'must be a "m:ss" string such as "7:15"');
  const m = /^(\d{1,2}):([0-5]\d)$/.exec(v.trim());
  if (!m) throw new WorkoutValidationError(path, 'must look like "7:15" (minutes:seconds)');
  const total = Number(m[1]) * 60 + Number(m[2]);
  if (total <= 0) throw new WorkoutValidationError(path, "must be above 0:00");
  return total;
}

function secondsPerUnitToMps(secPerUnit: number, unit: PaceUnit): number {
  const meters = unit === "mi" ? METERS_PER_MILE : 1000;
  return meters / secPerUnit;
}

export function toMeters(value: number, unit: DistanceInputUnit): number {
  if (unit === "m") return value;
  if (unit === "km") return value * 1000;
  return value * METERS_PER_MILE;
}

function parseEnd(v: unknown, path: string, defaultUnit: PaceUnit): EndCondition {
  if (!isRecord(v)) throw new WorkoutValidationError(path, "must be an object");
  switch (v.type) {
    case "time": {
      const s = inRange(num(v.seconds, `${path}.seconds`), LIMITS.minSeconds, LIMITS.maxSeconds, `${path}.seconds`, "seconds");
      return { type: "time", seconds: Math.round(s) };
    }
    case "distance": {
      const raw = num(v.distance, `${path}.distance`);
      const unit = v.distance_unit ?? defaultUnit;
      if (unit !== "m" && unit !== "km" && unit !== "mi") {
        throw new WorkoutValidationError(`${path}.distance_unit`, 'must be "m", "km" or "mi"');
      }
      const meters = toMeters(raw, unit);
      inRange(meters, LIMITS.minMeters, LIMITS.maxMeters, `${path}.distance`, "distance (meters after conversion)");
      return { type: "distance", meters: Math.round(meters * 10) / 10 };
    }
    case "lap_button":
      return { type: "lap_button" };
    default:
      throw new WorkoutValidationError(`${path}.type`, 'must be "time", "distance" or "lap_button"');
  }
}

function parseTarget(v: unknown, path: string, sport: WorkoutSport, defaultUnit: PaceUnit): StepTarget | undefined {
  if (v === undefined || v === null) return undefined;
  if (!isRecord(v)) throw new WorkoutValidationError(path, "must be an object");
  switch (v.type) {
    case "none":
      return undefined;
    case "pace": {
      if (sport !== "running") throw new WorkoutValidationError(`${path}.type`, "pace targets are for running only");
      const unit = v.pace_unit ?? defaultUnit;
      if (unit !== "km" && unit !== "mi") throw new WorkoutValidationError(`${path}.pace_unit`, 'must be "km" or "mi"');
      const fast = parsePaceString(v.pace_fast, `${path}.pace_fast`);
      const slow = parsePaceString(v.pace_slow, `${path}.pace_slow`);
      if (fast > slow) {
        throw new WorkoutValidationError(path, "pace_fast must be a quicker (smaller) time than pace_slow");
      }
      const maxMps = secondsPerUnitToMps(fast, unit);
      const minMps = secondsPerUnitToMps(slow, unit);
      inRange(minMps, LIMITS.minRunMps, LIMITS.maxRunMps, `${path}.pace_slow`, "pace (m/s after conversion)");
      inRange(maxMps, LIMITS.minRunMps, LIMITS.maxRunMps, `${path}.pace_fast`, "pace (m/s after conversion)");
      return {
        type: "pace",
        min_mps: Math.round(minMps * 10_000) / 10_000,
        max_mps: Math.round(maxMps * 10_000) / 10_000,
      };
    }
    case "hr_range": {
      const lo = Math.round(inRange(num(v.hr_min, `${path}.hr_min`), LIMITS.minBpm, LIMITS.maxBpm, `${path}.hr_min`, "bpm"));
      const hi = Math.round(inRange(num(v.hr_max, `${path}.hr_max`), LIMITS.minBpm, LIMITS.maxBpm, `${path}.hr_max`, "bpm"));
      if (lo >= hi) throw new WorkoutValidationError(path, "hr_min must be below hr_max");
      return { type: "hr_range", min_bpm: lo, max_bpm: hi };
    }
    case "hr_zone": {
      const z = num(v.zone, `${path}.zone`);
      if (!Number.isInteger(z) || z < 1 || z > 5) throw new WorkoutValidationError(`${path}.zone`, "must be 1 to 5");
      return { type: "hr_zone", zone: z as 1 | 2 | 3 | 4 | 5 };
    }
    default:
      throw new WorkoutValidationError(`${path}.type`, 'must be "none", "pace", "hr_range" or "hr_zone"');
  }
}

const FLAT_KINDS: readonly string[] = ["warmup", "interval", "recovery", "rest", "cooldown"];

function parseNote(v: unknown, path: string): string | undefined {
  if (v === undefined || v === null) return undefined;
  if (typeof v !== "string") throw new WorkoutValidationError(path, "must be a string");
  const t = v.trim();
  if (!t) return undefined;
  if (t.length > LIMITS.maxNote) throw new WorkoutValidationError(path, `must be at most ${LIMITS.maxNote} characters`);
  return t;
}

function parseFlatStep(v: unknown, path: string, sport: WorkoutSport, unit: PaceUnit): FlatStep {
  if (!isRecord(v)) throw new WorkoutValidationError(path, "must be an object");
  if (typeof v.kind !== "string" || !FLAT_KINDS.includes(v.kind)) {
    throw new WorkoutValidationError(`${path}.kind`, `must be one of ${FLAT_KINDS.join(", ")}${v.kind === "repeat" ? " (repeat blocks cannot be nested)" : ""}`);
  }
  const end = parseEnd(v.end, `${path}.end`, unit);
  const target = parseTarget(v.target, `${path}.target`, sport, unit);
  const note = parseNote(v.note, `${path}.note`);
  return {
    kind: v.kind as FlatStepKind,
    end,
    ...(target ? { target } : {}),
    ...(note ? { note } : {}),
  };
}

/**
 * Validate and normalise untrusted input (a Coach tool call) into a
 * StructuredWorkout in SI units. Strict: unknown shapes throw
 * `WorkoutValidationError` naming the path, so the model can correct itself.
 * `defaultUnit` is the user's distance preference, used when a step leaves the
 * unit out.
 */
export function parseStructuredWorkout(input: unknown, defaultUnit: PaceUnit = "km", path = "workout"): StructuredWorkout {
  if (!isRecord(input)) throw new WorkoutValidationError(path, "must be an object");
  const sport = input.sport;
  if (sport !== "running" && sport !== "cycling") {
    throw new WorkoutValidationError(`${path}.sport`, 'must be "running" or "cycling"');
  }
  if (!Array.isArray(input.steps) || input.steps.length === 0) {
    throw new WorkoutValidationError(`${path}.steps`, "must be a non-empty array");
  }
  if (input.steps.length > LIMITS.maxTopSteps) {
    throw new WorkoutValidationError(`${path}.steps`, `at most ${LIMITS.maxTopSteps} steps`);
  }
  const steps: WorkoutStep[] = input.steps.map((raw, i) => {
    const p = `${path}.steps[${i}]`;
    if (isRecord(raw) && raw.kind === "repeat") {
      const iterations = num(raw.iterations, `${p}.iterations`);
      if (!Number.isInteger(iterations) || iterations < LIMITS.minIterations || iterations > LIMITS.maxIterations) {
        throw new WorkoutValidationError(`${p}.iterations`, `must be a whole number from ${LIMITS.minIterations} to ${LIMITS.maxIterations}`);
      }
      if (!Array.isArray(raw.steps) || raw.steps.length === 0) {
        throw new WorkoutValidationError(`${p}.steps`, "must be a non-empty array");
      }
      if (raw.steps.length > LIMITS.maxRepeatChildren) {
        throw new WorkoutValidationError(`${p}.steps`, `at most ${LIMITS.maxRepeatChildren} steps per repeat`);
      }
      return {
        kind: "repeat" as const,
        iterations,
        steps: raw.steps.map((c, j) => parseFlatStep(c, `${p}.steps[${j}]`, sport, defaultUnit)),
      };
    }
    return parseFlatStep(raw, p, sport, defaultUnit);
  });
  const description = parseNote(input.description, `${path}.description`);
  if (description && description.length > LIMITS.maxDescription) {
    throw new WorkoutValidationError(`${path}.description`, `at most ${LIMITS.maxDescription} characters`);
  }
  return { sport, ...(description ? { description } : {}), steps };
}

/** Best-effort total duration in seconds, or null when a step has no usable end (lap button, or distance without a pace). */
export function estimateDurationSeconds(workout: StructuredWorkout): number | null {
  let total = 0;
  const one = (s: FlatStep): number | null => {
    if (s.end.type === "time") return s.end.seconds;
    if (s.end.type === "distance" && s.target?.type === "pace") {
      const mid = (s.target.min_mps + s.target.max_mps) / 2;
      return s.end.meters / mid;
    }
    return null;
  };
  for (const s of workout.steps) {
    if (s.kind === "repeat") {
      let inner = 0;
      for (const c of s.steps) {
        const d = one(c);
        if (d == null) return null;
        inner += d;
      }
      total += inner * s.iterations;
    } else {
      const d = one(s);
      if (d == null) return null;
      total += d;
    }
  }
  return Math.round(total);
}
