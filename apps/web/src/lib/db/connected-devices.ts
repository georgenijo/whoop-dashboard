import "server-only";
// The "connected devices" read model behind GET /api/me/devices, and the
// validated setter behind PUT. Everything is scoped by user_id.

import {
  DEVICE_IDS,
  DEVICE_LABELS,
  canBeMainDevice,
  hrvMetricFor,
  type HrvMetric,
  type DeviceId,
  type PrimaryDevice,
} from "@/lib/devices";
import { prepareCached, type DB } from "./connection";
import { resolvePrimaryDevice, setPrimaryDevice } from "./daily-source";
import { forUser } from "./scoped";

export type ConnectedDevice = {
  id: DeviceId;
  label: string;
  connected: boolean;
  /** Whether this device may be chosen as the main (daily-metrics) device. */
  can_be_main: boolean;
  is_main: boolean;
  /** Newest date (YYYY-MM-DD) this device has contributed data for, or null. */
  last_data_date: string | null;
};

export type ConnectedDevices = {
  /** The effective main device; null when the user has none yet. */
  main_device: PrimaryDevice | null;
  /**
   * Which HRV statistic the main device's `hrv` values are ("rmssd" for Whoop,
   * "sdnn" for Apple Health), or null with no main device. The two are not
   * comparable. See `hrvMetricFor`.
   */
  hrv_metric: HrvMetric | null;
  devices: ConnectedDevice[];
};

function scalar<T>(db: DB, sql: string, userId: number): T | null {
  try {
    const row = prepareCached(db, sql).get(userId) as { v: T | null } | undefined;
    return row?.v ?? null;
  } catch {
    // Table not created yet on a DB openWrite() has not migrated.
    return null;
  }
}

function maxDate(...dates: (string | null)[]): string | null {
  const present = dates.filter((d): d is string => typeof d === "string" && d.length > 0);
  return present.length ? present.reduce((a, b) => (a >= b ? a : b)) : null;
}

type Probe = { connected: boolean; last_data_date: string | null };

function probeWhoop(db: DB, userId: number): Probe {
  const connected =
    scalar<number>(
      db,
      "SELECT 1 AS v FROM integrations WHERE user_id = ? AND provider = 'whoop' LIMIT 1",
      userId,
    ) !== null;
  const last = maxDate(
    scalar<string>(db, "SELECT MAX(date) AS v FROM recovery WHERE user_id = ?", userId),
    scalar<string>(db, "SELECT MAX(date) AS v FROM cycles WHERE user_id = ?", userId),
    scalar<string>(db, "SELECT MAX(date) AS v FROM sleep WHERE user_id = ?", userId),
  );
  return { connected, last_data_date: last };
}

// The Garmin daily tables (see GARMIN_DAILY_TABLES in daily-source.ts).
const GARMIN_DAILY_PROBE_TABLES = ["garmin_recovery", "garmin_cycles", "garmin_sleep"] as const;

function probeGarmin(db: DB, userId: number): Probe {
  const connected =
    scalar<number>(
      db,
      "SELECT 1 AS v FROM integrations WHERE user_id = ? AND provider = 'garmin' LIMIT 1",
      userId,
    ) !== null;
  const last = maxDate(
    scalar<string>(
      db,
      "SELECT MAX(substr(start_utc, 1, 10)) AS v FROM garmin_activities WHERE user_id = ?",
      userId,
    ),
    scalar<string>(db, "SELECT MAX(calendar_date) AS v FROM garmin_vo2max WHERE user_id = ?", userId),
    ...GARMIN_DAILY_PROBE_TABLES.map((table) =>
      scalar<string>(db, `SELECT MAX(date) AS v FROM ${table} WHERE user_id = ?`, userId),
    ),
  );
  return { connected, last_data_date: last };
}

// The Apple Health daily tables (see APPLE_DAILY_TABLES in daily-source.ts).
const APPLE_DAILY_PROBE_TABLES = ["apple_recovery", "apple_cycles", "apple_sleep"] as const;

// Apple Health has no integrations row: it is "connected" once the phone has
// pushed any HealthKit-sourced row (a HealthKit workout, a daily step count or
// a daily recovery/sleep/activity row).
function probeAppleHealth(db: DB, userId: number): Probe {
  const workoutDate = scalar<string>(
    db,
    "SELECT MAX(date) AS v FROM workouts WHERE source = 'healthkit' AND user_id = ?",
    userId,
  );
  const stepsDate = scalar<string>(
    db,
    "SELECT MAX(date) AS v FROM daily_steps WHERE source = 'apple_health' AND user_id = ?",
    userId,
  );
  const dailyDates = APPLE_DAILY_PROBE_TABLES.map((table) =>
    scalar<string>(db, `SELECT MAX(date) AS v FROM ${table} WHERE user_id = ?`, userId),
  );
  const hasAny =
    scalar<number>(
      db,
      "SELECT 1 AS v FROM workouts WHERE source = 'healthkit' AND user_id = ? LIMIT 1",
      userId,
    ) !== null ||
    scalar<number>(
      db,
      "SELECT 1 AS v FROM daily_steps WHERE source = 'apple_health' AND user_id = ? LIMIT 1",
      userId,
    ) !== null ||
    dailyDates.some((d) => d !== null);
  return { connected: hasAny, last_data_date: maxDate(workoutDate, stepsDate, ...dailyDates) };
}

// No Oura client yet: it never reports connected.
const probeOura = (): Probe => ({ connected: false, last_data_date: null });

/** Every known device for one user, with who is main. Read-only. */
export function getConnectedDevices(userId: number): ConnectedDevices {
  const empty = (): ConnectedDevices => ({
    main_device: null,
    hrv_metric: null,
    devices: DEVICE_IDS.map((id) => ({
      id,
      label: DEVICE_LABELS[id],
      connected: false,
      can_be_main: canBeMainDevice(id),
      is_main: false,
      last_data_date: null,
    })),
  });
  return (
    forUser(userId).read((db, uid) => {
      const main = resolvePrimaryDevice(db, uid);
      const probes: Record<DeviceId, Probe> = {
        whoop: probeWhoop(db, uid),
        garmin: probeGarmin(db, uid),
        apple_health: probeAppleHealth(db, uid),
        oura: probeOura(),
      };
      return {
        main_device: main,
        hrv_metric: hrvMetricFor(main),
        devices: DEVICE_IDS.map((id) => ({
          id,
          label: DEVICE_LABELS[id],
          connected: probes[id].connected,
          can_be_main: canBeMainDevice(id),
          is_main: main === id,
          last_data_date: probes[id].last_data_date,
        })),
      };
    }) ?? empty()
  );
}

export type SetMainDeviceResult =
  | { ok: true; devices: ConnectedDevices }
  | { ok: false; reason: "unknown_device" | "not_main_capable" | "not_connected" };

/**
 * Make `device` the user's main device after checking it is a known,
 * main-capable device that this user has connected. Writes only the caller's
 * own user_settings row.
 */
export function setMainDevice(userId: number, device: unknown): SetMainDeviceResult {
  if (typeof device !== "string" || !(DEVICE_IDS as readonly string[]).includes(device)) {
    return { ok: false, reason: "unknown_device" };
  }
  const id = device as DeviceId;
  if (!canBeMainDevice(id)) return { ok: false, reason: "not_main_capable" };
  const current = getConnectedDevices(userId);
  if (!current.devices.find((d) => d.id === id)?.connected) {
    return { ok: false, reason: "not_connected" };
  }
  setPrimaryDevice(userId, id);
  return { ok: true, devices: getConnectedDevices(userId) };
}
