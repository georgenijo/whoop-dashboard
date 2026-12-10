import "server-only";
import { createHash } from "node:crypto";
import { getUserSettings } from "@/lib/db";
import {
  deleteScheduledWorkout,
  getScheduledWorkout,
  getScheduledWorkoutById,
  getScheduledWorkouts,
  getUnsentInWindow,
  insertScheduledWorkout,
  updateScheduledWorkout,
  type ScheduledWorkout,
} from "@/lib/db/scheduled-workouts";
import { listIntegrationUserIds } from "@/lib/db/integrations";
import { localDate, resolveCoachTimeZone } from "@/lib/coach/local-time";
import { shiftDate } from "@/lib/range";
import { forModule } from "@/lib/logger";
import { garminConnectWebAdapter, GARMIN_CONNECT_PROVIDER, GarminConnectError } from "./connect-web";
import type { WorkoutDeliveryAdapter } from "./connect-web/adapter";
import type { StructuredWorkout } from "./connect-web/workout-model";

const log = forModule("garmin-workout-delivery");

/**
 * The watch only pulls scheduled workouts about a week ahead, and nothing on
 * Garmin's side pushes a calendar entry to it on its own. So a workout dated
 * within this many days gets an explicit send-to-device; later ones are sent by
 * the daily top-up once they come into range.
 */
export const SEND_WINDOW_DAYS = 7;
/** Do not retry a failed device send for the same workout more often than this. */
const SEND_RETRY_GAP_MS = 3 * 3_600_000;

/** What the Coach is told, and must repeat, about what delivery means. */
export const DELIVERY_NOTE =
  "These workouts are in the user's Garmin Connect library and calendar. 'sent_to_device' means Garmin was asked to push " +
  "the workout to their watch; the watch picks it up on its next sync with the phone (or Wi-Fi). Never say it is already " +
  "on the watch. 'scheduled' workouts dated more than a week ahead are sent to the watch automatically once they are within a week.";

export type DeliveryStatus = "sent_to_device" | "scheduled" | "created" | "failed";

export type DeliveryResult = {
  id: number | null;
  date: string;
  name: string;
  status: DeliveryStatus;
  /** True when this call changed nothing because the same workout was already delivered. */
  unchanged?: true;
  garmin_workout_id: string | null;
  garmin_schedule_id: string | null;
  sent_to_device: boolean;
  /** Set when a step failed. Safe to show: no tokens, no response bodies. */
  error?: string;
  error_code?: string;
  /** Plain-language next step. */
  note?: string;
};

export type ScheduleItem = {
  date: string;
  name: string;
  workout: StructuredWorkout;
  plan_id?: number | null;
};

export type DeliveryDeps = {
  adapter?: WorkoutDeliveryAdapter;
  now?: () => Date;
  /** Epoch ms after which no new Garmin request is started. */
  deadlineMs?: number;
};

export function workoutContentHash(workout: StructuredWorkout): string {
  return createHash("sha256").update(JSON.stringify(workout)).digest("hex");
}

function userToday(userId: number, now: Date): string {
  let tz: string;
  try {
    tz = resolveCoachTimeZone(getUserSettings(userId)?.tz);
  } catch {
    tz = resolveCoachTimeZone(null);
  }
  return localDate(now, tz);
}

/** Last date the watch is expected to pull on its own, today counting as day 0. */
export function sendWindowEnd(today: string): string {
  return shiftDate(today, SEND_WINDOW_DAYS);
}

function describe(err: unknown): { message: string; code: string } {
  if (err instanceof GarminConnectError) return { message: err.message, code: err.code };
  // Never echo an unknown error's text: it could carry a URL or payload.
  return { message: "Something went wrong talking to Garmin.", code: "unexpected" };
}

/** Errors after which every further Garmin call in this batch would fail the same way. */
function isFatal(code: string): boolean {
  return code === "not_connected" || code === "needs_reconnect" || code === "rate_limited";
}

