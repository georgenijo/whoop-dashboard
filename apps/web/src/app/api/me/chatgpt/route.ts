import { requireAuth } from "@/lib/auth";
import { disconnectChatGpt } from "@/lib/coach/chatgpt-connections";
import { chatGptConnectionPayload, noStore } from "@/lib/coach/chatgpt-status";

export const dynamic = "force-dynamic";

// The signed-in user's own ChatGPT plan connection.
// - GET    → { status, source }
// - DELETE → removes the connection made from Coach. The operator's
//            server-file grant (source "server") is managed on the server.
export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    return Response.json(chatGptConnectionPayload(user.id), { headers: noStore });
  } catch (error) {
    if (error instanceof Response) return error;
    throw error;
  }
}

export async function DELETE(req: Request) {
  try {
    const { user } = await requireAuth(req);
    disconnectChatGpt(user.id);
    return Response.json(chatGptConnectionPayload(user.id), { headers: noStore });
  } catch (error) {
    if (error instanceof Response) return error;
    throw error;
  }
}
