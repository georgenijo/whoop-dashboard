// @vitest-environment node
//
// Mapping of Garmin's daily wellness payloads, from sanitized responses of the
// real Personal API (__fixtures__/daily/).
import { readFileSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import {
  bodyBatteryAtWake,
  buildGarminDays,
  parseBodyBattery,
  parseDailySummaries,
  parseHrvSummaries,
  parseSleepSummaries,
} from "./daily";

const fx = (name: string): unknown =>
  JSON.parse(readFileSync(path.join(__dirname, "__fixtures__", "daily", name), "utf8"));

describe("parseSleepSummaries", () => {
  const nights = parseSleepSummaries(fx("sleep-summaries.json"));

  it("skips the all-null entries Garmin returns for nights without sleep", () => {
    expect(nights.map((n) => n.date)).toEqual(["2026-11-30", "2026-12-01"]);
  });

  it("maps stages, window, score, need and respiration, dated by wake day", () => {
    const n = nights[1];
    expect(n.date).toBe("2026-12-01");
    expect(n).toMatchObject({
      deep_ms: 4_440_000,
      light_ms: 13_440_000,
      rem_ms: 3_960_000,
      awake_ms: 2_460_000,
      score: 71,
      sleep_need_ms: 480 * 60_000,
      respiratory_rate: 17,
      disturbances: 3,
    });
    // The window (start to end), not just the asleep stages.
    expect(n.in_bed_ms).toBe(n.end_ms - n.start_ms);
    expect(n.in_bed_ms).toBeGreaterThanOrEqual(n.deep_ms + n.light_ms + n.rem_ms + n.awake_ms - 1000);
    expect(n.efficiency).toBeCloseTo(((n.deep_ms + n.light_ms + n.rem_ms) / n.in_bed_ms) * 100, 5);
    expect(n.start_local).toMatch(/^2026-1[12]-\d\dT\d\d:\d\d:\d\d$/);
  });

  it("rejects malformed nights instead of storing garbage", () => {
    const ok = {
      calendarDate: "2026-12-01",
      sleepStartTimestampGMT: 1_796_099_442_000,
      sleepEndTimestampGMT: 1_796_123_742_000,
      deepSleepSeconds: 100,
      lightSleepSeconds: 100,
      remSleepSeconds: 100,
    };
    expect(parseSleepSummaries([ok])).toHaveLength(1);
    expect(parseSleepSummaries([{ ...ok, calendarDate: "12/01/2026" }])).toEqual([]);
    expect(parseSleepSummaries([{ ...ok, sleepEndTimestampGMT: ok.sleepStartTimestampGMT }])).toEqual([]);
    expect(parseSleepSummaries([{ ...ok, deepSleepSeconds: -5 }])).toEqual([]);
    expect(parseSleepSummaries([{ ...ok, deepSleepSeconds: "100" }])).toEqual([]);
    expect(parseSleepSummaries({ not: "an array" })).toEqual([]);
    expect(parseSleepSummaries(null)).toEqual([]);
  });
});

describe("parseHrvSummaries", () => {
  it("takes the overnight average per wake day", () => {
    expect(parseHrvSummaries(fx("hrv-summaries.json"))).toEqual([
      { date: "2026-11-30", hrv: 38 },
      { date: "2026-12-01", hrv: 40 },
    ]);
  });
  it("ignores missing or out-of-range values and other shapes", () => {
    expect(parseHrvSummaries({ hrvSummaries: [{ calendarDate: "2026-12-01", lastNightAvg: null }] })).toEqual([]);
    expect(parseHrvSummaries({ hrvSummaries: [{ calendarDate: "2026-12-01", lastNightAvg: 9000 }] })).toEqual([]);
    expect(parseHrvSummaries([])).toEqual([]);
  });
});

describe("parseDailySummaries", () => {
  const days = parseDailySummaries(fx("daily-summaries.json"));
  it("maps resting and max heart rate, active energy and stress", () => {
    const d = days.find((x) => x.date === "2026-12-01");
    expect(d).toMatchObject({ resting_hr: 61, max_hr: 103, stress_avg: 17, steps: 63 });
    // 0 active kcal is "nothing recorded", not 0 kJ.
    expect(d?.active_kj).toBeNull();
    const d2 = days.find((x) => x.date === "2026-12-02");
    expect(d2?.active_kj).toBeCloseTo(12 * 4.184, 5);
  });
});

describe("Body Battery at wake", () => {
  it("is the first sample at or after the sleep end, within three hours", () => {
    const end = 1_796_123_742_000;
    expect(bodyBatteryAtWake([[end - 600_000, 9], [end + 600_000, 70], [end + 700_000, 71]], end)).toBe(70);
    expect(bodyBatteryAtWake([[end + 4 * 3_600_000, 80]], end)).toBeNull();
    expect(bodyBatteryAtWake([], end)).toBeNull();
    expect(bodyBatteryAtWake([[end - 1000, 50]], end)).toBeNull();
  });

  it("reads the real report: 72 after the 12-01 night, none for a night with no report", () => {
    const days = buildGarminDays({
      sleep: parseSleepSummaries(fx("sleep-summaries.json")),
      hrv: parseHrvSummaries(fx("hrv-summaries.json")),
      wellness: parseDailySummaries(fx("daily-summaries.json")),
      bodyBattery: parseBodyBattery(fx("body-battery.json")),
    });
    expect(days.find((d) => d.date === "2026-12-01")?.recovery_score).toBe(72);
    expect(days.find((d) => d.date === "2026-11-30")?.recovery_score).toBeNull();
    // No sleep, so no "at wake": a day with only wellness never gets a score.
    expect(days.find((d) => d.date === "2026-12-02")?.recovery_score).toBeNull();
  });
});

describe("buildGarminDays", () => {
  it("joins the payloads by calendar day and drops days with nothing usable", () => {
    const days = buildGarminDays({
      sleep: parseSleepSummaries(fx("sleep-summaries.json")),
      hrv: parseHrvSummaries(fx("hrv-summaries.json")),
      wellness: parseDailySummaries(fx("daily-summaries.json")),
      bodyBattery: [],
    });
    const d = days.find((x) => x.date === "2026-12-01");
    expect(d).toMatchObject({ hrv: 40, resting_hr: 61, max_hr: 103, recovery_score: null });
    expect(d?.sleep?.score).toBe(71);
    expect(days.map((x) => x.date)).toEqual([...days.map((x) => x.date)].sort());
    expect(buildGarminDays({ sleep: [], hrv: [], wellness: [], bodyBattery: [] })).toEqual([]);
  });
});
