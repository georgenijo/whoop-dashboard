import { requireAuth } from "@/lib/auth";
import { ChatGptAuthError } from "@/lib/coach/chatgpt-auth";
import { ChatGptRequestError, listChatGptModels } from "@/lib/coach/chatgpt-client";

export const dynamic = "force-dynamic";

const options = { headers: { "Cache-Control": "private, no-store" } };

export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    const models = await listChatGptModels(user.id);
    return Response.json({ status: "ready", models }, options);
  } catch (error) {
    if (error instanceof Response) return error;
    if (error instanceof ChatGptAuthError || error instanceof ChatGptRequestError) {
      const status = error.reason === "not_configured" || error.reason === "reauthorization_required"
        ? error.reason : "unavailable";
      return Response.json({ status, models: [] }, options);
    }
    throw error;
  }
}
