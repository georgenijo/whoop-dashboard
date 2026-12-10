import "server-only";
import { getUserSettings } from "@/lib/db";
import { garminConnectWebAdapter, parseStructuredWorkout, WorkoutValidationError } from "@/lib/garmin/connect-web";
import {
  DELIVERY_NOTE,
  listScheduledWorkouts,
  removeScheduledWorkout,
  scheduleWorkouts,
  type DeliveryResult,
  type ScheduleItem,
} from "@/lib/garmin/workout-delivery";
import { shiftDate } from "@/lib/range";
import { resolveDistanceUnit } from "./distance-unit";
import { localDate, resolveCoachTimeZone } from "./local-time";
import { MAX_NAME_LENGTH, MAX_WORKOUTS_PER_CALL } from "./garmin-workout-schemas";
export {
  LIST_SCHEDULED_WORKOUTS_DESCRIPTION,
  REMOVE_SCHEDULED_WORKOUT_DESCRIPTION,
  REMOVE_SCHEDULED_WORKOUT_SCHEMA,
  SCHEDULE_GARMIN_WORKOUTS_DESCRIPTION,
  SCHEDULE_GARMIN_WORKOUTS_SCHEMA,
} from "./garmin-workout-schemas";

// Coach tools that put structured workouts on the user's Garmin watch through
// Garmin Connect: schedule_garmin_workouts, list_scheduled_workouts,
// remove_scheduled_workout. Schemas live here (tools.ts lists them); the
// handlers validate strictly and throw `GarminToolInputError`, which tools.ts
// surfaces as its ToolInputError.

export class GarminToolInputError extends Error {
  readonly details: unknown;
  constructor(message: string, details: unknown) {
    super(message);
    this.name = "GarminToolInputError";
    this.details = details;
  }
}

