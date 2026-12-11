// Device vocabulary shared by the db layer, the API and (later) the clients.
// Pure: no DB, no `server-only`, so tests and client code may import it.
//
// One MAIN device supplies a user's daily metrics (sleep, recovery/readiness,
// HRV, resting HR, strain). Every other connected device only adds workouts.
// Per-metric source picking is deliberately not supported.

/** Devices that can be the main (daily-metrics) device. */
export const PRIMARY_DEVICES = ["whoop", "oura", "apple_health", "garmin"] as const;
export type PrimaryDevice = (typeof PRIMARY_DEVICES)[number];

/** Every device the dashboard knows about. */
export const DEVICE_IDS = ["whoop", "garmin", "apple_health", "oura"] as const;
export type DeviceId = (typeof DEVICE_IDS)[number];

export const DEVICE_LABELS: Record<DeviceId, string> = {
  whoop: "Whoop",
  garmin: "Garmin",
  apple_health: "Apple Health",
  oura: "Oura",
};

/**
 * Which HRV statistic a device's `hrv` numbers are. Whoop, Oura and Garmin
 * (overnight HRV, the nightly average of RMSSD) report RMSSD; Apple Watch
 * reports SDNN. The two are different statistics on
 * different scales (SDNN is typically larger), so they must not be compared
 * across devices or against RMSSD norms.
 */
export type HrvMetric = "rmssd" | "sdnn";

export function hrvMetricFor(device: PrimaryDevice | null): HrvMetric | null {
  if (device === null) return null;
  return device === "apple_health" ? "sdnn" : "rmssd";
}

export function isPrimaryDevice(value: unknown): value is PrimaryDevice {
  return typeof value === "string" && (PRIMARY_DEVICES as readonly string[]).includes(value);
}

export function canBeMainDevice(id: DeviceId): id is PrimaryDevice {
  return isPrimaryDevice(id);
}

/**
 * Apple and Garmin have no recovery, strain or sleep performance of Whoop's
 * kind, so Coach calculates its own for both, the same way
 * (lib/scores/coach-scores.ts). Every screen that headlines one shows the
 * device's note; null for Whoop, whose scores are its own.
 */
export const APPLE_SCORE_NOTE = "Calculated by Coach from Apple Health.";
export const GARMIN_SCORE_NOTE = "Calculated by Coach from Garmin.";

export function scoreNoteFor(device: PrimaryDevice | null | undefined): string | null {
  if (device === "apple_health") return APPLE_SCORE_NOTE;
  return device === "garmin" ? GARMIN_SCORE_NOTE : null;
}

/**
 * What the Today hero says while Coach cannot yet calculate a recovery score
 * (it needs a few days of the device's own readings); null for Whoop.
 */
export function baselineNoteFor(device: PrimaryDevice | null | undefined): string | null {
  if (device === "apple_health") return "Coach’s recovery score appears after a few days of Apple Watch data.";
  return device === "garmin" ? "Coach’s recovery score appears after a few days of Garmin data." : null;
}
