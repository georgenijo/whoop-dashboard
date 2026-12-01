import { DATA_HEALTH_WINDOWS, parseWindow } from "@/lib/analytics/dataHealth";
import { requireAuth } from "@/lib/auth";
import { isDataHealthEnabled } from "@/lib/data-health-flag";
import { loadDataHealthSummary } from "@/lib/data-health-summary";

export const dynamic = "force-dynamic";

// GET /api/ios/data-health[?window=30|90] — the iOS twin of the web
// `/data-health` page: the same `buildDataHealth` summary (coverage per metric,
// gaps, duplicate/overlap warnings, last sync per source, feature data
// requirements) plus the user's timezone and the selectable windows. An
// unknown `window` falls back to the default, as the web page does.
//
// Off unless DATA_HEALTH=1; when off it 404s before auth or any DB read, so
// the iOS entry point hides exactly when the web nav entry does.
export async function GET(req: Request): Promise<Response> {
  if (!isDataHealthEnabled()) return Response.json({ error: "not_found" }, { status: 404 });

  let userId: number;
  try {
    ({
      user: { id: userId },
    } = await requireAuth(req));
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }

  const window = parseWindow(new URL(req.url).searchParams.get("window") ?? undefined);
  const { summary, tz } = loadDataHealthSummary(userId, window);
  return Response.json(
    { ...summary, tz, windows: DATA_HEALTH_WINDOWS },
    { headers: { "Cache-Control": "no-store, private" } },
  );
}
