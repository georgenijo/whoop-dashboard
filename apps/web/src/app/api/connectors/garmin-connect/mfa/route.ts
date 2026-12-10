import { NextResponse } from "next/server";
import { requireAuth } from "@/lib/auth";
import { getConnectState, submitMfaCode } from "@/lib/garmin/connect-web";
import { forModule } from "@/lib/logger";
import { connectErrorResponse, noStore } from "../responses";

export const dynamic = "force-dynamic";

const log = forModule("garmin-connect-route");

/**
 * POST /api/connectors/garmin-connect/mfa: body `{ "code": "123456" }`, the
 * one-time code Garmin asked for after the password step. The pending sign-in
 * is held server-side for a few minutes, scoped to the signed-in user.
 */
export async function POST(req: Request) {
  const auth = await requireAuth(req);
  const userId = auth.user.id;

  let body: { code?: unknown };
  try {
    body = (await req.json()) as typeof body;
  } catch {
    return NextResponse.json({ error: "invalid_json" }, { status: 400, headers: noStore() });
  }
  const code = typeof body.code === "string" ? body.code.replace(/\s+/g, "") : "";
  if (!/^[A-Za-z0-9]{4,12}$/.test(code)) {
    return NextResponse.json(
      { error: "invalid_input", message: "Enter the code Garmin sent you." },
      { status: 400, headers: noStore() },
    );
  }
  try {
    await submitMfaCode({ userId, code });
    return NextResponse.json(
      { provider: "garmin_connect", status: getConnectState(userId), mfa_pending: false },
      { headers: noStore() },
    );
  } catch (err) {
    log.warn({ user_id: userId, code: (err as { code?: string }).code ?? "unexpected" }, "garmin connect mfa failed");
    return connectErrorResponse(err);
  }
}
