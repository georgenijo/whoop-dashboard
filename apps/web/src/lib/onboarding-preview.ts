import "server-only";
import type { User } from "./db";
import { isAdminUser } from "./admin";

/**
 * Whether `/welcome?preview=1` may replay the onboarding without changing
 * anything. Admin only (ADMIN_APPLE_SUB, fail-closed) and only while
 * MULTI_DEVICE is on, because the preview exists to show the device step.
 * Anyone else asking for a preview gets the normal /welcome behaviour: the
 * param is ignored, never an error and never a hint that it exists.
 */
export function canPreviewOnboarding(
  user: Pick<User, "apple_sub">,
  previewParam: string | undefined,
  multiDevice: boolean,
  env: Record<string, string | undefined> = process.env,
): boolean {
  return previewParam === "1" && multiDevice && isAdminUser(user, env);
}
