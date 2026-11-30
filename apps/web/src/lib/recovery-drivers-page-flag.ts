/**
 * Server-side gate for the Recovery drivers page (`/recovery/drivers`). Off
 * unless `RECOVERY_DRIVERS_PAGE=1`; read per call so tests (and a restart with
 * a changed env) see the current value. Flag off = the page 404s before any
 * auth or DB read of its own (the shared proxy and layout still run, as for
 * any unknown path), and the `/recovery` drivers card renders no link to it.
 */
export function isRecoveryDriversPageEnabled(): boolean {
  return process.env.RECOVERY_DRIVERS_PAGE === "1";
}
