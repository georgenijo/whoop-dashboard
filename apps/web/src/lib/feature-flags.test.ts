// @vitest-environment node
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

vi.mock("server-only", () => ({}));

import { closeConnections, openWrite } from "./db/connection";
import { readFeatureFlagOverride, writeFeatureFlagOverride } from "./db/feature-flags";
import {
  FEATURE_FLAGS,
  featureFlagState,
  isFeatureEnabled,
  isFeatureFlagKey,
  listFeatureFlags,
  type FeatureFlagKey,
} from "./feature-flags";
import { isBaselinesPageEnabled } from "./baselines-flag";
import { isChartMarkersEnabled } from "./chart-markers-flag";
import { isDataHealthEnabled } from "./data-health-flag";
import { isDayDetailEnabled } from "./day-detail-flag";
import { isEnvironmentPageEnabled } from "./environment-flag";
import { isHealthAlertsEnabled } from "./health-alerts-flag";
import { isHealthReportEnabled } from "./health-report-flag";
import { isPeriodCompareEnabled } from "./period-compare-flag";
import { isRecordsPageEnabled } from "./records-flag";
import { isRecoveryDriversPageEnabled } from "./recovery-drivers-page-flag";
import { isShareCardEnabled } from "./share-card-flag";
import { isSimilarWorkoutsEnabled } from "./similar-workouts-flag";
import { isSleepRegularityEnabled } from "./sleep-regularity-flag";
import { isTodayHomeEnabled } from "./today-home-flag";
import { isTrainingLoadEnabled } from "./training-load-flag";
import { isWeeklyReviewEnabled } from "./weekly-flag";
import { yearReviewEnabled } from "./year-review-flag";
import { isCommandPaletteEnabled } from "./ui/command-palette-flag";
import { isDataExportEnabled } from "./export/flag";
import { isGarminEnabled } from "./garmin-flag";
import { isRecoveryOutlookEnabled } from "./analytics/recoveryOutlook";
import { isRecoveryCalendarEnabled } from "./analytics/recoveryCalendar";
import { isRecoveryDriversEnabled } from "./analytics/recoveryDrivers";
import { isStrainTargetEnabled } from "./analytics/strainTarget";
import { isSleepPlanEnabled } from "./analytics/sleepPlan";
import { isMorningBriefEnabled } from "./analytics/morningBrief";
import { setFeatureFlagOverrideReader } from "./feature-flag-override-hook";

const GATES: [FeatureFlagKey, () => boolean][] = [
  ["BASELINES_PAGE", isBaselinesPageEnabled],
  ["CHART_MARKERS", isChartMarkersEnabled],
  ["DATA_HEALTH", isDataHealthEnabled],
  ["DAY_DETAIL", isDayDetailEnabled],
  ["ENVIRONMENT_PAGE", isEnvironmentPageEnabled],
  ["HEALTH_ALERTS", isHealthAlertsEnabled],
  ["HEALTH_REPORT", isHealthReportEnabled],
  ["PERIOD_COMPARE", isPeriodCompareEnabled],
  ["RECORDS_PAGE", isRecordsPageEnabled],
  ["RECOVERY_DRIVERS_PAGE", isRecoveryDriversPageEnabled],
  ["SHARE_CARD", isShareCardEnabled],
  ["SIMILAR_WORKOUTS", isSimilarWorkoutsEnabled],
  ["SLEEP_REGULARITY", isSleepRegularityEnabled],
  ["TODAY_HOME", isTodayHomeEnabled],
  ["TRAINING_LOAD", isTrainingLoadEnabled],
  ["WEEKLY_REVIEW", isWeeklyReviewEnabled],
  ["YEAR_REVIEW", yearReviewEnabled],
  ["COMMAND_PALETTE", () => isCommandPaletteEnabled()],
  ["DATA_EXPORT", isDataExportEnabled],
  ["GARMIN", isGarminEnabled],
  // Pure analytics gates: overrides arrive through the globalThis hook that
  // importing lib/feature-flags registers.
  ["RECOVERY_OUTLOOK", () => isRecoveryOutlookEnabled()],
  ["RECOVERY_CALENDAR", () => isRecoveryCalendarEnabled()],
  ["RECOVERY_DRIVERS", () => isRecoveryDriversEnabled()],
  ["STRAIN_TARGET", () => isStrainTargetEnabled()],
  ["SLEEP_PLAN", () => isSleepPlanEnabled()],
  ["MORNING_BRIEF", () => isMorningBriefEnabled()],
];

let dir: string;
let originalDbPath: string | undefined;
const originalEnv: Record<string, string | undefined> = {};

beforeEach(() => {
  originalDbPath = process.env.WHOOP_DB_PATH;
  dir = fs.mkdtempSync(path.join(os.tmpdir(), "feature-flags-"));
  const dbFile = path.join(dir, "whoop_data.db");
  fs.writeFileSync(dbFile, "");
  process.env.WHOOP_DB_PATH = dbFile;
  for (const f of FEATURE_FLAGS) {
    originalEnv[f.key] = process.env[f.key];
    delete process.env[f.key];
  }
  expect(openWrite()).not.toBeNull(); // bootstrap app_settings
});

afterEach(() => {
  closeConnections();
  if (originalDbPath === undefined) delete process.env.WHOOP_DB_PATH;
  else process.env.WHOOP_DB_PATH = originalDbPath;
  for (const f of FEATURE_FLAGS) {
    if (originalEnv[f.key] === undefined) delete process.env[f.key];
    else process.env[f.key] = originalEnv[f.key];
  }
  fs.rmSync(dir, { recursive: true, force: true });
});

