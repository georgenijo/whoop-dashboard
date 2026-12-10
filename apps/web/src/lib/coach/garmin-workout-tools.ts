import "server-only";
import type { Tool } from "@anthropic-ai/sdk/resources/messages";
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

const MAX_WORKOUTS_PER_CALL = 14;
const MAX_NAME_LENGTH = 80;
/** Farthest ahead a workout may be scheduled. */
const MAX_DAYS_AHEAD = 180;
/** Budget for one tool call; the rest can be finished by calling again (idempotent). */
const TOOL_BUDGET_MS = 100_000;

const END_SCHEMA = {
  type: "object",
  description:
    "When the step ends. time: set `seconds`. distance: set `distance` and (optionally) `distance_unit` (m, km or mi; defaults to the user's unit). lap_button: the athlete presses lap.",
  properties: {
    type: { type: "string", enum: ["time", "distance", "lap_button"] },
    seconds: { type: "number", description: "Duration in seconds, for type time." },
    distance: { type: "number", description: "Distance in distance_unit, for type distance." },
    distance_unit: { type: "string", enum: ["m", "km", "mi"] },
  },
  required: ["type"],
  additionalProperties: false,
};

const TARGET_SCHEMA = {
  type: "object",
  description:
    "Optional intensity target. pace: a range from the user's real paces, as m:ss strings per pace_unit (pace_fast is the quicker, smaller time, e.g. \"7:10\"; pace_slow the slower, e.g. \"7:30\"). hr_range: hr_min and hr_max in bpm. hr_zone: zone 1-5. none: no target.",
  properties: {
    type: { type: "string", enum: ["none", "pace", "hr_range", "hr_zone"] },
    pace_fast: { type: "string", description: 'Quicker end of the pace range, "m:ss".' },
    pace_slow: { type: "string", description: 'Slower end of the pace range, "m:ss".' },
    pace_unit: { type: "string", enum: ["km", "mi"], description: "Per km or per mile; defaults to the user's unit." },
    hr_min: { type: "number" },
    hr_max: { type: "number" },
    zone: { type: "integer", description: "Heart-rate zone 1-5." },
  },
  required: ["type"],
  additionalProperties: false,
};

const FLAT_STEP_PROPERTIES = {
  kind: { type: "string", enum: ["warmup", "interval", "recovery", "rest", "cooldown"] },
  end: END_SCHEMA,
  target: TARGET_SCHEMA,
  note: { type: "string", description: "Optional short cue shown on the watch." },
};

const FLAT_STEP_SCHEMA = {
  type: "object",
  properties: FLAT_STEP_PROPERTIES,
  required: ["kind", "end"],
  additionalProperties: false,
};

const STEP_SCHEMA = {
  type: "object",
  description:
    "A step, or a repeat block. A repeat has kind 'repeat', `iterations` (2-50) and `steps` (the flat steps inside, at most 8, no nesting); every other kind needs `end`.",
  properties: {
    ...FLAT_STEP_PROPERTIES,
    kind: { type: "string", enum: ["warmup", "interval", "recovery", "rest", "cooldown", "repeat"] },
    iterations: { type: "integer", description: "Repeat count, for kind repeat." },
    steps: { type: "array", description: "Steps inside the repeat, for kind repeat.", items: FLAT_STEP_SCHEMA },
  },
  required: ["kind"],
  additionalProperties: false,
};

export const SCHEDULE_GARMIN_WORKOUTS_SCHEMA: Tool["input_schema"] = {
  type: "object",
  properties: {
    workouts: {
      type: "array",
      description: `One to ${MAX_WORKOUTS_PER_CALL} workouts to put on the user's Garmin calendar and watch.`,
      items: {
        type: "object",
        properties: {
          date: { type: "string", description: "Calendar day in the user's timezone, YYYY-MM-DD. Today or later." },
          name: {
            type: "string",
            description: `Workout name shown on the watch, at most ${MAX_NAME_LENGTH} characters, e.g. 'Tempo 3 x 1 mi'. With the date it identifies the workout: sending the same date and name again updates it instead of duplicating it.`,
          },
          plan_id: { type: "integer", description: "Optional id of the saved workout plan this belongs to (from query_workout_plans)." },
          workout: {
            type: "object",
            properties: {
              sport: { type: "string", enum: ["running", "cycling"] },
              description: { type: "string", description: "Optional one-line description." },
              steps: { type: "array", description: "Ordered steps, at most 30 (a repeat block counts as one).", items: STEP_SCHEMA },
            },
            required: ["sport", "steps"],
            additionalProperties: false,
          },
        },
        required: ["date", "name", "workout"],
        additionalProperties: false,
      },
    },
  },
  required: ["workouts"],
  additionalProperties: false,
};

export const REMOVE_SCHEDULED_WORKOUT_SCHEMA: Tool["input_schema"] = {
  type: "object",
  properties: {
    id: { type: "integer", description: "The id from list_scheduled_workouts or schedule_garmin_workouts." },
    date: { type: "string", description: "YYYY-MM-DD, with name, when you do not have the id." },
    name: { type: "string" },
  },
  required: [],
  additionalProperties: false,
};

export const SCHEDULE_GARMIN_WORKOUTS_DESCRIPTION =
  "Turn training into real structured Garmin workouts for the user's watch. This is a WRITE: for each workout it creates it " +
  "in the user's Garmin Connect library, schedules it on its date, and, when the date is within the next 7 days, asks Garmin " +
  "to send it to their watch (later ones are sent automatically once they are within a week). Build REAL steps: a warmup, " +
  "intervals/reps with a pace RANGE taken from the user's actual recent paces (query_workouts), recovery or rest steps " +
  "between reps, and a cooldown; use a repeat block for reps. Paces are m:ss strings in the user's pace unit; distances in " +
  "the user's unit. Idempotent per (date, name): calling again with the same workout changes nothing, and a different " +
  "workout under the same date and name replaces the old one. Returns a status per workout: sent_to_device, scheduled, " +
  "created or failed. ALWAYS describe delivery honestly: 'sent_to_device' means Garmin was asked to push it and the watch picks " +
  "it up on its next sync; never say it is already on the watch. If the user has not connected Garmin Connect, the tool " +
  "errors and you should tell them to connect it in Settings.";

export const LIST_SCHEDULED_WORKOUTS_DESCRIPTION =
  "List the Garmin workouts scheduled for a date range (start_date and end_date inclusive, YYYY-MM-DD): id, date, name, " +
  "sport, the structured steps, and delivery status (sent_to_device / scheduled / created / failed, with any error). Use it " +
  "before scheduling more, and to answer what is on the user's calendar.";

export const REMOVE_SCHEDULED_WORKOUT_DESCRIPTION =
  "Remove one scheduled Garmin workout: unschedules it from the Garmin calendar and deletes it from the user's Garmin " +
  "workout library. Pass the id, or the date and name. A WRITE; only when the user asks to drop or change a workout " +
  "(to change one, schedule_garmin_workouts with the same date and name replaces it). A workout already sent to the watch " +
  "may remain there until the watch syncs.";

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