function resultOf(row: ScheduledWorkout, extra: Partial<DeliveryResult> = {}): DeliveryResult {
  const sent = row.sent_at != null;
  const status: DeliveryStatus = sent
    ? "sent_to_device"
    : row.garmin_schedule_id
      ? "scheduled"
      : row.garmin_workout_id && !row.last_error
        ? "created"
        : "failed";
  return {
    id: row.id,
    date: row.date,
    name: row.name,
    status,
    garmin_workout_id: row.garmin_workout_id,
    garmin_schedule_id: row.garmin_schedule_id,
    sent_to_device: sent,
    ...(row.last_error ? { error: row.last_error } : {}),
    ...extra,
  };
}

function failedResult(item: { date: string; name: string }, code: string, message: string): DeliveryResult {
  return {
    id: null,
    date: item.date,
    name: item.name,
    status: "failed",
    garmin_workout_id: null,
    garmin_schedule_id: null,
    sent_to_device: false,
    error: message,
    error_code: code,
    note: noteFor(code),
  };
}

function noteFor(code: string): string | undefined {
  switch (code) {
    case "needs_reconnect":
    case "not_connected":
      return "Ask the user to connect Garmin Connect in Settings.";
    case "rate_limited":
      return "Garmin is limiting requests; try again in a few minutes. Nothing was duplicated.";
    default:
      return undefined;
  }
}

/** Finish whichever of create / schedule / send are still outstanding for one row. */
async function advance(
  userId: number,
  row: ScheduledWorkout,
  workout: StructuredWorkout,
  today: string,
  adapter: WorkoutDeliveryAdapter,
  nowIso: string,
  deadlineMs: number | undefined,
): Promise<{ row: ScheduledWorkout; code?: string }> {
  let cur = row;
  let code: string | undefined;
  const stop = (): boolean => deadlineMs != null && Date.now() > deadlineMs;
  const patch = (p: Parameters<typeof updateScheduledWorkout>[2]): ScheduledWorkout => {
    updateScheduledWorkout(userId, cur.id, p);
    return getScheduledWorkoutById(userId, cur.id) ?? cur;
  };

  try {
    if (!cur.garmin_workout_id) {
      if (stop()) throw new GarminConnectError("unreachable", "Ran out of time before this workout was created.");
      const { workoutId } = await adapter.createWorkout(userId, cur.name, workout);
      cur = patch({ garmin_workout_id: workoutId, delivery_state: "created", last_error: null });
    }
    if (!cur.garmin_schedule_id) {
      if (stop()) throw new GarminConnectError("unreachable", "Ran out of time before this workout was scheduled.");
      const { scheduleId } = await adapter.scheduleWorkout(userId, cur.garmin_workout_id as string, cur.date);
      cur = patch({ garmin_schedule_id: scheduleId, delivery_state: "scheduled", last_error: null });
    }
  } catch (err) {
    const d = describe(err);
    log.warn({ user_id: userId, code: d.code }, "garmin workout create/schedule failed");
    return {
      row: patch({
        delivery_state: cur.garmin_schedule_id ? "scheduled" : "failed",
        last_error: d.message,
      }),
      code: d.code,
    };
  }

  if (cur.sent_at == null && cur.date >= today && cur.date <= sendWindowEnd(today)) {
    try {
      if (stop()) throw new GarminConnectError("unreachable", "Ran out of time before this workout was sent to the watch.");
      await adapter.sendToDevice(userId, cur.garmin_workout_id as string, cur.name);
      cur = patch({
        delivery_state: "sent",
        sent_at: nowIso,
        send_attempts: cur.send_attempts + 1,
        last_attempt_at: nowIso,
        last_error: null,
      });
    } catch (err) {
      const d = describe(err);
      code = d.code;
      log.warn({ user_id: userId, code: d.code }, "garmin send-to-device failed");
      cur = patch({
        send_attempts: cur.send_attempts + 1,
        last_attempt_at: nowIso,
        last_error: `Scheduled on the Garmin calendar, but sending it to the watch failed: ${d.message}`,
      });
    }
  }
  return { row: cur, code };
}

/** Remove a row's Garmin calendar entry and library workout. Throws on a real failure. */
async function removeFromGarmin(userId: number, row: ScheduledWorkout, adapter: WorkoutDeliveryAdapter): Promise<void> {
  if (row.garmin_schedule_id) await adapter.unscheduleWorkout(userId, row.garmin_schedule_id);
  if (row.garmin_workout_id) await adapter.deleteWorkout(userId, row.garmin_workout_id);
}

