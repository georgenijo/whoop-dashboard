import { isFeatureEnabled } from "@/lib/feature-flags";

/**
 * Server-side gate for the Environment page (`/environment`). Off unless
 * `ENVIRONMENT_PAGE=1`; read per call so tests (and a restart with a changed
 * env) see the current value. Flag off = route 404s before auth, any DB read
 * or any Open-Meteo request, and the Recovery page renders no link to it.
 */
export function isEnvironmentPageEnabled(): boolean {
  return isFeatureEnabled("ENVIRONMENT_PAGE");
}
