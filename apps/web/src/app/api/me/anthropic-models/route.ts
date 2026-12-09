import { requireAuth } from "@/lib/auth";
import { latestProviderTurnFailure } from "@/lib/db";
import { MissingApiKeyError, resolveApiKeyForUser } from "@/lib/coach/api-key";
import { currentTurnFailure } from "@/lib/coach/key-acceptance";
import {
  AnthropicModelCatalogError,
  listAnthropicModelsForKey,
} from "@/lib/coach/anthropic-models";

export const dynamic = "force-dynamic";

export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    // Read-only: why the latest Anthropic turn failed, when the user must act
    // (credits exhausted, key rejected mid-conversation).
    let recent_failure = latestProviderTurnFailure(user.id, "anthropic");
    try {
      const { key } = resolveApiKeyForUser(user.id);
      const models = await listAnthropicModelsForKey(key);
      recent_failure = currentTurnFailure(recent_failure, "anthropic", key);
      return Response.json({ status: "ready", models, recent_failure }, {
        headers: { "Cache-Control": "private, no-store" },
      });
    } catch (error) {
      if (error instanceof MissingApiKeyError || error instanceof AnthropicModelCatalogError) {
        return Response.json({
          status: error instanceof MissingApiKeyError ? "not_configured" : error.reason,
          models: [],
          recent_failure,
        }, { headers: { "Cache-Control": "private, no-store" } });
      }
      throw error;
    }
  } catch (error) {
    if (error instanceof Response) return error;
    throw error;
  }
}