/**
 * Create, schedule and (inside the one-week window) send each workout.
 * Idempotent per (user, date, name): repeating a call finishes whatever is
 * outstanding and never duplicates a Garmin workout; a changed workout under
 * the same date and name replaces the old one. Never throws for a Garmin
 * failure: each item reports its own status.
 */
export async function scheduleWorkouts(
  userId: number,
  items: ScheduleItem[],
  deps: DeliveryDeps = {},
): Promise<DeliveryResult[]> {
  const adapter = deps.adapter ?? garminConnectWebAdapter;
  const now = deps.now?.() ?? new Date();
  const nowIso = now.toISOString();
  const today = userToday(userId, now);
  const results: DeliveryResult[] = [];
  let fatal: { code: string; message: string } | null = null;

  for (const item of items) {
    if (fatal) {
      results.push(failedResult(item, fatal.code, fatal.message));
      continue;
    }
    if (deps.deadlineMs != null && Date.now() > deps.deadlineMs) {
      results.push(
        failedResult(item, "unreachable", "Ran out of time. Call again to finish; completed workouts are not duplicated."),
      );
      continue;
    }

    const hash = workoutContentHash(item.workout);
    let row = getScheduledWorkout(userId, item.date, item.name);

    if (row && row.content_hash !== hash) {
      // Same date and name, different workout: replace rather than duplicate.
      try {
        await removeFromGarmin(userId, row, adapter);
      } catch (err) {
        const d = describe(err);
        if (isFatal(d.code)) fatal = d;
        results.push(
          failedResult(item, d.code, `Couldn't remove the earlier version first (${d.message}). Nothing was changed.`),
        );
        continue;
      }
      updateScheduledWorkout(userId, row.id, {
        workout: item.workout,
        sport: item.workout.sport,
        content_hash: hash,
        plan_id: item.plan_id ?? row.plan_id,
        garmin_workout_id: null,
        garmin_schedule_id: null,
        delivery_state: "pending",
        last_error: null,
        send_attempts: 0,
        last_attempt_at: null,
        sent_at: null,
      });
      row = getScheduledWorkoutById(userId, row.id);
    } else if (!row) {
      row = insertScheduledWorkout(userId, {
        plan_id: item.plan_id ?? null,
        date: item.date,
        name: item.name,
        sport: item.workout.sport,
        workout: item.workout,
        content_hash: hash,
      });
    } else if (item.plan_id != null && row.plan_id !== item.plan_id) {
      updateScheduledWorkout(userId, row.id, { plan_id: item.plan_id });
      row = getScheduledWorkoutById(userId, row.id);
    }
    if (!row) {
      results.push(failedResult(item, "unexpected", "Couldn't save the workout."));
      continue;
    }

    const wasComplete =
      row.garmin_schedule_id != null &&
      (row.sent_at != null || row.date < today || row.date > sendWindowEnd(today)) &&
      !row.last_error;
    const { row: after, code } = await advance(userId, row, item.workout, today, adapter, nowIso, deps.deadlineMs);
    const extra: Partial<DeliveryResult> = {};
    if (wasComplete && !after.last_error) extra.unchanged = true;
    if (after.last_error) {
      const reachedCalendar = after.garmin_schedule_id != null;
      extra.error_code = code;
      extra.note =
        (code ? noteFor(code) : undefined) ??
        (reachedCalendar
          ? "On the Garmin calendar. The daily top-up retries sending it to the watch."
          : "Not on the calendar yet. Calling again retries without duplicating.");
    }
    results.push(resultOf(after, extra));
    if (code && isFatal(code)) fatal = { code, message: after.last_error ?? "Garmin Connect is unavailable." };
  }
  return results;
}

export function listScheduledWorkouts(userId: number, from: string, to: string): ScheduledWorkout[] {
  return getScheduledWorkouts(userId, from, to);
}

export type RemoveResult =
  | { removed: true; id: number; date: string; name: string }
  | { removed: false; reason: "not_found" | "garmin_failed"; error?: string; error_code?: string };

/**
 * Unschedule from the Garmin calendar, delete the library workout, then forget
 * our row. If Garmin refuses, the row stays (so nothing is left orphaned on
 * Garmin without a record) and the failure is reported.
 */
