// @vitest-environment node
//
// Mapping of Garmin's daily wellness payloads, from synthetic responses shaped like the
// Personal API's (__fixtures__/daily/).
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
    expect(nights.map((n) => n.date)).toEqual(["2025-03-09", "2025-03-10"]);
  });

  it("maps stages, window, score, need and respiration, dated by wake day", () => {
    const n = nights[1];
    expect(n.date).toBe("2025-03-10");
    expect(n).toMatchObject({
      deep_ms: 5_400_000,
      light_ms: 14_400_000,
      rem_ms: 5_400_000,
      awake_ms: 1_800_000,
      score: 80,
      sleep_need_ms: 480 * 60_000,
      respiratory_rate: 15,
      disturbances: 2,
    });
    // The window (start to end), not just the asleep stages.
    expect(n.in_bed_ms).toBe(n.end_ms - n.start_ms);
    expect(n.in_bed_ms).toBeGreaterThanOrEqual(n.deep_ms + n.light_ms + n.rem_ms + n.awake_ms - 1000);
    expect(n.efficiency).toBeCloseTo(((n.deep_ms + n.light_ms + n.rem_ms) / n.in_bed_ms) * 100, 5);
    expect(n.start_local).toMatch(/^2025-03-\d\dT\d\d:\d\d:\d\d$/);
  });

  it("rejects malformed nights instead of storing garbage", () => {
    const ok = {
      calendarDate: "2025-03-10",
      sleepStartTimestampGMT: 1_741_561_200_000,
      sleepEndTimestampGMT: 1_741_590_000_000,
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
      { date: "2025-03-09", hrv: 50 },
      { date: "2025-03-10", hrv: 55 },
    ]);
  });
  it("ignores missing or out-of-range values and other shapes", () => {
    expect(parseHrvSummaries({ hrvSummaries: [{ calendarDate: "2025-03-10", lastNightAvg: null }] })).toEqual([]);
    expect(parseHrvSummaries({ hrvSummaries: [{ calendarDate: "2025-03-10", lastNightAvg: 9000 }] })).toEqual([]);
    expect(parseHrvSummaries([])).toEqual([]);
  });
});

describe("parseDailySummaries", () => {
  const days = parseDailySummaries(fx("daily-summaries.json"));
  it("maps resting and max heart rate, active energy and stress", () => {
    const d = days.find((x) => x.date === "2025-03-10");
    expect(d).toMatchObject({ resting_hr: 58, max_hr: 100, stress_avg: 20, steps: 1200 });
    // 0 active kcal is "nothing recorded", not 0 kJ.
    expect(d?.active_kj).toBeNull();
    const d2 = days.find((x) => x.date === "2025-03-11");
    expect(d2?.active_kj).toBeCloseTo(12 * 4.184, 5);
  });
});

describe("Body Battery at wake", () => {
  it("is the first sample at or after the sleep end, within three hours", () => {
    const end = 1_741_590_000_000;
    expect(bodyBatteryAtWake([[end - 600_000, 9], [end + 600_000, 70], [end + 700_000, 71]], end)).toBe(70);
    expect(bodyBatteryAtWake([[end + 4 * 3_600_000, 80]], end)).toBeNull();
    expect(bodyBatteryAtWake([], end)).toBeNull();
    expect(bodyBatteryAtWake([[end - 1000, 50]], end)).toBeNull();
  });

  it("reads the Body Battery report: 85 after the 03-10 night, none for a night with no report", () => {
    const days = buildGarminDays({
      sleep: parseSleepSummaries(fx("sleep-summaries.json")),
      hrv: parseHrvSummaries(fx("hrv-summaries.json")),
      wellness: parseDailySummaries(fx("daily-summaries.json")),
      bodyBattery: parseBodyBattery(fx("body-battery.json")),
    });
    expect(days.find((d) => d.date === "2025-03-10")?.body_battery_at_wake).toBe(85);
    expect(days.find((d) => d.date === "2025-03-09")?.body_battery_at_wake).toBeNull();
    // No sleep, so no "at wake": a day with only wellness never gets a score.
    expect(days.find((d) => d.date === "2025-03-11")?.body_battery_at_wake).toBeNull();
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
    const d = days.find((x) => x.date === "2025-03-10");
    expect(d).toMatchObject({ hrv: 55, resting_hr: 58, max_hr: 100, body_battery_at_wake: null });
    expect(d?.sleep?.score).toBe(80);
    expect(days.map((x) => x.date)).toEqual([...days.map((x) => x.date)].sort());
    expect(buildGarminDays({ sleep: [], hrv: [], wellness: [], bodyBattery: [] })).toEqual([]);
  });
});