/** Farthest ahead a workout may be scheduled. */
const MAX_DAYS_AHEAD = 180;
/** Budget for one tool call; the rest can be finished by calling again (idempotent). */
const TOOL_BUDGET_MS = 100_000;

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function isRealDate(s: string): boolean {
  if (!DATE_RE.test(s)) return false;
  const d = new Date(`${s}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
}

function userNow(userId: number, now: Date): { today: string; unit: "km" | "mi" } {
  const settings = getUserSettings(userId);
  return {
    today: localDate(now, resolveCoachTimeZone(settings?.tz)),
    unit: resolveDistanceUnit(settings?.distance_unit),
  };
}

/** The error a user-facing tool gives when there is no usable Garmin Connect connection. */
function assertConnected(userId: number): void {
  const state = garminConnectWebAdapter.state(userId);
  if (state === "disconnected") {
    throw new GarminToolInputError(
      "Garmin Connect isn't connected. Ask the user to connect Garmin Connect in Settings (the 'Garmin Connect (workouts to your watch)' card), then try again.",
      { code: "garmin_connect_not_connected" },
    );
  }
  if (state === "needs_reconnect") {
    throw new GarminToolInputError(
      "Garmin Connect needs to be reconnected. Ask the user to tap Reconnect Garmin Connect in Settings, then try again.",
      { code: "garmin_connect_needs_reconnect" },
    );
  }
}

export type ParsedSchedule = { items: ScheduleItem[] };

export function parseScheduleInput(input: unknown, today: string, unit: "km" | "mi"): ParsedSchedule {
  if (!isRecord(input) || !Array.isArray(input.workouts) || input.workouts.length === 0) {
    throw new GarminToolInputError("workouts must be a non-empty array.", { code: "invalid_workouts" });
  }
  if (input.workouts.length > MAX_WORKOUTS_PER_CALL) {
    throw new GarminToolInputError(`Send at most ${MAX_WORKOUTS_PER_CALL} workouts per call; make a second call for the rest.`, {
      code: "too_many_workouts",
    });
  }
  const last = shiftDate(today, MAX_DAYS_AHEAD);
  const seen = new Set<string>();
  const items = input.workouts.map((raw, i): ScheduleItem => {
    if (!isRecord(raw)) throw new GarminToolInputError("Each workout must be an object.", { code: "invalid_workout", index: i });
    const date = typeof raw.date === "string" ? raw.date.trim() : "";
    if (!isRealDate(date)) {
      throw new GarminToolInputError("date must be a real calendar day in YYYY-MM-DD form.", { code: "invalid_date", index: i });
    }
    if (date < today) {
      throw new GarminToolInputError(`date ${date} is in the past (today is ${today}). Schedule today or later.`, {
        code: "date_in_past",
        index: i,
      });
    }
    if (date > last) {
      throw new GarminToolInputError(`date ${date} is more than ${MAX_DAYS_AHEAD} days ahead.`, { code: "date_too_far", index: i });
    }
    const name = typeof raw.name === "string" ? raw.name.trim() : "";
    if (!name || name.length > MAX_NAME_LENGTH) {
      throw new GarminToolInputError(`name is required and at most ${MAX_NAME_LENGTH} characters.`, { code: "invalid_name", index: i });
    }
    const key = `${date}\u0000${name}`;
    if (seen.has(key)) {
      throw new GarminToolInputError("Two workouts in this call share the same date and name.", { code: "duplicate_workout", index: i });
    }
    seen.add(key);
    let planId: number | null = null;
    if (raw.plan_id !== undefined && raw.plan_id !== null) {
      if (typeof raw.plan_id !== "number" || !Number.isInteger(raw.plan_id) || raw.plan_id <= 0) {
        throw new GarminToolInputError("plan_id must be a positive integer.", { code: "invalid_plan_id", index: i });
      }
      planId = raw.plan_id;
    }
    try {
      return { date, name, plan_id: planId, workout: parseStructuredWorkout(raw.workout, unit, "workout") };
    } catch (err) {
      if (err instanceof WorkoutValidationError) {
        throw new GarminToolInputError(`Workout ${i + 1} (${name}): ${err.message}`, {
          code: "invalid_workout_steps",
          index: i,
          path: err.path,
        });
      }
      throw err;
    }
  });
  return { items };
}

export type ScheduleToolResult = {
  success: boolean;
  summary: { requested: number; sent_to_device: number; scheduled: number; created: number; failed: number };
  results: DeliveryResult[];
  delivery_note: string;
};

export async function handleScheduleGarminWorkouts(userId: number, input: unknown): Promise<ScheduleToolResult> {
  const { today, unit } = userNow(userId, new Date());
  const { items } = parseScheduleInput(input, today, unit);
  assertConnected(userId);
  const results = await scheduleWorkouts(userId, items, { deadlineMs: Date.now() + TOOL_BUDGET_MS });
  const count = (s: DeliveryResult["status"]) => results.filter((r) => r.status === s).length;
  return {
    success: results.every((r) => r.status !== "failed" && !r.error),
    summary: {
      requested: items.length,
      sent_to_device: count("sent_to_device"),
      scheduled: count("scheduled"),
      created: count("created"),
      failed: count("failed"),
    },
    results,
    delivery_note: DELIVERY_NOTE,
  };
}

export function handleListScheduledWorkouts(userId: number, startDate: string, endDate: string) {
  const rows = listScheduledWorkouts(userId, startDate, endDate).map((r) => ({
    id: r.id,
    date: r.date,
    name: r.name,
    sport: r.sport,
    plan_id: r.plan_id,
    status: r.sent_at ? "sent_to_device" : r.garmin_schedule_id ? "scheduled" : r.garmin_workout_id && !r.last_error ? "created" : "failed",
    sent_to_device: r.sent_at != null,
    ...(r.sent_at ? { sent_at: r.sent_at } : {}),
    ...(r.last_error ? { error: r.last_error } : {}),
    workout: r.workout,
  }));
  return { rows, delivery_note: DELIVERY_NOTE };
}

export async function handleRemoveScheduledWorkout(userId: number, input: unknown) {
  if (!isRecord(input)) {
    throw new GarminToolInputError("Pass an id, or a date and name.", { code: "invalid_input" });
  }
  const id = input.id;
  const date = typeof input.date === "string" ? input.date.trim() : undefined;
  const name = typeof input.name === "string" ? input.name.trim() : undefined;
  if (id != null && (typeof id !== "number" || !Number.isInteger(id) || id <= 0)) {
    throw new GarminToolInputError("id must be a positive integer.", { code: "invalid_id" });
  }
  if (id == null && !(date && isRealDate(date) && name)) {
    throw new GarminToolInputError("Pass the id, or both date (YYYY-MM-DD) and name.", { code: "missing_target" });
  }
  assertConnected(userId);
  const result = await removeScheduledWorkout(userId, { id: id as number | undefined, date, name });
  return result.removed
    ? { success: true, ...result }
    : { success: false, ...result };
}
