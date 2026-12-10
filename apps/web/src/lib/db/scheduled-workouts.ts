import "server-only";
import { openWrite } from "./connection";
import { forUser } from "./scoped";

// Workouts the Coach scheduled to a user's Garmin watch through Garmin Connect
// (see lib/garmin/workout-delivery.ts). Every read goes through forUser() and
// every write binds `user_id`, so one user can never see or change another's
// rows.

export type DeliveryState = "pending" | "created" | "scheduled" | "sent" | "failed";

export type ScheduledWorkout = {
  id: number;
  plan_id: number | null;
  date: string;
  name: string;
  sport: string;
  workout: unknown;
  content_hash: string;
  garmin_workout_id: string | null;
  garmin_schedule_id: string | null;
  delivery_state: DeliveryState;
  last_error: string | null;
  send_attempts: number;
  last_attempt_at: string | null;
  sent_at: string | null;
  created_at: string;
  updated_at: string;
};

type Row = Omit<ScheduledWorkout, "workout"> & { workout_json: string };

const COLUMNS =
  "id, plan_id, date, name, sport, workout_json, content_hash, garmin_workout_id, garmin_schedule_id, " +
  "delivery_state, last_error, send_attempts, last_attempt_at, sent_at, created_at, updated_at";

function fromRow(row: Row): ScheduledWorkout {
  const { workout_json, ...rest } = row;
  let workout: unknown = null;
  try {
    workout = JSON.parse(workout_json);
  } catch {
    workout = null;
  }
  return { ...rest, workout };
}

/** Scheduled workouts with `from <= date <= to` (inclusive), by date then name. */
export function getScheduledWorkouts(userId: number, from: string, to: string): ScheduledWorkout[] {
  return forUser(userId)
    .all<Row>(
      `SELECT ${COLUMNS} FROM scheduled_workouts
         WHERE date >= ? AND date <= ? AND user_id = ?
         ORDER BY date ASC, name ASC, id ASC`,
      from,
      to,
    )
    .map(fromRow);
}

export function getScheduledWorkout(userId: number, date: string, name: string): ScheduledWorkout | null {
  const row = forUser(userId).get<Row>(
    `SELECT ${COLUMNS} FROM scheduled_workouts WHERE date = ? AND name = ? AND user_id = ?`,
    date,
    name,
  );
  return row ? fromRow(row) : null;
}

export function getScheduledWorkoutById(userId: number, id: number): ScheduledWorkout | null {
  const row = forUser(userId).get<Row>(
    `SELECT ${COLUMNS} FROM scheduled_workouts WHERE id = ? AND user_id = ?`,
    id,
  );
  return row ? fromRow(row) : null;
}

export type NewScheduledWorkout = {
  plan_id: number | null;
  date: string;
  name: string;
  sport: string;
  workout: unknown;
  content_hash: string;
};

/** Insert a `pending` row. The (user, date, name) key is unique: callers look first. */
export function insertScheduledWorkout(userId: number, input: NewScheduledWorkout): ScheduledWorkout {
  const db = openWrite();
  if (!db) throw new Error("DB unavailable");
  try {
    const now = new Date().toISOString();
    const info = db
      .prepare(
        `INSERT INTO scheduled_workouts
           (user_id, plan_id, date, name, sport, workout_json, content_hash,
            delivery_state, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?)`,
      )
      .run(
        userId,
        input.plan_id,
        input.date,
        input.name,
        input.sport,
        JSON.stringify(input.workout),
        input.content_hash,
        now,
        now,
      );
    const row = db
      .prepare(`SELECT ${COLUMNS} FROM scheduled_workouts WHERE id = ? AND user_id = ?`)
      .get(Number(info.lastInsertRowid), userId) as Row;
    return fromRow(row);
  } finally {
    db.close();
  }
}

export type ScheduledWorkoutPatch = Partial<{
  plan_id: number | null;
  sport: string;
  workout: unknown;
  content_hash: string;
  garmin_workout_id: string | null;
  garmin_schedule_id: string | null;
  delivery_state: DeliveryState;
  last_error: string | null;
  send_attempts: number;
  last_attempt_at: string | null;
  sent_at: string | null;
}>;

const PATCHABLE = [
  "plan_id",
  "sport",
  "content_hash",
  "garmin_workout_id",
  "garmin_schedule_id",
  "delivery_state",
  "last_error",
  "send_attempts",
  "last_attempt_at",
  "sent_at",
] as const;

/** Update fields of one of the user's rows. Returns false when it is not theirs. */
export function updateScheduledWorkout(userId: number, id: number, patch: ScheduledWorkoutPatch): boolean {
  const sets: string[] = [];
  const values: unknown[] = [];
  for (const key of PATCHABLE) {
    if (key in patch) {
      sets.push(`${key} = ?`);
      values.push(patch[key] ?? null);
    }
  }
  if ("workout" in patch) {
    sets.push("workout_json = ?");
    values.push(JSON.stringify(patch.workout));
  }
  sets.push("updated_at = ?");
  values.push(new Date().toISOString());
  const db = openWrite();
  if (!db) return false;
  try {
    const info = db
      .prepare(`UPDATE scheduled_workouts SET ${sets.join(", ")} WHERE id = ? AND user_id = ?`)
      .run(...values, id, userId);
    return info.changes > 0;
  } finally {
    db.close();
  }
}

export function deleteScheduledWorkout(userId: number, id: number): boolean {
  const db = openWrite();
  if (!db) return false;
  try {
    return db.prepare("DELETE FROM scheduled_workouts WHERE id = ? AND user_id = ?").run(id, userId).changes > 0;
  } finally {
    db.close();
  }
}

/**
 * Rows on Garmin's calendar that were never pushed to the device and whose date
 * is already inside the watch's look-ahead window (`today <= date <= through`).
 * The daily top-up works through these.
 */
export function getUnsentInWindow(userId: number, today: string, through: string): ScheduledWorkout[] {
  return forUser(userId)
    .all<Row>(
      `SELECT ${COLUMNS} FROM scheduled_workouts
         WHERE date >= ? AND date <= ?
           AND garmin_workout_id IS NOT NULL AND garmin_schedule_id IS NOT NULL
           AND sent_at IS NULL
           AND user_id = ?
         ORDER BY date ASC, id ASC`,
      today,
      through,
    )
    .map(fromRow);
}
