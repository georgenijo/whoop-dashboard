import "server-only";
import { isFeatureEnabled } from "@/lib/feature-flags";

/**
 * `CHART_MARKERS=1` overlays workout / high-strain / journal / big-drop event
 * markers on the /recovery "Recovery score" and "HRV trend" charts. Anything
 * else (unset, "0", "true") is off: no workout or journal reads, and the charts
 * render byte-identical markup.
 */
export function isChartMarkersEnabled(): boolean {
  return isFeatureEnabled("CHART_MARKERS");
}
