import { requireAuth } from "@/lib/auth";
import { deleteFoodEntry } from "@/lib/db/fuel";
import { noStore } from "@/lib/fuel/request";

export const dynamic = "force-dynamic";

/** DELETE /api/fuel/entries/:id: remove one logged food (swipe to delete). */
export async function DELETE(req: Request, ctx: { params: Promise<{ id: string }> }) {
  try {
    const { user } = await requireAuth(req);
    const { id } = await ctx.params;
    const entryId = Number(id);
    if (!Number.isInteger(entryId) || entryId <= 0) return noStore({ error: "invalid id" }, { status: 400 });
    if (!deleteFoodEntry(user.id, entryId)) return noStore({ error: "not_found" }, { status: 404 });
    return new Response(null, { status: 204 });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
