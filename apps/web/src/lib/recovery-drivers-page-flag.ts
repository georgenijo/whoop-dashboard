import { isFeatureEnabled } from "@/lib/feature-flags";

/**
 * Server-side gate for the Recovery drivers page (`/recovery/drivers`). Off
 * unless `RECOVERY_DRIVERS_PAGE=1`; read per call so tests (and a restart with
 * a changed env) see the current value. Flag off = the page 404s before any
 * auth or DB read of its own, and the `/recovery` drivers card renders no
 * link to it. The proxy's cookie check and the (dashboard) layout's sign-in
 * check still apply, and the layout schedules its usual route log, as for
 * every dashboard page.
 */
export function isRecoveryDriversPageEnabled(): boolean {
  return isFeatureEnabled("RECOVERY_DRIVERS_PAGE");
}
