import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { SyncResult } from "@/lib/sync";

vi.mock("server-only", () => ({}));

// Stub out @/lib/db imports used by tools.ts. The query_* helpers aren't
// exercised here, only addSyncLog + getLastSuccessfulSyncAt.
vi.mock("@/lib/db", () => ({
  addSyncLog: vi.fn(),
  getLastSuccessfulSyncAt: vi.fn(),
  // Unused but re-exported by tools.ts at module load.
  getJournalRange: vi.fn(),
  getStepsRange: vi.fn(),
  getNaps: vi.fn(),
  getRecoveryRange: vi.fn(),
  getSleepRangeRaw: vi.fn(),
  getStrainRange: vi.fn(),
  getUserSettings: vi.fn(),
  getWorkoutsRange: vi.fn(),
  getWorkoutPeriodSummaries: vi.fn(),
  getWorkoutSportsInRange: vi.fn(),
  getWorkoutPlans: vi.fn(),
  saveWorkoutPlan: vi.fn(),
}));

vi.mock("./steps", () => ({
  querySteps: vi.fn(async () => ({ rows: [], _meta: { source: "whoop", refresh: "updated" } })),
  defaultStepsSource: vi.fn(() => "whoop"),
}));

vi.mock("@/lib/sync", () => ({
  runWhoopSync: vi.fn(),
  SYNC_COOLDOWN_MS: 5 * 60 * 1000,
}));

const runGarminSyncMock = vi.fn<(opts: { userId: number }) => Promise<Record<string, unknown>>>(async () => ({
  success: false,
  skipped: "not_connected",
}));
vi.mock("@/lib/garmin/sync", () => ({
  runGarminSync: (opts: { userId: number }) => runGarminSyncMock(opts),
}));

import {
  addSyncLog,
  getJournalRange,
  getLastSuccessfulSyncAt,
  getUserSettings,
  getWorkoutPeriodSummaries,
  getWorkoutPlans,
  getWorkoutSportsInRange,
  getWorkoutsRange,
  saveWorkoutPlan,
  type WorkoutPlan,
} from "@/lib/db";
import { runWhoopSync } from "@/lib/sync";
import { COACH_TOOL_REGISTRY } from "./tool-registry";
import { querySteps } from "./steps";
import {
  captureToolInput,
  chatLogToolSummaries,
  countToolRows,
  executeTool,
  newToolTurnState,
  type ToolDetail,
} from "./tools";

const addSyncLogMock = vi.mocked(addSyncLog);
const getJournalRangeMock = vi.mocked(getJournalRange);
const getLastSuccessfulSyncAtMock = vi.mocked(getLastSuccessfulSyncAt);
const getUserSettingsMock = vi.mocked(getUserSettings);
const getWorkoutsRangeMock = vi.mocked(getWorkoutsRange);
const getWorkoutPeriodSummariesMock = vi.mocked(getWorkoutPeriodSummaries);
const getWorkoutSportsInRangeMock = vi.mocked(getWorkoutSportsInRange);
const getWorkoutPlansMock = vi.mocked(getWorkoutPlans);
const saveWorkoutPlanMock = vi.mocked(saveWorkoutPlan);
const runWhoopSyncMock = vi.mocked(runWhoopSync);

function makeSuccessSyncResult(overrides: Partial<SyncResult> = {}): SyncResult {
  return {
    success: true,
    latest_recovery_date: "2026-05-08",
    latest_sleep_date: "2026-05-07",
    latest_strain_date: "2026-05-08",
    rows_inserted: { recovery: 2, sleep: 1, cycles: 1, workouts: 0 },
    fetched_counts: { recovery: 2, sleep: 1, cycles: 1, workouts: 0 },
    details: {
      window_days: 7,
      fetch_ms: 1234,
      sync_db_ms: 56,
      body_ms: 12,
      fetch_breakdown: {},
      page_counts: {},
      summary_dates: 1,
      sleep_missing_end_skipped: 0,
    },
    ...overrides,
  };
}

function makeErrorSyncResult(overrides: Partial<SyncResult> = {}): SyncResult {
  return {
    success: false,
    error: "upstream 503: temporary failure",
    latest_recovery_date: null,
    latest_sleep_date: null,
    latest_strain_date: null,
    rows_inserted: { recovery: 0, sleep: 0, cycles: 0, workouts: 0 },
    fetched_counts: { recovery: 0, sleep: 0, cycles: 0, workouts: 0 },
    details: {
      window_days: 7,
      fetch_ms: 0,
      sync_db_ms: 0,
      body_ms: 0,
      fetch_breakdown: {},
      page_counts: {},
      summary_dates: 0,
      sleep_missing_end_skipped: 0,
    },
    ...overrides,
  };
}

