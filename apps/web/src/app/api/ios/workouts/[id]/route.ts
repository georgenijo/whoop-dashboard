import { requireAuth } from "@/lib/auth";
import { loadWorkoutDetail } from "@/lib/ios/workout-detail";

export const dynamic = "force-dynamic";

export async function GET(
  req: Request,
  // Next.js 16.2.4: dynamic route params are async (a Promise) — await before use.
  { params }: { params: Promise<{ id: string }> },
) {
  try {
    const { user } = await requireAuth(req);
    const { id } = await params;

    // Unknown id, or another user's workout — the read is tenant-scoped, so
    // cross-tenant ids resolve to nothing. Both map to 404.
    const out = loadWorkoutDetail(user, id);
    if (!out) return Response.json({ error: "Workout not found" }, { status: 404 });
    return Response.json(out);
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
