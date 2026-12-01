import "server-only";
import type { User } from "./db";

/**
 * Whether `user` is the operator account: their Sign in with Apple subject
 * equals ADMIN_APPLE_SUB. Fails closed — unset or blank env, or a user with
 * no apple_sub, is never admin. Same identity check as
 * /api/admin/webhook/replay.
 */
export function isAdminUser(
  user: Pick<User, "apple_sub">,
  env: Record<string, string | undefined> = process.env,
): boolean {
  const adminSub = env.ADMIN_APPLE_SUB?.trim();
  if (!adminSub) return false;
  return typeof user.apple_sub === "string" && user.apple_sub === adminSub;
}