export async function removeScheduledWorkout(
  userId: number,
  target: { id?: number; date?: string; name?: string },
  deps: DeliveryDeps = {},
): Promise<RemoveResult> {
  const adapter = deps.adapter ?? garminConnectWebAdapter;
  const row =
    target.id != null
      ? getScheduledWorkoutById(userId, target.id)
      : target.date && target.name
        ? getScheduledWorkout(userId, target.date, target.name)
        : null;
  if (!row) return { removed: false, reason: "not_found" };
  try {
    await removeFromGarmin(userId, row, adapter);
  } catch (err) {
    const d = describe(err);
    updateScheduledWorkout(userId, row.id, { last_error: `Couldn't remove it from Garmin: ${d.message}` });
    return { removed: false, reason: "garmin_failed", error: d.message, error_code: d.code };
  }
  deleteScheduledWorkout(userId, row.id);
  return { removed: true, id: row.id, date: row.date, name: row.name };
}

export type TopUpResult = {
  user_id: number;
  attempted: number;
  sent: number;
  failed: number;
  skipped_recent: number;
  error?: string;
};

/**
 * Daily top-up for one user: send to the device every workout that is on the
 * Garmin calendar, now inside the watch's one-week window, and was never sent.
 * Bounded by `deadlineMs`; failures are recorded on the row and never thrown.
 */
export async function topUpDeviceSends(userId: number, deps: DeliveryDeps = {}): Promise<TopUpResult> {
  const adapter = deps.adapter ?? garminConnectWebAdapter;
  const now = deps.now?.() ?? new Date();
  const nowIso = now.toISOString();
  const result: TopUpResult = { user_id: userId, attempted: 0, sent: 0, failed: 0, skipped_recent: 0 };
  try {
    if (adapter.state(userId) !== "connected") return result;
    const today = userToday(userId, now);
    const due = getUnsentInWindow(userId, today, sendWindowEnd(today));
    for (const row of due) {
      if (deps.deadlineMs != null && Date.now() > deps.deadlineMs) break;
      if (row.last_attempt_at && now.getTime() - Date.parse(row.last_attempt_at) < SEND_RETRY_GAP_MS) {
        result.skipped_recent += 1;
        continue;
      }
      result.attempted += 1;
      try {
        await adapter.sendToDevice(userId, row.garmin_workout_id as string, row.name);
        updateScheduledWorkout(userId, row.id, {
          delivery_state: "sent",
          sent_at: nowIso,
          send_attempts: row.send_attempts + 1,
          last_attempt_at: nowIso,
          last_error: null,
        });
        result.sent += 1;
      } catch (err) {
        const d = describe(err);
        result.failed += 1;
        updateScheduledWorkout(userId, row.id, {
          send_attempts: row.send_attempts + 1,
          last_attempt_at: nowIso,
          last_error: `Scheduled on the Garmin calendar, but sending it to the watch failed: ${d.message}`,
        });
        if (isFatal(d.code)) {
          result.error = d.code;
          break;
        }
      }
    }
  } catch (err) {
    result.error = describe(err).code;
    log.error({ user_id: userId, code: result.error }, "garmin top-up failed");
  }
  return result;
}

/** Wall-clock budget for one top-up pass over every connected user. */
export const TOP_UP_BUDGET_MS = 90_000;

/**
 * The daily top-up: for every connected, not-known-dead Garmin Connect user,
 * send to the device each scheduled workout that has come within the watch's
 * one-week window and was never sent. Called from the 30-minute keepalive tick
 * after the response, so it can never delay or fail the Whoop refresh; it
 * never throws, and each failure is recorded on the workout row.
 */
export async function runDeviceSendTopUp(
  deps: DeliveryDeps & { budgetMs?: number } = {},
): Promise<TopUpResult[]> {
  const deadlineMs = deps.deadlineMs ?? Date.now() + (deps.budgetMs ?? TOP_UP_BUDGET_MS);
  const out: TopUpResult[] = [];
  try {
    for (const userId of listIntegrationUserIds(GARMIN_CONNECT_PROVIDER, { activeOnly: true })) {
      if (Date.now() > deadlineMs) break;
      out.push(await topUpDeviceSends(userId, { ...deps, deadlineMs }));
    }
  } catch (err) {
    log.error({ code: describe(err).code }, "garmin top-up pass failed");
  }
  return out;
}
