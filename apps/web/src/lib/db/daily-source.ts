import "server-only";
// The single seam between "which device supplies this user's daily metrics"
// and the readers that need them.
//
// One MAIN device supplies sleep, recovery/readiness, HRV, resting HR and
// strain. Whoop's daily tables (`recovery`, `sleep`, `cycles`,
// `daily_summary`) stay exactly as they are; Apple Health has its own
// `apple_*` copies. Every daily reader gets its scoped handle from
// `forDaily(userId)` instead of `forUser(userId)`:
//
//   - main device is Whoop (or MULTI_DEVICE is off): `forDaily` IS `forUser`
//     with the same SQL and bindings, so results are byte-identical.
//   - the main device is Apple Health: the same SQL runs against the `apple_*`
//     tables (same columns as the Whoop ones, see toAppleDailySql), so the
//     readers return Apple rows and never a Whoop row.
//   - the main device is Garmin: same, onto the `garmin_*` tables
//     (toGarminDailySql).
//   - the main device is anything else (Oura, no tables yet), or the user has
//     none: the handle returns no rows, so a user who switched away from Whoop
//     never sees stale Whoop numbers presented as their daily data.
//
// A later source adds a branch to `forDaily` (and its own tables) once; the
// readers do not change. Workouts, steps and every non-daily table keep using
// `forUser` directly: non-main devices still contribute workouts.

import { isFeatureEnabled } from "@/lib/feature-flags";
import { isPrimaryDevice, type PrimaryDevice } from "@/lib/devices";
import { prepareCached, type DB } from "./connection";
import { forUser, type ScopedDb } from "./scoped";
import { upsertUserSettings } from "./user_settings";

function tryGet<T>(db: DB, sql: string, userId: number): T | undefined {
  try {
    return prepareCached(db, sql).get(userId) as T | undefined;
  } catch {
    // Table or column not created yet on a DB openWrite() has not migrated.
    return undefined;
  }
}

/** The raw stored choice, or null. Unrecognised values read as null. */
export function readStoredPrimaryDevice(db: DB, userId: number): PrimaryDevice | null {
  const row = tryGet<{ primary_device: string | null }>(
    db,
    "SELECT primary_device FROM user_settings WHERE user_id = ?",
    userId,
  );
  return isPrimaryDevice(row?.primary_device) ? row.primary_device : null;
}

/** True when the user has a Whoop connection or any Whoop daily row. */
export function hasWhoopFootprint(db: DB, userId: number): boolean {
  const probes = [
    "SELECT 1 AS x FROM integrations WHERE user_id = ? AND provider = 'whoop' LIMIT 1",
    "SELECT 1 AS x FROM recovery WHERE user_id = ? LIMIT 1",
    "SELECT 1 AS x FROM cycles WHERE user_id = ? LIMIT 1",
    "SELECT 1 AS x FROM sleep WHERE user_id = ? LIMIT 1",
    "SELECT 1 AS x FROM daily_summary WHERE user_id = ? LIMIT 1",
  ];
  return probes.some((sql) => tryGet(db, sql, userId) !== undefined);
}

/**
 * Effective main device: the stored choice if any, else 'whoop' when the user
 * has a Whoop connection or Whoop daily rows, else null (no main device yet).
 */
export function resolvePrimaryDevice(db: DB, userId: number): PrimaryDevice | null {
  return readStoredPrimaryDevice(db, userId) ?? (hasWhoopFootprint(db, userId) ? "whoop" : null);
}

/** Effective main device for a user (null = none yet), always user-scoped. */
export function getPrimaryDevice(userId: number): PrimaryDevice | null {
  return forUser(userId).read((db, uid) => resolvePrimaryDevice(db, uid)) ?? null;
}

/**
 * Store the user's main device (`null` clears it back to "inferred"). Callers
 * that take user input must check the device is connected first; see
 * `setMainDevice` in connected-devices.ts.
 */
export function setPrimaryDevice(userId: number, device: PrimaryDevice | null): void {
  upsertUserSettings({ user_id: userId, primary_device: device });
}