describe("feature flag registry", () => {
  it("has unique keys and validates them", () => {
    const keys = FEATURE_FLAGS.map((f) => f.key);
    expect(new Set(keys).size).toBe(keys.length);
    expect(isFeatureFlagKey("TRAINING_LOAD")).toBe(true);
    expect(isFeatureFlagKey("ENABLE_PUSH_DEBUG")).toBe(false);
    expect(isFeatureFlagKey("COACH_HONO_API")).toBe(false);
    expect(isFeatureFlagKey(42)).toBe(false);
  });
});

describe("isFeatureEnabled", () => {
  it("falls back to the env var, on only for exactly '1'", () => {
    expect(isFeatureEnabled("TRAINING_LOAD")).toBe(false);
    for (const v of ["0", "true", "yes", ""]) {
      process.env.TRAINING_LOAD = v;
      expect(isFeatureEnabled("TRAINING_LOAD")).toBe(false);
    }
    process.env.TRAINING_LOAD = "1";
    expect(isFeatureEnabled("TRAINING_LOAD")).toBe(true);
  });

  it("an override on wins over env off, and off wins over env on", () => {
    writeFeatureFlagOverride("TRAINING_LOAD", true);
    expect(isFeatureEnabled("TRAINING_LOAD")).toBe(true);
    process.env.WEEKLY_REVIEW = "1";
    writeFeatureFlagOverride("WEEKLY_REVIEW", false);
    expect(isFeatureEnabled("WEEKLY_REVIEW")).toBe(false);
  });

  it("reset removes the override so the env default applies again", () => {
    process.env.TRAINING_LOAD = "1";
    expect(writeFeatureFlagOverride("TRAINING_LOAD", false)).toMatchObject({ previous: null, next: false, audit: null });
    expect(isFeatureEnabled("TRAINING_LOAD")).toBe(false);
    expect(writeFeatureFlagOverride("TRAINING_LOAD", null)).toMatchObject({ previous: false, next: null });
    expect(readFeatureFlagOverride("TRAINING_LOAD")).toBeNull();
    expect(isFeatureEnabled("TRAINING_LOAD")).toBe(true);
  });

  it("reports state with its source", () => {
    expect(featureFlagState("SHARE_CARD")).toMatchObject({
      enabled: false, source: "env", env_default: false, override: null,
    });
    writeFeatureFlagOverride("SHARE_CARD", true);
    expect(featureFlagState("SHARE_CARD")).toMatchObject({
      enabled: true, source: "override", env_default: false, override: true,
    });
    expect(listFeatureFlags()).toHaveLength(FEATURE_FLAGS.length);
  });

  it("uses the env default when the DB file is missing", () => {
    closeConnections();
    process.env.WHOOP_DB_PATH = path.join(dir, "missing.db");
    process.env.TRAINING_LOAD = "1";
    expect(readFeatureFlagOverride("TRAINING_LOAD")).toBeNull();
    expect(isFeatureEnabled("TRAINING_LOAD")).toBe(true);
  });

  it("ignores a malformed stored value", () => {
    openWrite()!
      .prepare("INSERT INTO app_settings (key, value) VALUES ('feature_flag:DAY_DETAIL', 'yes')")
      .run();
    expect(readFeatureFlagOverride("DAY_DETAIL")).toBeNull();
  });
});

describe("existing flag gates honor overrides", () => {
  it.each(GATES)("%s", (key, gate) => {
    expect(gate()).toBe(false);
    process.env[key] = "1";
    expect(gate()).toBe(true);
    writeFeatureFlagOverride(key, false);
    expect(gate()).toBe(false);
    delete process.env[key];
    writeFeatureFlagOverride(key, true);
    expect(gate()).toBe(true);
    writeFeatureFlagOverride(key, null);
    expect(gate()).toBe(false);
  });
});

describe("audit row atomicity", () => {
  it("writes the override and its audit row together", () => {
    process.env.TRAINING_LOAD = "1";
    const r = writeFeatureFlagOverride("TRAINING_LOAD", false, { userId: 9, action: "off", envDefault: true });
    expect(r?.audit).toEqual({
      user_id: 9, flag: "TRAINING_LOAD", action: "off",
      previous_override: null, new_override: false, previous_enabled: true, new_enabled: false,
    });
    const rows = openWrite()!.prepare("SELECT user_id, module FROM server_logs").all();
    expect(rows).toEqual([{ user_id: 9, module: "feature-flags" }]);
  });

  it("rolls the override back when the audit insert fails", () => {
    openWrite()!.exec("DROP TABLE server_logs");
    expect(() =>
      writeFeatureFlagOverride("TRAINING_LOAD", true, { userId: 9, action: "on", envDefault: false }),
    ).toThrow();
    expect(readFeatureFlagOverride("TRAINING_LOAD")).toBeNull();
  });
});

describe("override hook", () => {
  it("falls back to env when no reader is registered (browser / pure tests)", () => {
    writeFeatureFlagOverride("SLEEP_PLAN", true);
    setFeatureFlagOverrideReader(null);
    try {
      expect(isSleepPlanEnabled({} as NodeJS.ProcessEnv)).toBe(false);
    } finally {
      setFeatureFlagOverrideReader(readFeatureFlagOverride);
    }
    expect(isSleepPlanEnabled({} as NodeJS.ProcessEnv)).toBe(true);
  });
});
