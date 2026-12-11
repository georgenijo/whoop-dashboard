import type { Tool } from "@anthropic-ai/sdk/resources/messages";
import {
  LIST_SCHEDULED_WORKOUTS_DESCRIPTION,
  REMOVE_SCHEDULED_WORKOUT_DESCRIPTION,
  REMOVE_SCHEDULED_WORKOUT_SCHEMA,
  SCHEDULE_GARMIN_WORKOUTS_DESCRIPTION,
  SCHEDULE_GARMIN_WORKOUTS_SCHEMA,
} from "./garmin-workout-schemas";
import {
  ESTIMATE_FOOD_DESCRIPTION,
  ESTIMATE_FOOD_SCHEMA,
  LOG_FOOD_DESCRIPTION,
  LOG_FOOD_SCHEMA,
  QUERY_FOOD_DESCRIPTION,
} from "./fuel-tool-schemas";
import {
  DATE_RANGE_SCHEMA,
  EMPTY_INPUT_SCHEMA,
  SAVE_WORKOUT_PLAN_SCHEMA,
  STEPS_SCHEMA,
  WORKOUTS_SCHEMA,
} from "./tool-schemas";

// The one provider-neutral list of Coach tools. Pure data: no database or
// server-only imports, so the router, the MCP policy and tests can read it
// anywhere. Which of these a user gets is decided in tool-selection.ts.
// The registry decides WHAT tools
// exist and which of them a given user gets this turn. Each provider adapter
// (Anthropic loop, ChatGPT Responses, Cursor MCP server) decides HOW they are
// presented and enforces that provider's own limits (anthropic-tool-budget.ts).
//
// Adding or removing a Coach tool is one entry here plus its handler in
// tools.ts `runTool`; tool-registry.test.ts fails if either side is missing.

export type CoachToolKit = "health_data" | "plans" | "garmin_workouts" | "sync" | "fuel";

/** A connection a user must have for the tool to be offered at all. */
export type CoachToolRequirement = "garmin_connect";

export type CoachToolEntry = {
  name: string;
  description: string;
  input_schema: Tool["input_schema"];
  kit: CoachToolKit;
  /** Writes change user data; providers run them one at a time, before reads. */
  access: "read" | "write";
  requires?: CoachToolRequirement;
  /**
   * Whether Anthropic gets this tool with `strict: true`. Strict tools share a
   * small per-request schema budget (20 tools / 24 optional params / 16 union
   * params), so a tool whose handler already validates its input strictly and
   * has many optional fields is sent non-strict.
   */
  anthropicStrict: boolean;
  cache_control?: Tool["cache_control"];
};

function defineTool<const N extends string>(
  entry: CoachToolEntry & { name: N },
): CoachToolEntry & { name: N } {
  return entry;
}

