// Extra per-run metrics read from the stored activity-list item
// (`garmin_activities.raw`). Pure: no DB, no imports, so server code, the Coach
// and client components can share it. Reading `raw` (instead of new columns)
// means every activity already synced shows these without a re-fetch.

export type GarminRunExtras = {
  /** 0-5 */
  aerobic_te: number | null;
  anaerobic_te: number | null;
  /** Humanised, e.g. "Lactate threshold". */
  te_label: string | null;
  /** Humanised, e.g. "Highly improving lactate threshold". */
  aerobic_te_message: string | null;
  anaerobic_te_message: string | null;
  training_load: number | null;
  avg_stride_length_cm: number | null;
  steps: number | null;
  fastest_1k_s: number | null;
  fastest_mile_s: number | null;
  fastest_5k_s: number | null;
  moving_duration_s: number | null;
  elapsed_duration_s: number | null;
  /** Negative = drained. */
  body_battery_delta: number | null;
  /** Garmin's sweat-loss estimate. */
  water_ml: number | null;
  /** Garmin's VO2 max estimate as of this activity. */
  vo2max: number | null;
};

function pos(v: unknown): number | null {
  return typeof v === "number" && Number.isFinite(v) && v > 0 ? v : null;
}

function finite(v: unknown): number | null {
  return typeof v === "number" && Number.isFinite(v) ? v : null;
}

/** "HIGHLY_IMPROVING_LACTATE_THRESHOLD_13" -> "Highly improving lactate
 *  threshold". Garmin appends a numeric message id, which is dropped. Returns
 *  null for anything that is not a non-empty string. */
export function humanizeGarminKey(key: unknown): string | null {
  if (typeof key !== "string") return null;
  const words = key
    .trim()
    .replace(/_\d+$/, "")
    .split("_")
    .filter(Boolean)
    .join(" ")
    .toLowerCase();
  if (!words) return null;
  return words.charAt(0).toUpperCase() + words.slice(1);
}

export function emptyRunExtras(): GarminRunExtras {
  return {
    aerobic_te: null,
    anaerobic_te: null,
    te_label: null,
    aerobic_te_message: null,
    anaerobic_te_message: null,
    training_load: null,
    avg_stride_length_cm: null,
    steps: null,
    fastest_1k_s: null,
    fastest_mile_s: null,
    fastest_5k_s: null,
    moving_duration_s: null,
    elapsed_duration_s: null,
    body_battery_delta: null,
    water_ml: null,
    vo2max: null,
  };
}

/** Extras from a stored `raw` JSON string (or an already-parsed object). Never
 *  throws; a missing or malformed payload yields all-null extras. */
export function parseRunExtras(raw: unknown): GarminRunExtras {
  let o: unknown = raw;
  if (typeof raw === "string") {
    try {
      o = JSON.parse(raw);
    } catch {
      return emptyRunExtras();
    }
  }
  if (!o || typeof o !== "object" || Array.isArray(o)) return emptyRunExtras();
  const r = o as Record<string, unknown>;
  return {
    aerobic_te: pos(r.aerobicTrainingEffect),
    anaerobic_te: pos(r.anaerobicTrainingEffect),
    te_label: humanizeGarminKey(r.trainingEffectLabel),
    aerobic_te_message: humanizeGarminKey(r.aerobicTrainingEffectMessage),
    anaerobic_te_message: humanizeGarminKey(r.anaerobicTrainingEffectMessage),
    training_load: pos(r.activityTrainingLoad),
    avg_stride_length_cm: pos(r.avgStrideLength),
    steps: pos(r.steps),
    fastest_1k_s: pos(r.fastestSplit_1000),
    fastest_mile_s: pos(r.fastestSplit_1609),
    fastest_5k_s: pos(r.fastestSplit_5000),
    moving_duration_s: pos(r.movingDuration),
    elapsed_duration_s: pos(r.elapsedDuration),
    body_battery_delta: finite(r.differenceBodyBattery),
    water_ml: pos(r.waterEstimated),
    vo2max: pos(r.vO2MaxValue),
  };
}

/** True when at least one extra carries a value (drives "render the card?"). */
export function hasRunExtras(e: GarminRunExtras): boolean {
  return Object.values(e).some((v) => v != null);
}
