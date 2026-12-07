import { isFeatureEnabled } from "@/lib/feature-flags";

/**
 * Server-side gate for the Today home page (`/`). Off unless `TODAY_HOME=1`;
 * read per call so tests (and a restart with a changed env) see the current
 * value. Flag off = the home page renders exactly as before.
 */
export function isTodayHomeEnabled(): boolean {
  return isFeatureEnabled("TODAY_HOME");
}
