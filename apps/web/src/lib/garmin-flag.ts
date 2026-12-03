import { isFeatureEnabled } from "@/lib/feature-flags";

/**
 * Server-side gate for the Garmin Personal API activity source. Off unless
 * `GARMIN=1` (or an admin override in Settings -> Features); resolved per call
 * so tests, a restart with a changed env, and a runtime toggle all see the
 * current value. Flag off = `/api/connectors/garmin` 404s, `/api/sync` never
 * touches Garmin, and the Whoop/HealthKit write paths skip the Garmin overlay,
 * so behavior is identical to a build without the feature.
 */
export function isGarminEnabled(): boolean {
  return isFeatureEnabled("GARMIN");
}
