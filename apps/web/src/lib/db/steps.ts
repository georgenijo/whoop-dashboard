import "server-only";
import { dateRangeClause, hasTable } from "./connection";
import { forUser } from "./scoped";

export type StepsSource = "whoop" | "apple_health" | "auto";

export type StepsRow = {
  /** Local display date. WHOOP rows cover a physiological cycle. */
  date: string;
  steps: number;
  source: "whoop" | "apple_health";
  updated_at: string;
  /** WHOOP-only metadata, optional for existing Apple Health consumers. */
  cycle_id?: number;
  cycle_start?: string;
  cycle_end?: string | null;
  score_state?: string | null;
  fetched_at?: string;
  is_partial?: boolean;
};

const APPLE_COLUMNS = "date, steps, source, updated_at";
const WHOOP_COLUMNS = `date, step_count AS steps, 'whoop' AS source,
  COALESCE(upstream_updated_at, fetched_at) AS updated_at,
  cycle_id, cycle_start, cycle_end, score_state, fetched_at`;

function withPartial(row: StepsRow): StepsRow {
  return { ...row, is_partial: row.cycle_end == null };
}

// A production DB may be read before openWrite() runs the additive schema
// migration. Keep GET paths read-only and treat that state as no native data.
function nativeTableAvailable(userId: number): boolean {
  return forUser(userId).read((db) => hasTable(db, "whoop_cycle_steps")) ?? false;
}

/** Choose one source for the user's entire history, including comparisons. */
export function resolveStepsSource(
  userId: number,
  source: StepsSource = "auto",
): "whoop" | "apple_health" {
  if (source !== "auto") return source;
  if (!nativeTableAvailable(userId)) return "apple_health";
  const hasNativeSteps = forUser(userId).get<{ present: number }>(
    "SELECT 1 AS present FROM whoop_cycle_steps WHERE step_count IS NOT NULL AND user_id = ? LIMIT 1",
  );
  return hasNativeSteps ? "whoop" : "apple_health";
}

export function getLatestSteps(userId: number, source: StepsSource = "auto"): StepsRow | null {
  const resolved = resolveStepsSource(userId, source);
  if (resolved === "whoop" && !nativeTableAvailable(userId)) return null;
  const row = resolved === "whoop"
    ? forUser(userId).get<StepsRow>(
      `SELECT ${WHOOP_COLUMNS} FROM whoop_cycle_steps
       WHERE step_count IS NOT NULL AND user_id = ?
       ORDER BY date DESC, cycle_start DESC, cycle_id DESC LIMIT 1`,
    )
    : forUser(userId).get<StepsRow>(
      `SELECT ${APPLE_COLUMNS} FROM daily_steps
       WHERE source = 'apple_health' AND user_id = ? ORDER BY date DESC LIMIT 1`,
    );
  return row ? (resolved === "whoop" ? withPartial(row) : row) : null;
}

export function getPreviousSteps(userId: number, source: StepsSource = "auto"): StepsRow | null {
  const resolved = resolveStepsSource(userId, source);
  if (resolved === "whoop" && !nativeTableAvailable(userId)) return null;
  const row = resolved === "whoop"
    ? forUser(userId).get<StepsRow>(
      `SELECT ${WHOOP_COLUMNS} FROM whoop_cycle_steps
       WHERE step_count IS NOT NULL AND user_id = ?
       ORDER BY date DESC, cycle_start DESC, cycle_id DESC LIMIT 1 OFFSET 1`,
    )
    : forUser(userId).get<StepsRow>(
      `SELECT ${APPLE_COLUMNS} FROM daily_steps
       WHERE source = 'apple_health' AND user_id = ? ORDER BY date DESC LIMIT 1 OFFSET 1`,
    );
  return row ? (resolved === "whoop" ? withPartial(row) : row) : null;
}

/** Latest and previous steps from a single resolved source and one query. */
export function getStepsPair(userId: number, source: StepsSource = "auto", through?: string): [StepsRow | null, StepsRow | null] {
  const resolved = resolveStepsSource(userId, source);
  if (resolved === "whoop" && !nativeTableAvailable(userId)) return [null, null];
  const cutoff = through ? "date <= ? AND " : "";
  const rows = resolved === "whoop"
    ? forUser(userId).all<StepsRow>(
      `SELECT ${WHOOP_COLUMNS} FROM whoop_cycle_steps WHERE step_count IS NOT NULL AND ${cutoff}user_id = ? ORDER BY date DESC, cycle_start DESC, cycle_id DESC LIMIT 2`,
      ...(through ? [through] : []),
    ).map(withPartial)
    : forUser(userId).all<StepsRow>(
      `SELECT ${APPLE_COLUMNS} FROM daily_steps WHERE source = 'apple_health' AND ${cutoff}user_id = ? ORDER BY date DESC LIMIT 2`,
      ...(through ? [through] : []),
    );
  return [rows[0] ?? null, rows[1] ?? null];
}

export function getStepsRange(
  userId: number,
  startDate: string,
  endDate: string,
  source: StepsSource = "auto",
): StepsRow[] {
  const range = dateRangeClause(startDate, endDate);
  const resolved = resolveStepsSource(userId, source);
  if (resolved === "whoop" && !nativeTableAvailable(userId)) return [];
  return resolved === "whoop"
    ? forUser(userId).all<StepsRow>(
      `SELECT ${WHOOP_COLUMNS} FROM whoop_cycle_steps
       WHERE ${range.clause} AND step_count IS NOT NULL AND user_id = ?
       ORDER BY date ASC, cycle_start ASC, cycle_id ASC`,
      ...range.params,
    ).map(withPartial)
    : forUser(userId).all<StepsRow>(
      `SELECT ${APPLE_COLUMNS} FROM daily_steps
       WHERE ${range.clause} AND source = 'apple_health' AND user_id = ? ORDER BY date ASC`,
      ...range.params,
    );
}

export function getStepsTrend(
  userId: number,
  startDate: string,
  endDate: string,
  source: StepsSource = "auto",
): StepsRow[] {
  return getStepsRange(userId, startDate, endDate, source);
}

/** One local day of walking: steps from the resolved source, distance from Apple Health. */
export type DailyMovement = { date: string; steps: number; distance_m: number | null };

/**
 * Steps per local day over a range, summed across WHOOP cycles that share a
 * display date, with Apple Health's walking + running distance where present.
 */
export function getDailyMovementRange(userId: number, startDate: string, endDate: string): DailyMovement[] {
  const byDate = new Map<string, DailyMovement>();
  for (const row of getStepsRange(userId, startDate, endDate, "auto")) {
    const day = byDate.get(row.date);
    if (day) day.steps += row.steps;
    else byDate.set(row.date, { date: row.date, steps: row.steps, distance_m: null });
  }
  const hasDistance = forUser(userId).read((db) =>
    (db.prepare("PRAGMA table_info(daily_steps)").all() as { name: string }[]).some((c) => c.name === "distance_m"),
  );
  if (hasDistance) {
    const range = dateRangeClause(startDate, endDate);
    const rows = forUser(userId).all<{ date: string; distance_m: number }>(
      `SELECT date, distance_m FROM daily_steps
       WHERE ${range.clause} AND source = 'apple_health' AND distance_m IS NOT NULL AND user_id = ?`,
      ...range.params,
    );
    for (const r of rows) {
      const day = byDate.get(r.date);
      if (day) day.distance_m = r.distance_m;
    }
  }
  return [...byDate.values()].sort((a, b) => (a.date < b.date ? -1 : 1));
}
