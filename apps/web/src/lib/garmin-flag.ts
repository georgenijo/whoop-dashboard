/**
 * Server-side gate for the Garmin Personal API activity source. Off unless
 * `GARMIN=1`; read per call so tests (and a restart with a changed env) see the
 * current value. Flag off = `/api/connectors/garmin` 404s, `/api/sync` never
 * touches Garmin, and the Whoop/HealthKit write paths skip the Garmin overlay,
 * so behavior is identical to a build without the feature.
 */
export function isGarminEnabled(): boolean {
  return process.env.GARMIN === "1";
}
