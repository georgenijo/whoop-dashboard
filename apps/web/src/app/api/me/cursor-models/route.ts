import { requireAuth } from "@/lib/auth";
import { latestProviderTurnFailure } from "@/lib/db";
import { currentTurnFailure } from "@/lib/coach/key-acceptance";
import {
  CursorModelCatalogError,
  listCursorModelsForKey,
} from "@/lib/coach/cursor-models";
import {
  MissingCursorKeyError,
  resolveCursorKey,
} from "@/lib/coach/cursor-key";

export const dynamic = "force-dynamic";

export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    // Read-only: why the latest Cursor turn failed, when the user must act
    // (plan out of usage, key rejected). The catalog alone can't tell.
    const recent_failure = latestProviderTurnFailure(user.id, "cursor");

    let key: string;
    try {
      key = resolveCursorKey(user.id).key;
    } catch (error) {
      if (error instanceof MissingCursorKeyError) {
        return Response.json({ status: "not_configured", models: [], recent_failure });
      }
      throw error;
    }

    try {
      const models = await listCursorModelsForKey(key, user.id);
      return Response.json({
        status: "ready",
        models,
        recent_failure: currentTurnFailure(recent_failure, "cursor", key),
      });
    } catch (error) {
      if (error instanceof CursorModelCatalogError) {
        return Response.json({ status: error.reason, models: [], recent_failure });
      }
      throw error;
    }
  } catch (error) {
    if (error instanceof Response) return error;
    throw error;
  }
}