export const COACH_TOOL_REGISTRY = [
  defineTool({
    name: "query_recovery",
    description:
      "Query daily Whoop recovery rows for a date range. Returns recovery_score (0-100), HRV (ms), resting heart rate (bpm), SpO2 (%), and skin temperature (degrees C).",
    input_schema: DATE_RANGE_SCHEMA,
    kit: "health_data",
    access: "read",
    anthropicStrict: true,
  }),
  defineTool({
    name: "query_sleep",
    description:
      "Query nightly Whoop sleep rows for a date range. Excludes naps. Returns sleep duration, stage breakdown (light/deep/REM/awake ms), sleep need (with baseline / debt / strain / nap-credit components when available), performance, efficiency, consistency, disturbances, cycles, respiratory rate, and local-time bedtime/waketime when available (start_local/end_local in YYYY-MM-DDTHH:MM:SS format). `date` is the WAKE day (the calendar day the sleep ended), not the day it started — a sleep starting 23:11 and ending 08:38 the next morning is dated the morning it ended, matching the recovery score from that same night. A date can occasionally have more than one row (e.g. wake at 03:00, sleep again, wake at 09:00) — this tool returns all of them, not just one.",
    input_schema: DATE_RANGE_SCHEMA,
    kit: "health_data",
    access: "read",
    anthropicStrict: true,
  }),
  defineTool({
    name: "query_strain",
    description:
      "Query daily Whoop strain rows for a date range. Returns strain, kilojoules, average heart rate, and max heart rate.",
    input_schema: DATE_RANGE_SCHEMA,
    kit: "health_data",
    access: "read",
    anthropicStrict: true,
  }),
  defineTool({
    name: "query_workouts",
    description:
      "Query workouts for a date range. For trends or progress across weeks or months (\"am I getting faster\", \"this month vs last\"), set group_by to \"week\" or \"month\": one call returns per-period, per-sport totals for the whole range with no row cap (workouts, duration, distance, average and best pace in the user's unit, HR, strain, zone 2 and zone 4-5 minutes), so never page through raw rows for a trend. `sport` (for example \"running\") narrows either mode. With group_by null it returns individual workout rows, newest first, at most 500 per call. Each row has sport, duration, heart rate (avg/max), strain, kilojoules, distance (distance_m in meters, plus distance_in_unit in the user's preferred unit given by distance_unit: km or mi; report distances and paces in that unit), time-in-zone breakdown (zone_0_ms through zone_5_ms; zone 2 = aerobic base, zones 4-5 = high intensity), and workout timestamps in UTC and user-local time (start_utc/end_utc as ISO 8601 UTC; start_local/end_local in YYYY-MM-DDTHH:MM:SS format when the user's timezone is known). When a workout was also recorded on a Garmin watch, sport and distance are Garmin's (Whoop often files runs as a generic 'Activity'), strain/kilojoules stay Whoop's, and a `garmin` object adds pace, cadence, elevation gain and Garmin HR zones, a `run_metrics` object (aerobic_te / anaerobic_te training effect 0-5 with te_label and the *_message texts, training_load, avg_stride_length_cm, steps, fastest_1k_s / fastest_mile_s / fastest_5k_s, moving_duration_s vs elapsed_duration_s, body_battery_delta, water_ml sweat-loss estimate, vo2max; only the ones Garmin reported), the athlete's own `feel` (0-100) / `feel_label` and `rpe` (1-10) when they entered them on the watch, plus `lap_count` and a compact `laps` array (n, distance_m, duration_s, pace_s_per_km, avg_hr, max_hr, elev_gain_m, elev_loss_m, avg_cadence_spm, avg_power_w; no GPS or per-second data) for the 10 most recent Garmin workouts in the range, so use a narrow date range when you need the splits of a specific run. When Garmin is connected the result also carries `garmin_vo2max` { label, unit, rows: [{ date, sport, vo2max }] }: Garmin's daily VO2 max estimate (an estimate from outdoor runs, so call it 'Garmin VO2 max (est.)') for the dates in the range, so use a wide date range to see the trend.",
    input_schema: WORKOUTS_SCHEMA,
    kit: "health_data",
    access: "read",
    anthropicStrict: true,
  }),
  defineTool({
    name: "query_naps",
    description:
      "Query Whoop nap rows (naps only — excludes nightly sleep) for a date range. Returns date, duration_ms, performance, efficiency, and stage breakdown (light/deep/REM/awake ms).",
    input_schema: DATE_RANGE_SCHEMA,
    kit: "health_data",
    access: "read",
    anthropicStrict: true,
  }),
  defineTool({
    name: "query_steps",
    description:
      "Query steps from the user's main device by default (WHOOP for a Whoop user, Apple Health for an Apple Watch user), or from the source named. WHOOP queries read saved cycle step counts and refresh them from the API only when the range includes today and the saved data is more than 15 minutes old (refresh capped at 3 s). Return {rows, _meta} including source, refresh status, steps_stale and time basis. WHOOP rows include cycle boundaries and is_partial; dates label cycles, not midnight-to-midnight totals. Never mix sources or treat missing rows as zero. Use at most 366 days per call.",
    input_schema: STEPS_SCHEMA,
    kit: "health_data",
    access: "read",
    anthropicStrict: true,
  }),
  defineTool({
    name: "query_journal",
    description:
      "Query journal rows for a date range when journal data exists. Returns an empty array when no journal table is available.",
    input_schema: DATE_RANGE_SCHEMA,
    kit: "health_data",
    access: "read",
    anthropicStrict: true,
  }),
  defineTool({
    name: "query_daily_snapshot",
    description:
      "Bundled fetch of recovery + sleep + strain + workouts + steps for a date range, in one tool call. Returns the same row shapes as the individual query_* tools under the keys recovery, sleep, strain, workouts (workouts is { rows, _meta } matching query_workouts; steps is { rows, _meta } matching query_steps with the same conditional native WHOOP refresh), and steps. Naps and journal are NOT included — use query_naps / query_journal directly when those are the question. Use this for broad 'how am I doing' / daily-status questions to avoid multiple round-trips; use the single-domain tools when the user asks about exactly one area.",
    input_schema: DATE_RANGE_SCHEMA,
    kit: "health_data",
    access: "read",
    anthropicStrict: true,
    cache_control: { type: "ephemeral", ttl: "1h" },
  }),
  defineTool({
    name: "query_workout_plans",
    description:
      "List the user's saved workout plans (Coach-authored, recovery-tuned). " +
      "Returns each plan's id, title, tag, description, created_by, is_active, " +
      "the structured plan (days -> exercises with scheme + intensity, plus " +
      "optional why, goal, end_date, dated phases and guidelines), an optional " +
      "recovery_context snapshot, and " +
      "ISO-8601 timestamps. Use before save_workout_plan to reference or update " +
      "an existing plan instead of creating a duplicate.",
    input_schema: EMPTY_INPUT_SCHEMA,
    kit: "plans",
    access: "read",
    anthropicStrict: true,
  }),
  defineTool({
    name: "save_workout_plan",
    description:
      "Author and persist a structured, recovery-tuned workout plan for the " +
      "user. This is a WRITE — it saves immediately (no confirmation step) and " +
      "the new plan appears on the user's Plans page. Provide a title, an " +
      "ordered list of training days (each with an intensity scaled to the " +
      "user's recovery: hard / moderate / reduced / rest, and a list of " +
      "exercises with set x rep schemes), and optionally a tag, description, " +
      "a 'why' note explaining how the prescription maps to their recovery " +
      "/ HRV trend, a goal, dated phases (how days change over the weeks, " +
      "with end_date for race day) and guidelines (weekly volume, taper, " +
      "check-ins). The Plans page is where the user reads the plan, so put " +
      "everything you tell them about it in these fields. " +
      "Set make_active:true to make this the user's active plan " +
      "(deactivates any other active plan). Returns the saved plan. Re-submitting " +
      "an identical plan in the same turn is a no-op (returns the already-saved id).",
    input_schema: SAVE_WORKOUT_PLAN_SCHEMA,
    kit: "plans",
    access: "write",
    // Non-strict: with its nested phases -> sessions and guidelines arrays,
    // strict mode pushed the request past Anthropic's compiled-grammar size
    // limit ("The compiled grammar is too large") even though the published
    // tool / optional / union counts were within budget, failing every
    // Anthropic Coach call. validateSavePlanInput checks every field.
    anthropicStrict: false,
  }),
  defineTool({
    name: "schedule_garmin_workouts",
    description: SCHEDULE_GARMIN_WORKOUTS_DESCRIPTION,
    input_schema: SCHEDULE_GARMIN_WORKOUTS_SCHEMA,
    kit: "garmin_workouts",
    access: "write",
    requires: "garmin_connect",
    // 27 optional parameters: strict mode would exhaust Anthropic's budget of
    // 24, and making them required-nullable would exhaust the union budget of
    // 16. The handler validates every field at runtime.
    anthropicStrict: false,
  }),
  defineTool({
    name: "list_scheduled_workouts",
    description: LIST_SCHEDULED_WORKOUTS_DESCRIPTION,
    input_schema: DATE_RANGE_SCHEMA,
    kit: "garmin_workouts",
    access: "read",
    requires: "garmin_connect",
    anthropicStrict: true,
  }),
  defineTool({
    name: "remove_scheduled_workout",
    description: REMOVE_SCHEDULED_WORKOUT_DESCRIPTION,
    input_schema: REMOVE_SCHEDULED_WORKOUT_SCHEMA,
    kit: "garmin_workouts",
    access: "write",
    requires: "garmin_connect",
    // Optional id / date / name selectors; nullable forms would spend the
    // union budget instead. The handler validates the input at runtime.
    anthropicStrict: false,
  }),
  defineTool({
    name: "trigger_whoop_sync",
    description:
      "Pull the latest Whoop data into the local DB. Idempotent. Takes 10-30s. " +
      "Returns one of: " +
      "{ success: true, ...sync details } on a fresh sync; " +
      "{ success: true, skipped: true, reason, last_sync_at, cooldown_window_seconds, next_sync_allowed_at } when a recent sync is still within the cooldown window — the DB may already have fresh rows; re-query before answering and use next_sync_allowed_at to tell the user when they can sync again; " +
      "{ success: false, already_synced: true, error } if this turn already attempted a sync; " +
      "{ success: false, error, ... } on any other failure. " +
      "When the user has a Garmin watch connected, the same call also pulls new Garmin activities (Garmin runs fill in sport, distance and pace) and adds a `garmin` object { success, new_activities, linked_to_whoop, needs_reconnect?, error? }; Garmin is pulled even when the Whoop part is cooldown-skipped.",
    input_schema: EMPTY_INPUT_SCHEMA,
    kit: "sync",
    access: "write",
    anthropicStrict: true,
  }),
  defineTool({
    name: "estimate_food",
    description: ESTIMATE_FOOD_DESCRIPTION,
    input_schema: ESTIMATE_FOOD_SCHEMA,
    kit: "fuel",
    // It logs nothing, but it spends the person's own inference and keeps the
    // estimate that log_food later logs, so it runs as a write.
    access: "write",
    anthropicStrict: true,
  }),
  defineTool({
    name: "log_food",
    description: LOG_FOOD_DESCRIPTION,
    input_schema: LOG_FOOD_SCHEMA,
    kit: "fuel",
    access: "write",
    anthropicStrict: true,
  }),
  defineTool({
    name: "query_food",
    description: QUERY_FOOD_DESCRIPTION,
    input_schema: DATE_RANGE_SCHEMA,
    kit: "fuel",
    access: "read",
    anthropicStrict: true,
  }),
] as const;

export type CoachToolName = (typeof COACH_TOOL_REGISTRY)[number]["name"];

/** Registry order, as plain entries (the `as const` tuple is read-only typed). */
const ENTRIES: readonly CoachToolEntry[] = COACH_TOOL_REGISTRY;

/** Names of every registry tool with `access === "write"`. */
export const COACH_WRITE_TOOL_NAMES: ReadonlySet<string> = new Set(
  ENTRIES.filter((tool) => tool.access === "write").map((tool) => tool.name),
);

export function coachToolEntry(name: string): CoachToolEntry | undefined {
  return ENTRIES.find((tool) => tool.name === name);
}

/** True when the selection includes the Garmin workout kit. */
export function hasGarminWorkoutTools(tools: readonly CoachToolEntry[]): boolean {
  return tools.some((tool) => tool.kit === "garmin_workouts");
}
