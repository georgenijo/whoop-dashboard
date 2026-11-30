/**
 * Server-side gate for the Recovery drivers page (`/recovery/drivers`). Off
 * unless `RECOVERY_DRIVERS_PAGE=1`; read per call so tests (and a restart with
 * a changed env) see the current value. Flag off = route 404s before auth or
 * any DB read, and the `/recovery` drivers card renders no link to it.
 */
export function isRecoveryDriversPageEnabled(): boolean {
  return process.env.RECOVERY_DRIVERS_PAGE === "1";
}
