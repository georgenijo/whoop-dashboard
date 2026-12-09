import "server-only";
import { readFeatureFlagOverride } from "./db/feature-flags";
import { setFeatureFlagOverrideReader } from "./feature-flag-override-hook";

// Let pure modules (lib/analytics/*) see overrides; see feature-flag-override-hook.ts.
setFeatureFlagOverrideReader(readFeatureFlagOverride);

/**
 * Registry of user-facing feature flags that Settings → Features can toggle at
 * runtime. Each flag's default is its env var (on only for the exact string
 * "1", as before); an admin can store an override in app_settings that wins
 * over the env until it is reset. Every `is…Enabled()` gate resolves through
 * `isFeatureEnabled` (or, in DB-free analytics modules, through
 * `runtimeFeatureFlagOverride`), so pages, nav, and API routes pick up a
 * change on the next request with no restart.
 *
 * Operational switches (ENABLE_PUSH_DEBUG, COACH_HONO_API, COACH_KEY_PROBE,
 * COACH_CURSOR_TRANSPORT, WHOOP_REAUTH_PUSH, COACH_FAILURE_ALERTS, …) are
 * deliberately not here: they are deployment config, not product features.
 */

export type FeatureFlagGroup = "page" | "card";

export type FeatureFlagDefinition = {
  /** The env var name; also the flag's stable key in the API. */
  key: string;
  label: string;
  description: string;
  group: FeatureFlagGroup;
};

export const FEATURE_FLAGS = [
  { key: "TRAINING_LOAD", group: "page", label: "Training load", description: "The /load page and its nav entry." },
  { key: "HEALTH_ALERTS", group: "page", label: "Health alerts", description: "The /alerts center, its sidebar entry and badge." },
  { key: "DAY_DETAIL", group: "page", label: "Day detail", description: "The /day/[date] page and links to it." },
  { key: "TODAY_HOME", group: "page", label: "Today home", description: "The Today home page: today's readings and workouts, cleared at midnight, with links to earlier days." },
  { key: "SLEEP_REGULARITY", group: "page", label: "Sleep regularity", description: "The /sleep/regularity page and its link on the Sleep page." },
  { key: "WEEKLY_REVIEW", group: "page", label: "Weekly review", description: "The /weekly page and its nav entry." },
  { key: "YEAR_REVIEW", group: "page", label: "Year in review", description: "The /year page and its link on the Stats page." },
  { key: "HEALTH_REPORT", group: "page", label: "Health report", description: "The printable summary at /report and its nav entries." },
  { key: "DATA_HEALTH", group: "page", label: "Data health", description: "The /data-health page and its nav entry." },
  { key: "BASELINES_PAGE", group: "page", label: "Your baselines", description: "The /baselines page and its nav entry." },
  { key: "RECORDS_PAGE", group: "page", label: "Personal records", description: "The /records page and its nav entry." },
  { key: "PERIOD_COMPARE", group: "page", label: "Period compare", description: "The /compare page and its nav entry." },
  { key: "ENVIRONMENT_PAGE", group: "page", label: "Environment", description: "The /environment page (weather, daylight, air quality) and its link on the Recovery page." },
  { key: "RECOVERY_DRIVERS_PAGE", group: "page", label: "Recovery drivers page", description: "The /recovery/drivers page and its link from the drivers card." },
  { key: "SHARE_CARD", group: "page", label: "Share card", description: "The /share/today snapshot card and its PNG download." },
  { key: "RECOVERY_OUTLOOK", group: "card", label: "Recovery outlook", description: "The outlook card on /recovery." },
  { key: "RECOVERY_CALENDAR", group: "card", label: "Recovery calendar", description: "The calendar card on /recovery." },
  { key: "RECOVERY_DRIVERS", group: "card", label: "Recovery drivers card", description: "The drivers card on /recovery and its Data health row." },
  { key: "CHART_MARKERS", group: "card", label: "Chart markers", description: "Workout, strain, journal and drop markers on the Recovery charts." },
  { key: "STRAIN_TARGET", group: "card", label: "Strain target", description: "Today's strain target card on /strain." },
  { key: "SLEEP_PLAN", group: "card", label: "Sleep plan", description: "Tonight's sleep plan card on /sleep." },
  { key: "MORNING_BRIEF", group: "card", label: "Morning brief", description: "The Today card on the Overview." },
  { key: "SIMILAR_WORKOUTS", group: "card", label: "Similar workouts", description: "The similar-workouts card on a workout and the \"vs usual\" chip." },
  { key: "COMMAND_PALETTE", group: "card", label: "Command palette", description: "The Cmd/Ctrl-K quick-jump palette." },
  { key: "DATA_EXPORT", group: "card", label: "Data export", description: "GET /api/export and the Export my data card in Settings." },
  { key: "GARMIN", group: "card", label: "Garmin activities", description: "Garmin Personal API activities: the connector card in Settings, the sync after each Whoop sync, Garmin sport/distance and run metrics on merged workouts, and the VO2 max trend." },
  { key: "MULTI_DEVICE", group: "card", label: "Multiple devices", description: "One main device (Whoop, Oura or Apple Health) supplies daily metrics; other devices add workouts. Gates /api/me/devices and source-aware daily reads." },
] as const satisfies readonly FeatureFlagDefinition[];

export type FeatureFlagKey = (typeof FEATURE_FLAGS)[number]["key"];

const KEYS: ReadonlySet<string> = new Set(FEATURE_FLAGS.map((f) => f.key));

export function isFeatureFlagKey(value: unknown): value is FeatureFlagKey {
  return typeof value === "string" && KEYS.has(value);
}

type Env = Record<string, string | undefined>;

/** The env default alone: on only for the exact string "1". */
export function envFeatureDefault(key: FeatureFlagKey, env: Env = process.env): boolean {
  return env[key] === "1";
}

/** Effective value: the stored override if there is one, else the env default. */
export function isFeatureEnabled(key: FeatureFlagKey, env: Env = process.env): boolean {
  return readFeatureFlagOverride(key) ?? envFeatureDefault(key, env);
}

export type FeatureFlagState = {
  key: FeatureFlagKey;
  label: string;
  description: string;
  group: FeatureFlagGroup;
  /** What the app is doing right now. */
  enabled: boolean;
  /** Where `enabled` comes from. */
  source: "override" | "env";
  /** What the env var alone would give (the value a reset returns to). */
  env_default: boolean;
  /** The stored override, or null when none is set. */
  override: boolean | null;
};

export function featureFlagState(key: FeatureFlagKey, env: Env = process.env): FeatureFlagState {
  const def = FEATURE_FLAGS.find((f) => f.key === key)!;
  const override = readFeatureFlagOverride(key);
  const envDefault = envFeatureDefault(key, env);
  return {
    key,
    label: def.label,
    description: def.description,
    group: def.group,
    enabled: override ?? envDefault,
    source: override === null ? "env" : "override",
    env_default: envDefault,
    override,
  };
}

export function listFeatureFlags(env: Env = process.env): FeatureFlagState[] {
  return FEATURE_FLAGS.map((f) => featureFlagState(f.key, env));
}
