import { NextResponse } from "next/server";
import { requireAuth } from "@/lib/auth";
import {
  clearPendingMfa,
  getConnectState,
  hasPendingMfa,
  removeConnectTokens,
  startLogin,
} from "@/lib/garmin/connect-web";
import { forModule } from "@/lib/logger";
import { connectErrorResponse, noStore } from "./responses";

export const dynamic = "force-dynamic";

const log = forModule("garmin-connect-route");

// Garmin Connect (workouts to your watch): signs in to Garmin Connect once with
// the user's email and password and keeps only OAuth tokens, encrypted. The
// password is read from this request body, handed to startLogin and dropped: it
// is never stored, logged or returned. Works with a session cookie or the iOS
// bearer token (requireAuth accepts both). UNOFFICIAL API; see DECISIONS.md.

const MAX_EMAIL = 254;
const MAX_PASSWORD = 256;

function statusBody(userId: number) {
  return {
    provider: "garmin_connect" as const,
    status: getConnectState(userId),
    mfa_pending: hasPendingMfa(userId),
  };
}

/** GET /api/connectors/garmin-connect: connection state. */
export async function GET(req: Request) {
  const auth = await requireAuth(req);
  return NextResponse.json(statusBody(auth.user.id), { headers: noStore() });
}

/**
 * POST /api/connectors/garmin-connect: body `{ "email": "…", "password": "…" }`.
 * Answers `{ status: "connected" }` or `{ status: "needs_mfa" }` (then POST the
 * code to /mfa). A failed sign-in is never retried automatically.
 */
export async function POST(req: Request) {
  const auth = await requireAuth(req);
  const userId = auth.user.id;

  let body: { email?: unknown; password?: unknown };
  try {
    body = (await req.json()) as typeof body;
  } catch {
    return NextResponse.json({ error: "invalid_json" }, { status: 400, headers: noStore() });
  }
  const email = typeof body.email === "string" ? body.email.trim() : "";
  const password = typeof body.password === "string" ? body.password : "";
  if (!email || email.length > MAX_EMAIL || !password || password.length > MAX_PASSWORD) {
    return NextResponse.json(
      { error: "invalid_input", message: "Enter your Garmin Connect email and password." },
      { status: 400, headers: noStore() },
    );
  }

  try {
    const result = await startLogin({ userId, email, password });
    return NextResponse.json(
      { provider: "garmin_connect", status: result.status, mfa_pending: result.status === "needs_mfa" },
      { headers: noStore() },
    );
  } catch (err) {
    // Log the code only: never the request, the email or any Garmin body.
    log.warn({ user_id: userId, code: (err as { code?: string }).code ?? "unexpected" }, "garmin connect sign-in failed");
    return connectErrorResponse(err);
  }
}

/** DELETE /api/connectors/garmin-connect: forget the tokens. Workouts already on Garmin stay there. */
export async function DELETE(req: Request) {
  const auth = await requireAuth(req);
  clearPendingMfa(auth.user.id);
  const removed = removeConnectTokens(auth.user.id);
  return NextResponse.json({ ok: true, removed }, { headers: noStore() });
}
