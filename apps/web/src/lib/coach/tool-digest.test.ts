import { describe, expect, it } from "vitest";
import { digestField, digestTool, toolRange } from "./tool-digest";

const range = { start_date: "2026-12-01", end_date: "2026-12-08" };

describe("toolRange", () => {
  it("reads a valid range and rejects anything else", () => {
    expect(toolRange(range)).toEqual({ start: "2026-12-01", end: "2026-12-08" });
    expect(toolRange({ start_date: "2026-12-01" })).toBeUndefined();
    expect(toolRange({ start_date: "yesterday", end_date: "today" })).toBeUndefined();
    expect(toolRange(null)).toBeUndefined();
    expect(toolRange("x")).toBeUndefined();
  });
});

describe("digestTool", () => {
  it("strain", () => {
    const rows = [
      { date: "2026-12-04", strain: 8.04, kilojoule: 1, avg_hr: 1, max_hr: 1 },
      { date: "2026-12-05", strain: 16, kilojoule: 1, avg_hr: 1, max_hr: 1 },
      { date: "2026-12-06", strain: 20.5, kilojoule: 1, avg_hr: 1, max_hr: 1 },
      { date: "2026-12-07", strain: null, kilojoule: 1, avg_hr: 1, max_hr: 1 },
    ];
    const d = digestTool("query_strain", range, rows);
    expect(d?.range).toEqual({ start: "2026-12-01", end: "2026-12-08" });
    expect(d?.summary).toBe("Averaged 14.8. Highest 20.5 on Dec 6, two days above 15.");
    expect(d?.series).toEqual({
      label: "Strain",
      unit: null,
      points: [
        { date: "2026-12-04", value: 8 },
        { date: "2026-12-05", value: 16 },
        { date: "2026-12-06", value: 20.5 },
      ],
    });
  });

  it("recovery", () => {
    const rows = [
      { date: "2026-12-02", recovery_score: 31, hrv: 40 },
      { date: "2026-12-05", recovery_score: 67, hrv: 60 },
      { date: "2026-12-08", recovery_score: 88, hrv: null },
    ];
    const d = digestTool("query_recovery", range, rows);
    expect(d?.summary).toBe(
      "Averaged 62%. Lowest 31% on Dec 2, highest 88% on Dec 8. HRV averaged 50 ms.",
    );
    expect(d?.series?.unit).toBe("%");
  });

  it("sleep", () => {
    const h = 3_600_000;
    const rows = [
      { date: "2026-12-02", light_ms: 4 * h, deep_ms: 1 * h, rem_ms: 1.5 * h, performance: 80 },
      { date: "2026-12-03", light_ms: 5 * h, deep_ms: 1.5 * h, rem_ms: 2 * h, performance: 90 },
    ];
    const d = digestTool("query_sleep", range, rows);
    expect(d?.summary).toBe(
      "Averaged 7h 30m asleep, sleep performance 85%. Shortest night 6h 30m on Dec 2.",
    );
    expect(d?.series?.points[0]).toEqual({ date: "2026-12-02", value: 6.5 });
    expect(d?.series?.unit).toBe("h");
  });

  it("workouts by sport, with no distances", () => {
    const rows = [
      { date: "2026-12-01", sport: "Running", duration_sec: 3600, strain: 12.3, distance_m: 9000 },
      { date: "2026-12-02", sport: "Running", duration_sec: 1800, strain: 9, distance_m: 5000 },
      { date: "2026-12-03", sport: "Walking", duration_sec: 1200, strain: 4 },
      { date: "2026-12-04", sport: "Weightlifting", duration_sec: 3000, strain: 13.7 },
    ];
    const d = digestTool("query_workouts", range, { rows, _meta: { total_count: 4 } });
    expect(d?.summary).toBe(
      "2 runs, 1 walk and 1 weightlifting workout, 2h 40m in total. Hardest was weightlifting at strain 13.7 on Dec 4.",
    );
    expect(d?.summary).not.toMatch(/mi\b|km|distance/i);
    expect(d?.series).toBeUndefined();
  });

  it("grouped workouts", () => {
    const d = digestTool("query_workouts", range, {
      periods: [{ period: "2026-11", workouts: 3 }, { period: "2026-12", workouts: 2 }],
      _meta: { group_by: "month", total_workouts: 5 },
    });
    expect(d?.summary).toBe("5 workouts across 2 months.");
  });

  it("food with no meals logged", () => {
    const days = Array.from({ length: 3 }, (_, i) => ({
      date: `2026-11-${26 + i}`,
      target: { kcal: i === 2 ? 3366 : 1550 },
      totals: { kcal: 0 },
      meals: [],
    }));
    const d = digestTool(
      "query_food",
      { start_date: "2026-11-26", end_date: "2026-12-10" },
      { profile: null, days },
    );
    expect(d?.summary).toBe(
      "No meals logged in these 15 days. Targets ran 1,550 to 3,366 kcal with training.",
    );
    expect(d?.series).toBeUndefined();
  });

  it("food with meals logged", () => {
    const days = [
      { date: "2026-12-01", target: { kcal: 2150, protein_g: 170 }, totals: { kcal: 1800, protein_g: 140 }, meals: [{}, {}] },
      { date: "2026-12-02", target: { kcal: 2150, protein_g: 170 }, totals: { kcal: 1880, protein_g: 144 }, meals: [{}] },
      { date: "2026-12-03", target: { kcal: 2150, protein_g: 170 }, totals: { kcal: 0 }, meals: [] },
    ];
    const d = digestTool(
      "query_food",
      { start_date: "2026-12-01", end_date: "2026-12-03" },
      { profile: {}, days },
    );
    expect(d?.summary).toBe(
      "Logged 3 meals on 2 of 3 days, averaging 1,840 kcal against 2,150 targeted. Protein averaged 142 g of 170.",
    );
    expect(d?.series).toEqual({
      label: "Eaten",
      unit: "kcal",
      points: [
        { date: "2026-12-01", value: 1800, note: "of 2,150" },
        { date: "2026-12-02", value: 1880, note: "of 2,150" },
      ],
    });
  });

  it("steps, naps, journal, plans, scheduled workouts", () => {
    expect(
      digestTool("query_steps", range, {
        rows: [
          { date: "2026-12-01", steps: 8000 },
          { date: "2026-12-02", steps: 12000 },
        ],
      })?.summary,
    ).toBe("Averaged 10,000 steps a day. Most was 12,000 on Dec 2.");
    expect(
      digestTool("query_naps", range, [{ date: "2026-12-01", duration_ms: 3_600_000 }])?.summary,
    ).toBe("1 nap, 1h in total.");
    expect(digestTool("query_journal", range, [{ date: "2026-12-01" }, { date: "2026-12-02" }])?.summary).toBe(
      "2 journal entries.",
    );
    expect(
      digestTool("query_workout_plans", {}, [{ title: "Base", is_active: true }, { title: "Old", is_active: false }])
        ?.summary,
    ).toBe("2 saved plans, active: Base.");
    expect(digestTool("list_scheduled_workouts", range, { rows: [{ date: "2026-12-03" }] })?.summary).toBe(
      "1 scheduled workout.",
    );
  });

  it("daily snapshot", () => {
    const d = digestTool("query_daily_snapshot", range, {
      recovery: [{ date: "2026-12-01", recovery_score: 60 }],
      sleep: [{ date: "2026-12-01", light_ms: 7 * 3_600_000 }],
      strain: [{ date: "2026-12-01", strain: 10 }],
      workouts: { rows: [{ date: "2026-12-01" }] },
      steps: { rows: [] },
    });
    expect(d?.summary).toBe("Recovery averaged 60%, sleep 7h, strain 10, 1 workout.");
  });

  it("derives the range from the data when the input has none", () => {
    const d = digestTool("query_strain", {}, [
      { date: "2026-12-03", strain: 5 },
      { date: "2026-12-01", strain: 7 },
    ]);
    expect(d?.range).toEqual({ start: "2026-12-01", end: "2026-12-03" });
  });

  it("handles empty arrays and nulls", () => {
    expect(digestTool("query_strain", range, [])?.summary).toBe("No strain recorded in this range.");
    expect(digestTool("query_recovery", range, [{ date: "2026-12-01", recovery_score: null }])?.series).toBeUndefined();
    expect(digestTool("query_food", range, { profile: null, days: [] })?.summary).toBe(
      "No meals logged in these 8 days.",
    );
  });

  it("returns range only for truncated captures, errors and action tools", () => {
    expect(digestTool("query_strain", range, { _truncated: true, size_chars: 99999 })).toEqual({
      range: { start: "2026-12-01", end: "2026-12-08" },
    });
    expect(digestTool("query_strain", range, { error: "bad" })).toEqual({
      range: { start: "2026-12-01", end: "2026-12-08" },
    });
    expect(digestTool("log_food", { meal: "lunch" }, { success: true })).toBeNull();
    expect(digestTool("trigger_whoop_sync", {}, { success: true })).toBeNull();
    expect(digestTool("save_workout_plan", {}, { success: true })).toBeNull();
  });

  it("caps series at 120 points and keeps the latest", () => {
    const rows = Array.from({ length: 150 }, (_, i) => ({
      date: new Date(Date.UTC(2026, 0, 1 + i)).toISOString().slice(0, 10),
      strain: i % 20,
    }));
    const d = digestTool("query_strain", {}, rows);
    expect(d?.series?.points).toHaveLength(120);
    expect(d?.series?.points.at(-1)?.date).toBe(rows[149].date);
    expect(d?.series?.points[0].date).toBe(rows[30].date);
  });

  it("never throws on garbage", () => {
    const garbage = [undefined, null, 0, "x", [], {}, [null, 1, "a"], { rows: "no" }, { days: [null] }, { periods: [1] }];
    for (const name of ["query_strain", "query_recovery", "query_sleep", "query_workouts", "query_food", "query_steps", "query_daily_snapshot", "nope"]) {
      for (const input of garbage) {
        for (const response of garbage) {
          expect(() => digestTool(name, input, response)).not.toThrow();
        }
      }
    }
    const cyclic: Record<string, unknown> = {};
    cyclic.self = cyclic;
    expect(() => digestField("query_strain", cyclic, cyclic)).not.toThrow();
  });
});
