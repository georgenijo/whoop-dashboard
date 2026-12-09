import "server-only";
// Who may spend the operator's shared provider keys (ANTHROPIC_API_KEY,
// CURSOR_API_KEY). Everyone else brings their own credential: a personal
// Anthropic or Cursor key, or their own ChatGPT plan.
//
// COACH_SHARED_KEYS:
//   - unset / "admin" → only the ADMIN_APPLE_SUB account (fails closed when
//                       ADMIN_APPLE_SUB is unset)
//   - "all"           → every signed-in user (single-user installs, local dev)
//   - anything else   → nobody
import { isAdminUser } from "@/lib/admin";
import { getUserById } from "@/lib/db/auth";

export function sharedKeysAllowed(
  userId: number,
  env: Record<string, string | undefined> = process.env,
): boolean {
  const scope = env.COACH_SHARED_KEYS?.trim().toLowerCase() || "admin";
  if (scope === "all") return true;
  if (scope !== "admin") return false;
  const user = getUserById(userId);
  return Boolean(user && isAdminUser(user, env));
}

function sharedKey(name: "ANTHROPIC_API_KEY" | "CURSOR_API_KEY", userId: number): string | null {
  const value = process.env[name]?.trim();
  return value && sharedKeysAllowed(userId) ? value : null;
}

/** The server Anthropic key, if this user may use it. */
export function sharedAnthropicKey(userId: number): string | null {
  return sharedKey("ANTHROPIC_API_KEY", userId);
}

/** The server Cursor key, if this user may use it. */
export function sharedCursorKey(userId: number): string | null {
  return sharedKey("CURSOR_API_KEY", userId);
}