describe("trigger_whoop_sync tool", () => {
  beforeEach(() => {
    addSyncLogMock.mockReset();
    getLastSuccessfulSyncAtMock.mockReset();
    runWhoopSyncMock.mockReset();
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("short-circuits with skipped=true when last sync is within cooldown window", async () => {
    const lastOk = new Date(Date.now() - 60_000); // 1 minute ago
    getLastSuccessfulSyncAtMock.mockReturnValue(lastOk);
    const turnState = newToolTurnState();

    const result = (await executeTool("trigger_whoop_sync", null, { userId: 1, turnState })) as {
      success: boolean;
      skipped: boolean;
      reason: string;
      last_sync_at: string;
      cooldown_window_seconds: number;
      next_sync_allowed_at: string;
    };

    expect(result.success).toBe(true);
    expect(result.skipped).toBe(true);
    expect(result.reason).toMatch(/cooldown/i);
    expect(result.last_sync_at).toBe(lastOk.toISOString());
    expect(result.cooldown_window_seconds).toBe(300);
    expect(result.next_sync_allowed_at).toBe(
      new Date(lastOk.getTime() + 5 * 60 * 1000).toISOString(),
    );
    expect(runWhoopSyncMock).not.toHaveBeenCalled();
    expect(addSyncLogMock).not.toHaveBeenCalled();
    // Cooldown skips don't count toward the per-turn cap.
    expect(turnState.syncAttempts).toBe(0);
    // Issue #494 — the gate is read for THIS user, never globally.
    expect(getLastSuccessfulSyncAtMock).toHaveBeenCalledWith(1);
  });

  // Issue #494 — the cooldown gate used to read the newest successful
  // sync_logs row for the whole table, so one tenant syncing locked every
  // other tenant out for the window (and disclosed their sync time). The gate
  // now takes a userId; user B must be able to sync right after user A did.
  it("cooldown is per-user: user A's fresh sync does not suppress user B", async () => {
    const userALastOk = new Date(Date.now() - 60_000); // A synced 1 min ago
    getLastSuccessfulSyncAtMock.mockImplementation((userId: number) =>
      userId === 1 ? userALastOk : null,
    );
    runWhoopSyncMock.mockResolvedValue(makeSuccessSyncResult());

    // User A is inside the window → skipped, no sync.
    const aResult = (await executeTool("trigger_whoop_sync", null, {
      userId: 1,
      turnState: newToolTurnState(),
    })) as { skipped?: boolean };
    expect(aResult.skipped).toBe(true);
    expect(runWhoopSyncMock).not.toHaveBeenCalled();

    // User B has no successful sync of their own → runs for real.
    const bResult = await executeTool("trigger_whoop_sync", null, {
      userId: 2,
      turnState: newToolTurnState(),
    });
    expect((bResult as { skipped?: boolean }).skipped).toBeUndefined();
    expect(runWhoopSyncMock).toHaveBeenCalledTimes(1);
    expect(runWhoopSyncMock.mock.calls[0][0]).toMatchObject({ userId: 2 });
    // And B's sync_logs row is stamped to B, not to A.
    expect(addSyncLogMock).toHaveBeenCalledTimes(1);
    expect(addSyncLogMock.mock.calls[0][0].user_id).toBe(2);
  });

  it("writes a sync_logs row with source=coach status=ok on a successful sync", async () => {
    getLastSuccessfulSyncAtMock.mockReturnValue(null);
    const syncResult = makeSuccessSyncResult();
    runWhoopSyncMock.mockResolvedValue(syncResult);
    const turnState = newToolTurnState();

    const result = await executeTool("trigger_whoop_sync", null, { userId: 1, turnState });

    expect(result).toBe(syncResult);
    expect(runWhoopSyncMock).toHaveBeenCalledTimes(1);
    expect(addSyncLogMock).toHaveBeenCalledTimes(1);
    const arg = addSyncLogMock.mock.calls[0][0];
    expect(arg.source).toBe("coach");
    expect(arg.status).toBe("ok");
    expect(arg.user_id).toBe(1);
    expect(arg.error_message).toBeNull();
    expect(arg.recovery_count).toBe(2);
    expect(arg.sleep_count).toBe(1);
    expect(arg.workouts_count).toBe(0);
    expect(turnState.syncAttempts).toBe(1);
  });

  it("writes a sync_logs row with status=error and an error message when runWhoopSync fails", async () => {
    getLastSuccessfulSyncAtMock.mockReturnValue(null);
    const syncResult = makeErrorSyncResult();
    runWhoopSyncMock.mockResolvedValue(syncResult);
    const turnState = newToolTurnState();

    const result = await executeTool("trigger_whoop_sync", null, { userId: 1, turnState });

    expect(result).toBe(syncResult);
    expect(addSyncLogMock).toHaveBeenCalledTimes(1);
    const arg = addSyncLogMock.mock.calls[0][0];
    expect(arg.source).toBe("coach");
    expect(arg.status).toBe("error");
    expect(arg.user_id).toBe(1);
    expect(arg.error_message).toBe("upstream 503: temporary failure");
    // Real attempts (success or failure) count toward the per-turn cap.
    expect(turnState.syncAttempts).toBe(1);
  });

  it("returns already_synced=true on the second call in the same turn without invoking runWhoopSync again", async () => {
    getLastSuccessfulSyncAtMock.mockReturnValue(null);
    runWhoopSyncMock.mockResolvedValue(makeSuccessSyncResult());
    const turnState = newToolTurnState();

    const first = await executeTool("trigger_whoop_sync", null, { userId: 1, turnState });
    expect((first as { success: boolean }).success).toBe(true);
    expect(runWhoopSyncMock).toHaveBeenCalledTimes(1);

    const second = (await executeTool("trigger_whoop_sync", null, { userId: 1, turnState })) as {
      success: boolean;
      already_synced: boolean;
      error: string;
    };

    expect(second.success).toBe(false);
    expect(second.already_synced).toBe(true);
    expect(second.error).toMatch(/already attempted/i);
    expect(runWhoopSyncMock).toHaveBeenCalledTimes(1); // unchanged
  });

  it("still returns the SyncResult to the model when addSyncLog throws", async () => {
    getLastSuccessfulSyncAtMock.mockReturnValue(null);
    const syncResult = makeSuccessSyncResult();
    runWhoopSyncMock.mockResolvedValue(syncResult);
    addSyncLogMock.mockImplementation(() => {
      throw new Error("database is locked");
    });
    const consoleErrorSpy = vi.spyOn(console, "error").mockImplementation(() => {});
    const turnState = newToolTurnState();

    const result = await executeTool("trigger_whoop_sync", null, { userId: 1, turnState });

    expect(result).toBe(syncResult);
    expect(consoleErrorSpy).toHaveBeenCalledWith(
      "[coach] sync_log_write_failed",
      expect.objectContaining({ error: "database is locked", sync_success: true })
    );
  });
});

// Regression for issue #347: the coach claimed workout timestamps were
// unavailable when query_workouts had silently omitted them. start_utc/
// end_utc come straight from json_extract; start_local/end_local are
// derived at the coach-tool boundary using the user's IANA tz.
describe("query_workouts tool — timestamps", () => {
  beforeEach(() => {
    getUserSettingsMock.mockReset();
    getWorkoutsRangeMock.mockReset();
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it("layers start_local/end_local using the user's IANA tz from user_settings", async () => {
    getUserSettingsMock.mockReturnValue({
      user_id: 1,
      anthropic_key: null,
      cursor_key: null,
      model_pref: null,
      coach_effort: null,
      cursor_model_params: {},
      timezone: null,
      monthly_token_cap: null,
      coach_goals: null,
      onboarded_at: null,
      tz: "America/New_York",
      system_prompt: null,
      distance_unit: null,
      primary_device: null,
      updated_at: "2026-05-14T00:00:00.000Z",
    });
    getWorkoutsRangeMock.mockReturnValue({
      rows: [
        {
          id: "w-1",
          date: "2026-05-13",
          sport: "running",
          duration_sec: 2700,
          avg_hr: 150,
          max_hr: 170,
          strain: 12.5,
          kilojoule: 1500,
          distance_m: 5000,
          zone_0_ms: 0,
          zone_1_ms: 0,
          zone_2_ms: 0,
          zone_3_ms: 0,
          zone_4_ms: 0,
          zone_5_ms: 0,
          start_utc: "2026-05-14T01:30:00.000Z",
          end_utc: "2026-05-14T02:15:00.000Z",
        },
      ],
      truncated: false,
      total_count: 1,
    });

    const result = (await executeTool(
      "query_workouts",
      { start_date: "2026-05-13", end_date: "2026-05-13" },
      { userId: 1, turnState: newToolTurnState() },
    )) as { rows: Array<Record<string, unknown>> };

    expect(result.rows).toHaveLength(1);
    const row = result.rows[0];
    expect(row.start_utc).toBe("2026-05-14T01:30:00.000Z");
    expect(row.end_utc).toBe("2026-05-14T02:15:00.000Z");
    // 01:30Z in America/New_York is 21:30 the previous local day (EDT, -04:00).
    expect(row.start_local).toBe("2026-05-13T21:30:00");
    expect(row.end_local).toBe("2026-05-13T22:15:00");
    // Unit unset -> km default, converted from distance_m.
    expect(row.distance_unit).toBe("km");
    expect(row.distance_in_unit).toBe(5);
  });

  it("adds distance_in_unit in miles when the user's distance_unit is mi", async () => {
    getUserSettingsMock.mockReturnValue({
      tz: "UTC",
      distance_unit: "mi",
    } as unknown as ReturnType<typeof getUserSettings>);
    getWorkoutsRangeMock.mockReturnValue({
      rows: [
        { id: "w-1", date: "2026-05-13", distance_m: 16093.44, start_utc: null, end_utc: null },
        { id: "w-2", date: "2026-05-13", distance_m: null, start_utc: null, end_utc: null },
        { id: "w-3", date: "2026-05-13", distance_m: 100, start_utc: null, end_utc: null },
      ] as never,
      truncated: false,
      total_count: 2,
    });

    const result = (await executeTool(
      "query_workouts",
      { start_date: "2026-05-13", end_date: "2026-05-13" },
      { userId: 1, turnState: newToolTurnState() },
    )) as { rows: Array<Record<string, unknown>> };

    expect(result.rows[0].distance_unit).toBe("mi");
    expect(result.rows[0].distance_in_unit).toBe(10);
    expect(result.rows[0].distance_m).toBe(16093.44);
    expect(result.rows[1].distance_in_unit).toBeNull();
    // Enough precision that a pace computed from it stays accurate: 100 m is
    // 0.0621 mi (2-decimal rounding would give 0.06 and a ~3% pace error).
    expect(result.rows[2].distance_in_unit).toBe(0.0621);
  });

  it("falls back to America/New_York when the user has no tz captured yet", async () => {
    getUserSettingsMock.mockReturnValue(null);
    getWorkoutsRangeMock.mockReturnValue({
      rows: [
        {
          id: "w-2",
          date: "2026-05-13",
          sport: "running",
          duration_sec: 1800,
          avg_hr: 140,
          max_hr: 160,
          strain: 10,
          kilojoule: 1000,
          distance_m: null,
          zone_0_ms: 0,
          zone_1_ms: 0,
          zone_2_ms: 0,
          zone_3_ms: 0,
          zone_4_ms: 0,
          zone_5_ms: 0,
          start_utc: "2026-05-13T12:00:00.000Z",
          end_utc: "2026-05-13T12:30:00.000Z",
        },
      ],
      truncated: false,
      total_count: 1,
    });

    const result = (await executeTool(
      "query_workouts",
      { start_date: "2026-05-13", end_date: "2026-05-13" },
      { userId: 1, turnState: newToolTurnState() },
    )) as { rows: Array<Record<string, unknown>> };

    // 12:00Z is 08:00 EDT: the same fallback zone the prompt's "Now:" uses.
    expect(result.rows[0].start_local).toBe("2026-05-13T08:00:00");
    expect(result.rows[0].end_local).toBe("2026-05-13T08:30:00");
  });

  it("returns null start_local/end_local when start_utc/end_utc are missing", async () => {
    getUserSettingsMock.mockReturnValue(null);
    getWorkoutsRangeMock.mockReturnValue({
      rows: [
        {
          id: "w-3",
          date: "2026-05-13",
          sport: "yoga",
          duration_sec: 1800,
          avg_hr: 90,
          max_hr: 110,
          strain: 4,
          kilojoule: 400,
          distance_m: null,
          zone_0_ms: 0,
          zone_1_ms: 0,
          zone_2_ms: 0,
          zone_3_ms: 0,
          zone_4_ms: 0,
          zone_5_ms: 0,
          start_utc: null,
          end_utc: null,
        },
      ],
      truncated: false,
      total_count: 1,
    });

    const result = (await executeTool(
      "query_workouts",
      { start_date: "2026-05-13", end_date: "2026-05-13" },
      { userId: 1, turnState: newToolTurnState() },
    )) as { rows: Array<Record<string, unknown>> };

    expect(result.rows[0].start_local).toBeNull();
    expect(result.rows[0].end_local).toBeNull();
  });
});

describe("query_workouts tool — sport filter and trend mode", () => {
  const opts = () => ({ userId: 7, turnState: newToolTurnState() });
  beforeEach(() => {
    getUserSettingsMock.mockReset();
    getWorkoutsRangeMock.mockReset();
    getWorkoutPeriodSummariesMock.mockReset();
    getWorkoutSportsInRangeMock.mockReset();
    getUserSettingsMock.mockReturnValue({ tz: "UTC", distance_unit: "mi" } as unknown as ReturnType<typeof getUserSettings>);
  });
  afterEach(() => {
    getUserSettingsMock.mockReset();
  });

  it("declares sport and group_by as required nullable inputs for strict tools", () => {
    const tool = COACH_TOOL_REGISTRY.find((t) => t.name === "query_workouts")!;
    const schema = tool.input_schema as { required: string[]; properties: Record<string, unknown> };
    expect(schema.required).toEqual(["start_date", "end_date", "sport", "group_by"]);
    expect(Object.keys(schema.properties)).toEqual(["start_date", "end_date", "sport", "group_by"]);
    expect(tool.description).toMatch(/group_by/);
  });

  it("passes the sport filter through and names the sports in range when nothing matches", async () => {
    getWorkoutsRangeMock.mockReturnValue({ rows: [], truncated: false, total_count: 0 });
    getWorkoutSportsInRangeMock.mockReturnValue(["running", "walking"]);
    const result = (await executeTool(
      "query_workouts",
      { start_date: "2026-01-01", end_date: "2026-12-08", sport: " biking ", group_by: null },
      opts(),
    )) as { _meta: Record<string, unknown> };
    expect(getWorkoutsRangeMock).toHaveBeenCalledWith(7, "2026-01-01", "2026-12-08", "biking");
    expect(result._meta.sport).toBe("biking");
    expect(result._meta.sports_in_range).toEqual(["running", "walking"]);
  });

  it("keeps the old row shape when filters are omitted or null", async () => {
    getWorkoutsRangeMock.mockReturnValue({ rows: [], truncated: false, total_count: 0 });
    await executeTool("query_workouts", { start_date: "2026-01-01", end_date: "2026-01-02" }, opts());
    expect(getWorkoutsRangeMock).toHaveBeenLastCalledWith(7, "2026-01-01", "2026-01-02", null);
    expect(getWorkoutSportsInRangeMock).not.toHaveBeenCalled();
    expect(getWorkoutPeriodSummariesMock).not.toHaveBeenCalled();
  });

  it("points a truncated row read at group_by", async () => {
    getWorkoutsRangeMock.mockReturnValue({ rows: [], truncated: true, total_count: 944 });
    const result = (await executeTool(
      "query_workouts",
      { start_date: "2020-01-01", end_date: "2026-12-08", sport: null, group_by: null },
      opts(),
    )) as { _meta: { note: string } };
    expect(result._meta.note).toMatch(/group_by/);
  });

  it("returns per-period summaries with pace in the user's unit", async () => {
    getWorkoutPeriodSummariesMock.mockReturnValue({
      periods: [
        {
          period: "2026-11",
          sport: "running",
          workouts: 2,
          duration_sec: 4800,
          distance_m: 16093.44,
          paced_duration_sec: 4800,
          paced_distance_m: 16093.44,
          best_pace_s_per_km: 300,
          avg_hr: 154.6,
          max_hr: 180,
          avg_strain: 12.04,
          kilojoule: 2100.4,
          zone_2_ms: 1_200_000,
          zone_4_5_ms: 0,
        },
        {
          period: "2026-11",
          sport: "weightlifting",
          workouts: 1,
          duration_sec: 2400,
          distance_m: null,
          paced_duration_sec: null,
          paced_distance_m: null,
          best_pace_s_per_km: null,
          avg_hr: null,
          max_hr: null,
          avg_strain: null,
          kilojoule: null,
          zone_2_ms: null,
          zone_4_5_ms: 0,
        },
      ],
      total_workouts: 3,
      truncated: false,
    });
    const result = (await executeTool(
      "query_workouts",
      { start_date: "2025-01-01", end_date: "2026-12-08", sport: null, group_by: "month" },
      opts(),
    )) as { periods: Array<Record<string, unknown>>; _meta: Record<string, unknown> };
    expect(getWorkoutPeriodSummariesMock).toHaveBeenCalledWith(7, "2025-01-01", "2026-12-08", "month", null);
    expect(getWorkoutsRangeMock).not.toHaveBeenCalled();
    expect(result.periods[0]).toEqual({
      period: "2026-11",
      sport: "running",
      workouts: 2,
      duration_min: 80,
      distance: 10,
      // 4800 s over 10 mi = 8:00 /mi; 300 s/km = 8:03 /mi.
      avg_pace: "8:00",
      best_pace: "8:03",
      avg_hr: 155,
      max_hr: 180,
      avg_strain: 12,
      kilojoule: 2100,
      zone_2_min: 20,
      zone_4_5_min: 0,
    });
    expect(result.periods[1]).toMatchObject({ sport: "weightlifting", distance: null, avg_pace: null, best_pace: null });
    expect(result._meta).toMatchObject({ group_by: "month", distance_unit: "mi", total_workouts: 3, periods: 2, truncated: false });
    expect(result._meta).not.toHaveProperty("sport");
  });

  it("counts trend periods as rows for the logs", () => {
    expect(countToolRows({ periods: [{}, {}, {}], _meta: {} })).toBe(3);
  });

  it("counts query_food days as rows", () => {
    expect(countToolRows({ profile: null, days: [{}, {}] })).toBe(2);
  });

  it("rejects an unknown group_by and a non-string sport", async () => {
    await expect(
      executeTool("query_workouts", { start_date: "2026-01-01", end_date: "2026-01-02", sport: null, group_by: "year" }, opts()),
    ).rejects.toThrow("group_by");
    await expect(
      executeTool("query_workouts", { start_date: "2026-01-01", end_date: "2026-01-02", sport: 3, group_by: null }, opts()),
    ).rejects.toThrow("sport");
  });
});

// Issue #494 — query_journal used to call getJournalRange(start, end) with no
// tenant at all, so ANY user's coach read the maintainer's journal. The tool
// layer already knows the caller's userId; this asserts it reaches the read.
// The isolation of the SQL itself is proven in src/lib/db/journal.test.ts.
describe("query_journal tool — tenant scoping", () => {
  beforeEach(() => {
    getJournalRangeMock.mockReset();
    getJournalRangeMock.mockReturnValue([]);
  });

  it("passes the calling user's id as the first argument", async () => {
    await executeTool(
      "query_journal",
      { start_date: "2026-05-01", end_date: "2026-05-07" },
      { userId: 2, turnState: newToolTurnState() },
    );

    expect(getJournalRangeMock).toHaveBeenCalledWith(2, "2026-05-01", "2026-05-07");
  });

  it("never reuses another user's id across calls", async () => {
    await executeTool(
      "query_journal",
      { start_date: "2026-05-01", end_date: "2026-05-07" },
      { userId: 1, turnState: newToolTurnState() },
    );
    await executeTool(
      "query_journal",
      { start_date: "2026-05-01", end_date: "2026-05-07" },
      { userId: 2, turnState: newToolTurnState() },
    );

    expect(getJournalRangeMock.mock.calls.map((c) => c[0])).toEqual([1, 2]);
  });
});

describe("chatLogToolSummaries", () => {
  it("computes the digest from the full response, not the truncated capture", () => {
    const rows = Array.from({ length: 400 }, (_, i) => ({
      date: new Date(Date.UTC(2026, 0, 1 + i)).toISOString().slice(0, 10),
      strain: 10,
      pad: "x".repeat(40),
    }));
    const [summary] = chatLogToolSummaries([
      {
        id: "s1",
        name: "query_strain",
        input: { start_date: "2026-01-01", end_date: "2027-02-04" },
        duration_ms: 1,
        rows: 400,
        status: "ok",
        response: rows,
      },
    ]);
    expect(summary.response).toMatchObject({ _truncated: true });
    expect(summary.digest?.summary).toContain("Averaged 10");
    expect(summary.digest?.series?.points).toHaveLength(120);
  });

  it("passes a small array response through verbatim", () => {
    const rows = [{ date: "2026-05-12", recovery_score: 67 }];
    const detail: ToolDetail = {
      id: "recovery-1",
      name: "query_recovery",
      input: { start_date: "2026-05-12", end_date: "2026-05-12" },
      duration_ms: 4,
      rows: 1,
      status: "ok",
      response: rows,
    };

    const [summary] = chatLogToolSummaries([detail]);

    expect(summary.response).toEqual(rows);
  });

  it("replaces oversized array responses with a 5-row preview marker", () => {
    // 200 rows × ~80 chars/row sails past the 12KB cap.
    const rows = Array.from({ length: 200 }, (_, i) => ({
      date: `2026-${String((i % 12) + 1).padStart(2, "0")}-01`,
      recovery_score: i,
      hrv: 50 + i,
      rhr: 45 + (i % 20),
      spo2: 96.5,
      skin_temp: 33.4,
      raw: { score: { recovery_score: i }, note: "padded".repeat(10) },
    }));
    const detail: ToolDetail = {
      id: "recovery-2",
      name: "query_recovery",
      input: { start_date: "2026-01-01", end_date: "2026-12-31" },
      duration_ms: 12,
      rows: rows.length,
      status: "ok",
      response: rows,
    };

    const [summary] = chatLogToolSummaries([detail]);

    expect(summary.response).toMatchObject({
      _truncated: true,
      total_count: 200,
    });
    const preview = (summary.response as { preview: unknown[] }).preview;
    expect(Array.isArray(preview)).toBe(true);
    expect(preview).toHaveLength(5);
  });

  it("omits the response key entirely when the ToolDetail has no response", () => {
    const detail: ToolDetail = {
      id: "recovery-3",
      name: "query_recovery",
      input: {},
      duration_ms: 1,
      rows: null,
      status: "error",
      error: "boom",
    };

    const [summary] = chatLogToolSummaries([detail]);

    expect(summary).not.toHaveProperty("response");
    expect(summary.error).toBe("boom");
  });
});

describe("captureToolInput", () => {
  it("redacts secrets and bounds oversized audit input", () => {
    expect(captureToolInput({ api_key: "secret", date: "2026-08-30" })).toEqual({
      api_key: "[REDACTED]",
      date: "2026-08-30",
    });
    expect(captureToolInput({ prompt: "x".repeat(5_000) })).toMatchObject({
      _truncated: true,
    });
  });
});

describe("save_workout_plan tool", () => {
  beforeEach(() => {
    saveWorkoutPlanMock.mockReset();
    getWorkoutPlansMock.mockReset();
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  const validInput = {
    title: "Push / Pull / Legs",
    tag: "Recovery-tuned",
    description: "Auto-scales load to daily recovery.",
    why: "HRV trend up +8% so volume bumped a set.",
    make_active: true,
    days: [
      {
        name: "Push",
        focus: "Chest · Shoulders · Triceps",
        intensity: "hard",
        exercises: [
          { name: "Barbell Bench Press", scheme: "4 × 5" },
          { name: "Overhead Press", scheme: "4 × 6", note: "tempo" },
        ],
      },
      {
        name: "Rest",
        intensity: "rest",
        exercises: [],
      },
    ],
  };

  function makeStoredPlan(overrides: Partial<WorkoutPlan> = {}): WorkoutPlan {
    return {
      id: 42,
      title: "Push / Pull / Legs",
      tag: "Recovery-tuned",
      description: "Auto-scales load to daily recovery.",
      created_by: "coach",
      is_active: true,
      plan: {
        days: [
          {
            name: "Push",
            focus: "Chest · Shoulders · Triceps",
            intensity: "hard",
            exercises: [
              { name: "Barbell Bench Press", scheme: "4 × 5" },
              { name: "Overhead Press", scheme: "4 × 6", note: "tempo" },
            ],
          },
          { name: "Rest", intensity: "rest", exercises: [] },
        ],
        why: "HRV trend up +8% so volume bumped a set.",
      },
      created_at: "2026-06-21T14:00:00.000Z",
      updated_at: "2026-06-21T14:00:00.000Z",
      ...overrides,
    };
  }

  it("validates input, writes a row, and returns the stored plan", async () => {
    const stored = makeStoredPlan();
    saveWorkoutPlanMock.mockReturnValue(stored);
    const turnState = newToolTurnState();

    const result = (await executeTool("save_workout_plan", validInput, {
      userId: 1,
      turnState,
    })) as { success: true; plan: WorkoutPlan };

    expect(saveWorkoutPlanMock).toHaveBeenCalledTimes(1);
    const [userIdArg, inputArg] = saveWorkoutPlanMock.mock.calls[0];
    expect(userIdArg).toBe(1);
    // Normalized into the SaveWorkoutPlanInput shape: why folded into plan,
    // created_by stamped, make_active carried through.
    expect(inputArg.title).toBe("Push / Pull / Legs");
    expect(inputArg.make_active).toBe(true);
    expect(inputArg.created_by).toBe("coach");
    expect(inputArg.plan.why).toBe("HRV trend up +8% so volume bumped a set.");
    expect(inputArg.plan.days).toHaveLength(2);

    expect(result.success).toBe(true);
    // The executeTool boundary adds `*_local` siblings but keeps every stored
    // field, including the UTC timestamps.
    expect(result.plan).toMatchObject(stored);
    expect(result.plan).toHaveProperty("created_at_local");
  });

  it("dedupes an identical resubmission within the same turn", async () => {
    saveWorkoutPlanMock.mockReturnValue(makeStoredPlan());
    const turnState = newToolTurnState();

    const first = (await executeTool("save_workout_plan", validInput, {
      userId: 1,
      turnState,
    })) as { success: true; plan: WorkoutPlan };
    expect(first.plan.id).toBe(42);

    const second = (await executeTool("save_workout_plan", validInput, {
      userId: 1,
      turnState,
    })) as { success: true; deduped: true; plan_id: number };

    // Second identical submit must NOT insert again.
    expect(saveWorkoutPlanMock).toHaveBeenCalledTimes(1);
    expect(second).toEqual({ success: true, deduped: true, plan_id: 42 });
  });

  it("throws ToolInputError on missing title", async () => {
    const turnState = newToolTurnState();
    await expect(
      executeTool(
        "save_workout_plan",
        { ...validInput, title: "  " },
        { userId: 1, turnState },
      ),
    ).rejects.toThrow(/title is required/i);
    expect(saveWorkoutPlanMock).not.toHaveBeenCalled();
  });

  it("throws ToolInputError on an invalid intensity", async () => {
    const turnState = newToolTurnState();
    await expect(
      executeTool(
        "save_workout_plan",
        {
          title: "Bad",
          days: [{ name: "Day", intensity: "easy", exercises: [{ name: "X", scheme: "1" }] }],
        },
        { userId: 1, turnState },
      ),
    ).rejects.toThrow(/intensity must be one of/i);
  });

  it("keeps the goal, dated phases and guidelines in the saved plan", async () => {
    saveWorkoutPlanMock.mockReturnValue(makeStoredPlan());
    await executeTool(
      "save_workout_plan",
      {
        ...validInput,
        goal: "  Half marathon at 10:00/mi in April ",
        end_date: "2027-04-11",
        phases: [
          { name: "Base", start_date: "2026-12-14", sessions: [{ day: "Push", detail: "4 × 6 min @ 10:45/mi" }] },
          { name: "Build", start_date: "2027-01-11", sessions: [] },
        ],
        guidelines: [{ title: "Taper", detail: "Cut 30–40% over the last 2 weeks." }],
      },
      { userId: 1, turnState: newToolTurnState() },
    );
    const [, inputArg] = saveWorkoutPlanMock.mock.calls[0];
    expect(inputArg.plan.goal).toBe("Half marathon at 10:00/mi in April");
    expect(inputArg.plan.end_date).toBe("2027-04-11");
    expect(inputArg.plan.phases).toEqual([
      { name: "Base", start_date: "2026-12-14", sessions: [{ day: "Push", detail: "4 × 6 min @ 10:45/mi" }] },
      { name: "Build", start_date: "2027-01-11", sessions: [] },
    ]);
    expect(inputArg.plan.guidelines).toEqual([{ title: "Taper", detail: "Cut 30–40% over the last 2 weeks." }]);
  });

  it("leaves empty phases and guidelines out of the saved plan", async () => {
    saveWorkoutPlanMock.mockReturnValue(makeStoredPlan());
    await executeTool("save_workout_plan", { ...validInput, phases: [], guidelines: [] }, { userId: 1, turnState: newToolTurnState() });
    const [, inputArg] = saveWorkoutPlanMock.mock.calls[0];
    expect(inputArg.plan).not.toHaveProperty("phases");
    expect(inputArg.plan).not.toHaveProperty("guidelines");
  });

  it.each([
    ["a phase without a real start date", { phases: [{ name: "Base", start_date: "Dec 14", sessions: [] }] }, /real date/],
    [
      "phases out of order",
      {
        phases: [
          { name: "Build", start_date: "2027-01-11", sessions: [] },
          { name: "Base", start_date: "2026-12-14", sessions: [] },
        ],
      },
      /phases must be in order/,
    ],
    [
      "an end date before the last phase",
      { end_date: "2026-12-01", phases: [{ name: "Base", start_date: "2026-12-14", sessions: [] }] },
      /end_date must be on or after/,
    ],
    ["a session without detail", { phases: [{ name: "Base", start_date: "2026-12-14", sessions: [{ day: "Push" }] }] }, /non-empty day and detail/],
    ["a guideline without a title", { guidelines: [{ detail: "Sleep more" }] }, /non-empty title and detail/],
  ])("throws ToolInputError on %s", async (_label, extra, message) => {
    await expect(
      executeTool("save_workout_plan", { ...validInput, ...extra }, { userId: 1, turnState: newToolTurnState() }),
    ).rejects.toThrow(message);
    expect(saveWorkoutPlanMock).not.toHaveBeenCalled();
  });

  it("throws ToolInputError when a non-rest day has no exercises", async () => {
    const turnState = newToolTurnState();
    await expect(
      executeTool(
        "save_workout_plan",
        { title: "Bad", days: [{ name: "Push", intensity: "hard", exercises: [] }] },
        { userId: 1, turnState },
      ),
    ).rejects.toThrow(/non-rest day must have at least one exercise/i);
  });
});

describe("query_workout_plans tool", () => {
  beforeEach(() => {
    getWorkoutPlansMock.mockReset();
  });

  it("returns the user's plans", async () => {
    const plans: WorkoutPlan[] = [
      {
        id: 1,
        title: "PPL",
        created_by: "coach",
        is_active: true,
        plan: { days: [] },
        created_at: "2026-06-21T00:00:00.000Z",
        updated_at: "2026-06-21T00:00:00.000Z",
      },
    ];
    getWorkoutPlansMock.mockReturnValue(plans);

    const result = await executeTool("query_workout_plans", {}, {
      userId: 7,
      turnState: newToolTurnState(),
    });

    expect(getWorkoutPlansMock).toHaveBeenCalledWith(7);
    // 2026-06-21T00:00Z is 20:00 on 06-20 in the America/New_York fallback.
    expect(result).toEqual([
      {
        ...plans[0],
        created_at_local: "2026-06-20T20:00:00",
        updated_at_local: "2026-06-20T20:00:00",
      },
    ]);
  });
});


describe("query_steps source routing", () => {
  it("keeps every strict tool enum compatible with Anthropic's scalar-type parser", () => {
    function checkEnums(value: unknown): void {
      if (!value || typeof value !== "object") return;
      if (Array.isArray(value)) {
        value.forEach(checkEnums);
        return;
      }
      const schema = value as Record<string, unknown>;
      if (Array.isArray(schema.enum)) {
        expect(typeof schema.type).toBe("string");
        for (const member of schema.enum) {
          expect(schema.type).toBe(member === null ? "null" : typeof member);
        }
      }
      Object.values(schema).forEach(checkEnums);
    }
    COACH_TOOL_REGISTRY.forEach((tool) => checkEnums(tool.input_schema));
  });

  it("defaults to the user's main device and honors an explicit source", async () => {
    const { querySteps, defaultStepsSource } = await import("./steps");
    const opts = { userId: 2, turnState: newToolTurnState() };
    await executeTool("query_steps", { start_date: "2026-09-24", end_date: "2026-09-26" }, opts);
    expect(defaultStepsSource).toHaveBeenLastCalledWith(2);
    expect(querySteps).toHaveBeenLastCalledWith(2, "2026-09-24", "2026-09-26", "whoop", undefined);
    await executeTool("query_steps", { start_date: "2026-09-24", end_date: "2026-09-26", source: null }, opts);
    expect(querySteps).toHaveBeenLastCalledWith(2, "2026-09-24", "2026-09-26", "whoop", undefined);
    await executeTool("query_steps", { start_date: "2026-09-24", end_date: "2026-09-26", source: "apple_health" }, opts);
    expect(querySteps).toHaveBeenLastCalledWith(2, "2026-09-24", "2026-09-26", "apple_health", undefined);
    // An Apple Watch user's default is Apple Health, never a Whoop account they lack;
    // a source the model names still wins.
    vi.mocked(defaultStepsSource).mockReturnValue("apple_health");
    getWorkoutsRangeMock.mockReturnValue({ rows: [], total_count: 0, truncated: false });
    try {
      await executeTool("query_steps", { start_date: "2026-09-24", end_date: "2026-09-26", source: null }, opts);
      expect(querySteps).toHaveBeenLastCalledWith(2, "2026-09-24", "2026-09-26", "apple_health", undefined);
      await executeTool("query_daily_snapshot", { start_date: "2026-09-26", end_date: "2026-09-26" }, opts);
      expect(querySteps).toHaveBeenLastCalledWith(2, "2026-09-26", "2026-09-26", "apple_health", undefined);
      await executeTool("query_steps", { start_date: "2026-09-24", end_date: "2026-09-26", source: "whoop" }, opts);
      expect(querySteps).toHaveBeenLastCalledWith(2, "2026-09-24", "2026-09-26", "whoop", undefined);
    } finally {
      vi.mocked(defaultStepsSource).mockReturnValue("whoop");
    }
  });
  it("rejects unknown sources and oversized upstream requests", async () => {
    const opts = { userId: 2, turnState: newToolTurnState() };
    await expect(executeTool("query_steps", { start_date: "2026-09-24", end_date: "2026-09-26", source: "combined" }, opts)).rejects.toThrow("source");
    await expect(executeTool("query_steps", { start_date: "2020-01-01", end_date: "2026-09-26" }, opts)).rejects.toThrow("366");
  });
});


it("refreshes native steps in a broad daily snapshot too", async () => {
  const { querySteps } = await import("./steps");
  getWorkoutsRangeMock.mockReturnValue({ rows: [], total_count: 0, truncated: false });
  const result = await executeTool("query_daily_snapshot", { start_date: "2026-09-26", end_date: "2026-09-26" }, { userId: 2, turnState: newToolTurnState() });
  expect(querySteps).toHaveBeenLastCalledWith(2, "2026-09-26", "2026-09-26", "whoop", undefined);
  expect(result).toMatchObject({ steps: { rows: [], _meta: { source: "whoop", refresh: "updated" } } });
});

describe("trigger_whoop_sync tool — Garmin pull", () => {
  const garminOk = {
    success: true,
    fetched: 3,
    linked: 1,
    created: 1,
    refreshed: 1,
    hk_merged: 0,
    backfill: false,
    duration_ms: 400,
  };

  beforeEach(() => {
    addSyncLogMock.mockReset();
    getLastSuccessfulSyncAtMock.mockReset();
    runWhoopSyncMock.mockReset();
    runGarminSyncMock.mockReset();
    runGarminSyncMock.mockResolvedValue({ success: false, skipped: "not_connected" });
  });

  it("pulls Garmin after the Whoop sync and reports it", async () => {
    getLastSuccessfulSyncAtMock.mockReturnValue(null);
    const order: string[] = [];
    runWhoopSyncMock.mockImplementation(async () => {
      order.push("whoop");
      return makeSuccessSyncResult();
    });
    runGarminSyncMock.mockImplementation(async () => {
      order.push("garmin");
      return garminOk;
    });
    const result = (await executeTool("trigger_whoop_sync", null, {
      userId: 7,
      turnState: newToolTurnState(),
    })) as Record<string, unknown>;
    expect(order).toEqual(["whoop", "garmin"]);
    expect(runGarminSyncMock).toHaveBeenCalledWith({ userId: 7 });
    expect(result.success).toBe(true);
    expect(result.garmin).toEqual({ success: true, new_activities: 1, linked_to_whoop: 1 });
  });

  it("still pulls Garmin when the Whoop sync is cooldown-skipped", async () => {
    getLastSuccessfulSyncAtMock.mockReturnValue(new Date(Date.now() - 60_000));
    runGarminSyncMock.mockResolvedValue(garminOk);
    const result = (await executeTool("trigger_whoop_sync", null, {
      userId: 1,
      turnState: newToolTurnState(),
    })) as Record<string, unknown>;
    expect(runWhoopSyncMock).not.toHaveBeenCalled();
    expect(result.skipped).toBe(true);
    expect(runGarminSyncMock).toHaveBeenCalledTimes(1);
    expect(result.garmin).toBeDefined();
  });

  it("pulls Garmin at most once per turn", async () => {
    getLastSuccessfulSyncAtMock.mockReturnValue(null);
    runWhoopSyncMock.mockResolvedValue(makeSuccessSyncResult());
    runGarminSyncMock.mockResolvedValue(garminOk);
    const turnState = newToolTurnState();
    await executeTool("trigger_whoop_sync", null, { userId: 1, turnState });
    const second = (await executeTool("trigger_whoop_sync", null, {
      userId: 1,
      turnState,
    })) as Record<string, unknown>;
    expect(runGarminSyncMock).toHaveBeenCalledTimes(1);
    expect(second.garmin).toBeUndefined();
  });

  it("omits garmin for a user without Garmin connected, and flags a dead key", async () => {
    getLastSuccessfulSyncAtMock.mockReturnValue(null);
    runWhoopSyncMock.mockResolvedValue(makeSuccessSyncResult());
    runGarminSyncMock.mockResolvedValueOnce({ ...garminOk, success: false, skipped: "not_connected" });
    const none = (await executeTool("trigger_whoop_sync", null, {
      userId: 1,
      turnState: newToolTurnState(),
    })) as Record<string, unknown>;
    expect(none.garmin).toBeUndefined();

    runGarminSyncMock.mockResolvedValueOnce({ ...garminOk, success: false, skipped: "needs_reauth" });
    const dead = (await executeTool("trigger_whoop_sync", null, {
      userId: 1,
      turnState: newToolTurnState(),
    })) as { garmin?: Record<string, unknown> };
    expect(dead.garmin?.needs_reconnect).toBe(true);
    expect(dead.garmin?.success).toBe(false);
  });
});

// Every tool result crosses executeTool, which adds `<field>_local` beside each
// UTC timestamp in the user's zone. The Anthropic loop, the Cursor prefetch and
// the stdio MCP server all call executeTool, so this is the shared contract.
describe("executeTool local timestamps", () => {
  const stepsRow = {
    date: "2026-11-26",
    steps: 4200,
    cycle_start: "2026-11-26T07:49:03.850Z",
    cycle_end: null,
    updated_at: "2026-11-26T14:14:00.000Z",
    fetched_at: "2026-11-26T14:15:30.000Z",
  };

  beforeEach(() => {
    getUserSettingsMock.mockReset();
    vi.mocked(querySteps).mockReset();
    vi.mocked(querySteps).mockResolvedValue({
      rows: [stepsRow],
      _meta: { source: "whoop", refresh: "updated", fetched_at: "2026-11-26T14:15:30.000Z" },
    } as never);
  });

  const call = (name: string, input: unknown = { start_date: "2026-11-26", end_date: "2026-11-26" }) =>
    executeTool(name, input, { userId: 1, turnState: newToolTurnState() }) as Promise<{
      rows: Array<Record<string, unknown>>;
      _meta: Record<string, unknown>;
    }>;

  it("adds *_local fields to query_steps rows and _meta using the user's tz", async () => {
    getUserSettingsMock.mockReturnValue({ tz: "America/Los_Angeles" } as never);

    const result = await call("query_steps");

    expect(result.rows[0]).toMatchObject({
      cycle_start: "2026-11-26T07:49:03.850Z",
      cycle_start_local: "2026-11-25T23:49:03",
      updated_at_local: "2026-11-26T06:14:00",
      fetched_at_local: "2026-11-26T06:15:30",
      cycle_end: null,
      date: "2026-11-26",
    });
    expect(result.rows[0]).not.toHaveProperty("cycle_end_local");
    expect(result.rows[0]).not.toHaveProperty("date_local");
    expect(result._meta.fetched_at_local).toBe("2026-11-26T06:15:30");
  });

  it("falls back to America/New_York without a stored tz", async () => {
    getUserSettingsMock.mockReturnValue(null);

    const result = await call("query_steps");

    expect(result.rows[0].cycle_start_local).toBe("2026-11-26T02:49:03");
  });

  it("falls back to America/New_York when the settings read throws", async () => {
    getUserSettingsMock.mockImplementation(() => {
      throw new Error("db unavailable");
    });

    const result = await call("query_steps");

    expect(result.rows[0].cycle_start_local).toBe("2026-11-26T02:49:03");
  });

  it("decorates query_daily_snapshot sections without duplicating query_workouts' own fields", async () => {
    getUserSettingsMock.mockReturnValue({ tz: "America/New_York" } as never);
    getWorkoutsRangeMock.mockReturnValue({
      rows: [
        {
          id: "w-1",
          date: "2026-11-26",
          sport: "running",
          start_utc: "2026-11-26T12:00:00.000Z",
          end_utc: "2026-11-26T12:30:00.000Z",
          distance_m: null,
        },
      ],
      truncated: false,
      total_count: 1,
    } as never);

    const snapshot = (await executeTool(
      "query_daily_snapshot",
      { start_date: "2026-11-26", end_date: "2026-11-26" },
      { userId: 1, turnState: newToolTurnState() },
    )) as {
      steps: { rows: Array<Record<string, unknown>> };
      workouts: { rows: Array<Record<string, unknown>> };
    };

    const workout = snapshot.workouts.rows[0];
    expect(workout.start_local).toBe("2026-11-26T07:00:00");
    expect(workout.end_local).toBe("2026-11-26T07:30:00");
    expect(workout).not.toHaveProperty("start_utc_local");
    expect(Object.keys(workout).filter((key) => key === "start_local")).toHaveLength(1);
    expect(snapshot.steps.rows[0].cycle_start_local).toBe("2026-11-26T02:49:03");
  });

  it("keeps the decorated result JSON-serialisable with the UTC fields intact", async () => {
    getUserSettingsMock.mockReturnValue({ tz: "Asia/Kolkata" } as never);

    const parsed = JSON.parse(JSON.stringify(await call("query_steps")));

    expect(parsed.rows[0].cycle_start).toBe("2026-11-26T07:49:03.850Z");
    expect(parsed.rows[0].cycle_start_local).toBe("2026-11-26T13:19:03");
  });

  it("does not decorate errors", async () => {
    getUserSettingsMock.mockReturnValue({ tz: "America/New_York" } as never);

    await expect(call("query_steps", { start_date: "nope", end_date: "2026-11-26" })).rejects.toThrow();
  });
});
