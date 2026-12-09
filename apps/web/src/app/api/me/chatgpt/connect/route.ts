import { randomInt } from "node:crypto";
import { requireAuth } from "@/lib/auth";
import {
  ChatGptConnectionError,
  loopbackRedirectUri,
  startChatGptConnection,
} from "@/lib/coach/chatgpt-connections";
import { noStore } from "@/lib/coach/chatgpt-status";

export const dynamic = "force-dynamic";

// Start a ChatGPT sign-in for the signed-in user.
//
// Body: { port?: number, consent?: boolean }
//   - port: the 127.0.0.1 port the iPhone app is listening on for the
//     callback. Omitted on the web, where the person pastes the address of
//     the page that fails to load, so any unused port works.
//   - consent: ask ChatGPT to show the plan-usage consent again (after
//     declining it).
// → { authorize_url, redirect_uri, expires_at }
export async function POST(req: Request) {
  try {
    const { user } = await requireAuth(req);
    let body: { port?: unknown; consent?: unknown } = {};
    try {
      const text = await req.text();
      if (text) body = JSON.parse(text) as typeof body;
    } catch {
      return Response.json({ ok: false, code: "invalid_request" }, { status: 400, headers: noStore });
    }
    if (body === null || typeof body !== "object" ||
      (body.port !== undefined && typeof body.port !== "number") ||
      (body.consent !== undefined && typeof body.consent !== "boolean")) {
      return Response.json({ ok: false, code: "invalid_request" }, { status: 400, headers: noStore });
    }
    let redirectUri: string;
    try {
      redirectUri = loopbackRedirectUri(typeof body.port === "number" ? body.port : randomInt(49152, 65536));
    } catch {
      return Response.json({ ok: false, code: "invalid_request" }, { status: 400, headers: noStore });
    }
    try {
      const started = startChatGptConnection(user.id, redirectUri, body.consent === true);
      return Response.json({
        ok: true,
        authorize_url: started.authorizeUrl,
        redirect_uri: started.redirectUri,
        expires_at: new Date(started.expiresAt).toISOString(),
      }, { headers: noStore });
    } catch (error) {
      if (error instanceof ChatGptConnectionError) {
        return Response.json({ ok: false, code: "unavailable" }, { status: 503, headers: noStore });
      }
      throw error;
    }
  } catch (error) {
    if (error instanceof Response) return error;
    throw error;
  }
}
