import type { Tool } from "@anthropic-ai/sdk/resources/messages";

// Input schemas and descriptions of the Garmin workout Coach tools. Pure data
// (no database or Garmin imports) so the tool registry can be read anywhere;
// the handlers that run them live in garmin-workout-tools.ts.

export const MAX_WORKOUTS_PER_CALL = 14;
export const MAX_NAME_LENGTH = 80;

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

