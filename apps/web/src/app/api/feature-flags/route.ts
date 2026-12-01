import { isAdminUser } from "@/lib/admin";
import { requireAuth } from "@/lib/auth";
import { writeFeatureFlagOverride } from "@/lib/db/feature-flags";
import {
  envFeatureDefault,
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

function allowedOrigins(req: Request): Set<string> {
  const origins = new Set<string>([new URL(req.url).origin]);
  const configured = process.env.PUBLIC_ORIGIN?.trim();
  if (configured) {
    try {
      origins.add(new URL(configured).origin);
    } catch {
      // Malformed PUBLIC_ORIGIN: only the request origin (and Sec-Fetch-Site) apply.
    }
  }
  return origins;
}

/**
 * CSRF guard for cookie-authenticated writes. The session cookie is
 * SameSite=Lax, which still lets a page on a sibling *.georgenijo.com origin
 * (same SITE) send it, so a cookie write must come from this exact origin:
 * the browser-set `Sec-Fetch-Site: same-origin`, or an `Origin` equal to the
 * app's public/request origin. Bearer (iOS) requests carry no ambient
 * credential and are not subject to this.
 */
function isSameOriginWrite(req: Request): boolean {
  const fetchSite = req.headers.get("sec-fetch-site");
  if (fetchSite) return fetchSite === "same-origin";
  const origin = req.headers.get("origin");
  return origin !== null && allowedOrigins(req).has(origin);
}

function isJson(req: Request): boolean {
  const type = req.headers.get("content-type") ?? "";
  return type.split(";")[0].trim().toLowerCase() === "application/json";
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
    const { user, source } = await requireAuth(req);
    if (!isAdminUser(user)) return notFound();
    if (source === "web" && !isSameOriginWrite(req)) {
      return Response.json({ error: "cross_origin" }, { status: 403 });
    }
    if (!isJson(req)) {
      return Response.json({ error: "unsupported_media_type" }, { status: 415 });
    }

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

    // The override and its server_logs audit row commit in one transaction.
    const result = writeFeatureFlagOverride(key, OVERRIDE_VALUES[override], {
      userId: user.id,
      action: override,
      envDefault: envFeatureDefault(key),
    });
    if (!result) {
      return Response.json({ error: "db_unavailable" }, { status: 503 });
    }
    log.info({ ...result.audit }, "feature flag override changed");

    return Response.json({ flag: featureFlagState(key) });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
