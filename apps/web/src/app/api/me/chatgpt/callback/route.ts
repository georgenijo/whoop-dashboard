import { requireAuth } from "@/lib/auth";
import { getUserSettings, upsertUserSettings } from "@/lib/db";
import { listChatGptModels } from "@/lib/coach/chatgpt-client";
import { ChatGptConnectionError, finishChatGptConnection } from "@/lib/coach/chatgpt-connections";
import { ChatGptOAuthError } from "@/lib/coach/chatgpt-oauth";
import { forModule } from "@/lib/logger";
import { chatGptConnectionPayload, noStore } from "@/lib/coach/chatgpt-status";
import {
  anthropicProviderEnabled,
  cursorProviderEnabled,
  modelPrefForSelection,
  resolveCoachProvider,
} from "@/lib/coach/provider";

export const dynamic = "force-dynamic";

const log = forModule("coach.chatgpt.callback");

// Finish the signed-in user's pending ChatGPT sign-in.
//
// Body: { callback: string } — the 127.0.0.1 callback address (or its query
// string) that ChatGPT redirected to after approval.
// → { ok: true, result: "connected" | "plan_declined", status, source }
// → { ok: false, code } where code is one of
//     invalid_request, no_pending, invalid_callback, denied,
//     different_account, expired, unavailable
export async function POST(req: Request) {
  try {
    const { user } = await requireAuth(req);
    let callback: unknown;
    try {
      callback = ((await req.json()) as { callback?: unknown } | null)?.callback;
    } catch {
      callback = undefined;
    }
    if (typeof callback !== "string" || !callback.trim()) {
      return Response.json({ ok: false, code: "invalid_request" }, { status: 400, headers: noStore });
    }
    try {
      const result = await finishChatGptConnection(user.id, callback);
      const modelPref = result === "connected" ? await adoptChatGptModel(user.id) : null;
      return Response.json({
        ok: true,
        result,
        ...chatGptConnectionPayload(user.id),
        model_pref: modelPref ?? modelPrefForSelection(resolveCoachProvider(user.id)),
      }, { headers: noStore });
    } catch (error) {
      const code = failureCode(error);
      if (code === "unavailable") {
        log.warn({ user_id: user.id, err: error instanceof Error ? error.message : String(error) }, "ChatGPT connect failed");
      }
      return Response.json({ ok: false, code }, { status: code === "unavailable" ? 503 : 400, headers: noStore });
    }
  } catch (error) {
    if (error instanceof Response) return error;
    throw error;
  }
}

function failureCode(error: unknown): string {
  if (error instanceof ChatGptConnectionError) {
    if (error.reason === "no_pending" || error.reason === "invalid_callback" || error.reason === "different_account") {
      return error.reason;
    }
    return "unavailable";
  }
  if (error instanceof ChatGptOAuthError) {
    switch (error.reason) {
      case "denied": return "denied";
      // Authorization codes are single-use and short-lived.
      case "invalid_grant": return "expired";
      case "invalid_callback": return "invalid_callback";
      default: return "unavailable";
    }
  }
  return "unavailable";
}

/**
 * Someone who connects ChatGPT and has no other working provider should be
 * able to send right away: select the first ChatGPT model the plan offers.
 * An existing working choice is never changed. Returns the new preference.
 */
async function adoptChatGptModel(userId: number): Promise<string | null> {
  const selection = resolveCoachProvider(userId, getUserSettings(userId));
  const usable = selection.provider === "chatgpt" ||
    (selection.provider === "anthropic" && anthropicProviderEnabled(userId)) ||
    (selection.provider === "cursor" && cursorProviderEnabled(userId));
  if (usable) return null;
  try {
    const [first] = await listChatGptModels(userId);
    if (!first) return null;
    const pref = modelPrefForSelection({ provider: "chatgpt", model: first.id });
    upsertUserSettings({ user_id: userId, model_pref: pref });
    return pref;
  } catch (error) {
    log.warn({ user_id: userId, err: error instanceof Error ? error.message : String(error) }, "ChatGPT model list failed after connect");
    return null;
  }
}