/**
 * Where this user's daily metrics come from right now. With MULTI_DEVICE off
 * every user is Whoop-sourced (the pre-multi-device behaviour, no extra
 * query). Null means "no daily source": daily readers return nothing.
 */
export function getDailySource(userId: number): PrimaryDevice | null {
  if (!isFeatureEnabled("MULTI_DEVICE")) return "whoop";
  // A missing database falls through as Whoop: forUser returns no rows then
  // anyway, and this keeps cold-start behaviour identical to the old path.
  const resolved = forUser(userId).read((db, uid) => ({ device: resolvePrimaryDevice(db, uid) }));
  return resolved ? resolved.device : "whoop";
}

/** `getDailySource` for a reader that already holds a handle (multi-table walks). */
export function getDailySourceWithDb(db: DB, userId: number): PrimaryDevice | null {
  return isFeatureEnabled("MULTI_DEVICE") ? resolvePrimaryDevice(db, userId) : "whoop";
}

const NO_DAILY_DATA: ScopedDb = {
  read: () => null,
  all: () => [],
  get: () => undefined,
};

/** Whoop daily table name -> the Apple Health table with the same columns. */
export const APPLE_DAILY_TABLES = {
  recovery: "apple_recovery",
  cycles: "apple_cycles",
  sleep: "apple_sleep",
  daily_summary: "apple_daily_summary",
} as const;

// Only a table that follows FROM or JOIN is renamed, so a column that shares a
// table's name (`sleep.cycles`) and names like `recovery_score` are untouched.
const DAILY_TABLE_REF_RE = /\b(FROM|JOIN)(\s+)(recovery|cycles|sleep|daily_summary)\b/gi;

/** Whoop daily table name -> the Garmin table with the same columns. */
export const GARMIN_DAILY_TABLES = {
  recovery: "garmin_recovery",
  cycles: "garmin_cycles",
  sleep: "garmin_sleep",
  daily_summary: "garmin_daily_summary",
} as const;

type DailyTableMap = Record<"recovery" | "cycles" | "sleep" | "daily_summary", string>;

function renameDailyTables(sql: string, map: DailyTableMap): string {
  return sql.replace(
    DAILY_TABLE_REF_RE,
    (_m, kw: string, ws: string, table: string) => `${kw}${ws}${map[table.toLowerCase() as keyof DailyTableMap]}`,
  );
}

/**
 * Rewrite a reader's Whoop-table SQL to read the Apple Health daily tables.
 * The Apple tables mirror the Whoop column shapes, so the rest of the
 * statement (columns, `user_id = ?`, dedup subselects) is valid as written.
 */
export function toAppleDailySql(sql: string): string {
  return renameDailyTables(sql, APPLE_DAILY_TABLES);
}

/** The same rewrite onto the Garmin daily tables. */
export function toGarminDailySql(sql: string): string {
  return renameDailyTables(sql, GARMIN_DAILY_TABLES);
}

/**
 * A non-Whoop view of the daily tables. Each statement is rewritten onto the
 * source's tables, then bound to the tenant exactly like `forUser`. No
 * statement here can reach a Whoop daily table. `read()` (a raw handle for
 * multi-table walks, used so far only to probe Whoop-only tables) returns null
 * so nothing can use it to bypass the rewrite.
 */
function renamedDaily(base: ScopedDb, rewrite: (sql: string) => string): ScopedDb {
  return {
    read: () => null,
    all: <T>(sql: string, ...params: unknown[]) => base.all<T>(rewrite(sql), ...params),
    get: <T>(sql: string, ...params: unknown[]) => base.get<T>(rewrite(sql), ...params),
  };
}

/**
 * Scoped handle for the daily tables (recovery, sleep, cycles, daily_summary).
 * Same contract as `forUser`: the trailing `?` is the tenant's user_id.
 */
export function forDaily(userId: number): ScopedDb {
  // forUser validates userId and enforces the user_id placeholder rule.
  const base = forUser(userId);
  const source = getDailySource(userId);
  if (source === "whoop") return base;
  if (source === "apple_health") return renamedDaily(base, toAppleDailySql);
  if (source === "garmin") return renamedDaily(base, toGarminDailySql);
  // Oura gets a branch here when its tables land.
  return NO_DAILY_DATA;
}
