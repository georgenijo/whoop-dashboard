import { requireAuth } from "@/lib/auth";
import { isHealthAlertsEnabled } from "@/lib/health-alerts-flag";
import { loadHealthAlerts } from "@/lib/health-alerts";
import {
  alertBadgeCount,
  type HealthAlert,
  type HealthCheck,
} from "@/lib/analytics/healthAlerts";

export const dynamic = "force-dynamic";

// GET /api/ios/health-alerts — the same result the web /alerts page renders,
// computed by the same loader (lib/health-alerts.ts) and rules
// (lib/analytics/healthAlerts.ts). Off unless HEALTH_ALERTS=1; with it off
// this 404s before auth or any DB read, exactly like the web page.

type HealthAlertsResponse = {
  /** Newest date with any Whoop data, or null when there is none. */
  as_of: string | null;
  /** Non-info alerts, matching the web sidebar badge. */
  badge_count: number;
  alerts: HealthAlert[];
  checks: HealthCheck[];
};

export async function GET(req: Request) {
  if (!isHealthAlertsEnabled()) {
    return Response.json({ error: "not_found" }, { status: 404 });
  }
  try {
    const { user } = await requireAuth(req);
    const result = loadHealthAlerts(user.id);
    const body: HealthAlertsResponse = {
      as_of: result.asOf,
      badge_count: alertBadgeCount(result),
      alerts: result.alerts,
      checks: result.checks,
    };
    return Response.json(body);
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
