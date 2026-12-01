import { isAdminUser } from "@/lib/admin";
import { requireAuth } from "@/lib/auth";
import { writeFeatureFlagOverride } from "@/lib/db/feature-flags";
import { insertServerLog } from "@/lib/db/server-logs";
import {
  featureFlagState,
  isFeatureFlagKey,
  listFeatureFlags,
} from "@/lib/feature-flags";
import { forModule } from "@/lib/logger";

export const dynamic = "force-dynamic";

const log = forModule("feature-flags");

// Settings → Features. Signed-in (cookie or bearer) AND admin only: the user's
// apple_sub must equal ADMIN_APPLE_SUB (lib/admin.ts, fail-closed). Everyone
// else, including every user when ADMIN_APPLE_SUB is unset, gets the same 404
// on both methods, which is also how the web and iOS clients decide to hide
// the section. Not auth-exempt: the proxy gate still applies.

function notFound(): Response {
  return Response.json({ error: "not_found" }, { status: 404 });
}

function badRequest(error: string): Response {
  return Response.json({ error }, { status: 400 });
}

const OVERRIDE_VALUES = { on: true, off: false, default: null } as const;
type OverrideAction = keyof typeof OVERRIDE_VALUES;

function isOverrideAction(value: unknown): value is OverrideAction {
  return typeof value === "string" && Object.hasOwn(OVERRIDE_VALUES, value);
}

export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    if (!isAdminUser(user)) return notFound();
    return Response.json({ flags: listFeatureFlags() });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}

/**
 * Body: `{ "key": "<FLAG>", "override": "on" | "off" | "default" }`.
 * "default" removes the stored override so the env var applies again.
 * Responds with the flag's new state.
 */
export async function POST(req: Request) {
  try {
    const { user } = await requireAuth(req);
    if (!isAdminUser(user)) return notFound();

    let body: unknown;
    try {
      body = await req.json();
    } catch {
      return badRequest("invalid_json");
    }
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return badRequest("invalid_body");
    }
    const { key, override } = body as { key?: unknown; override?: unknown };
    if (!isFeatureFlagKey(key)) return badRequest("unknown_flag");
    if (!isOverrideAction(override)) return badRequest("invalid_override");

    const before = featureFlagState(key);
    const result = writeFeatureFlagOverride(key, OVERRIDE_VALUES[override]);
    if (!result) {
      return Response.json({ error: "db_unavailable" }, { status: 503 });
    }
    const after = featureFlagState(key);

    const fields = {
      user_id: user.id,
      flag: key,
      action: override,
      previous_override: result.previous,
      new_override: result.next,
      previous_enabled: before.enabled,
      new_enabled: after.enabled,
    };
    log.info(fields, "feature flag override changed");
    // Durable audit row: info-level events are not persisted by the logger,
    // and an admin change to what every user can reach should be.
    // The override is already committed, so an audit-write failure is logged
    // rather than turned into a 500 the client would read as "not saved".
    try {
      insertServerLog({
        level: "info",
        module: "feature-flags",
        message: "feature flag override changed",
        details: JSON.stringify(fields),
        user_id: user.id,
      });
    } catch (err) {
      log.warn({ ...fields, err: String(err) }, "feature flag audit row not written");
    }

    return Response.json({ flag: after });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
