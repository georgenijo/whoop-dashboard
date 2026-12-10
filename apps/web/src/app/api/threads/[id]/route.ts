import {
  CHAT_THREAD_TITLE_MAX,
  deleteChatThread,
  getChatThreadById,
  getChatThreadContext,
  getChatThreadMessages,
  renameChatThread,
} from "@/lib/db";
import { requireAuth } from "@/lib/auth";

export const dynamic = "force-dynamic";

function parseId(value: string): number | null {
  const id = Number(value);
  return Number.isInteger(id) && id > 0 ? id : null;
}

export async function GET(
  req: Request,
  ctx: { params: Promise<{ id: string }> }
) {
  try {
    const { user } = await requireAuth(req);
    const { id } = await ctx.params;
    const threadId = parseId(id);
    if (threadId == null) {
      return new Response("Invalid thread id", { status: 400 });
    }
    const thread = getChatThreadById(user.id, threadId);
    if (!thread) {
      return new Response("Thread not found", { status: 404 });
    }
    return Response.json({
      thread,
      messages: getChatThreadMessages(user.id, threadId),
      // Issue #608 — null until the thread's first reply.
      context: getChatThreadContext(user.id, threadId),
    });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}

export async function DELETE(
  req: Request,
  ctx: { params: Promise<{ id: string }> }
) {
  try {
    const { user } = await requireAuth(req);
    const { id } = await ctx.params;
    const threadId = parseId(id);
    if (threadId == null) {
      return new Response("Invalid thread id", { status: 400 });
    }
    const ok = deleteChatThread(threadId, user.id);
    if (!ok) {
      return new Response("Thread not found", { status: 404 });
    }
    return new Response(null, { status: 204 });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}

/**
 * Renames a thread: `{ "title": "…" }`. The title is trimmed, its runs of
 * whitespace collapsed, and it must be 1 to CHAT_THREAD_TITLE_MAX characters.
 * Owner-only: another account's thread is a 404, the same as a missing one.
 */
export async function PATCH(
  req: Request,
  ctx: { params: Promise<{ id: string }> }
) {
  try {
    const { user } = await requireAuth(req);
    const { id } = await ctx.params;
    const threadId = parseId(id);
    if (threadId == null) {
      return new Response("Invalid thread id", { status: 400 });
    }
    let body: unknown;
    try {
      body = await req.json();
    } catch {
      return new Response("Invalid JSON body", { status: 400 });
    }
    const raw = (body as { title?: unknown } | null)?.title;
    if (typeof raw !== "string") {
      return new Response("title must be a string", { status: 400 });
    }
    const title = raw.replace(/\s+/g, " ").trim();
    if (title.length === 0 || title.length > CHAT_THREAD_TITLE_MAX) {
      return new Response(
        `title must be 1 to ${CHAT_THREAD_TITLE_MAX} characters`,
        { status: 400 }
      );
    }
    const thread = renameChatThread(threadId, user.id, title);
    if (!thread) {
      return new Response("Thread not found", { status: 404 });
    }
    return Response.json({ thread });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
