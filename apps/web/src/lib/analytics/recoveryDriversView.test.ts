import { describe, expect, it } from "vitest";
import {
  DEFAULT_DRIVER_WINDOW,
  MIN_FACTOR_DAYS,
  bedtimeClock,
  computeRecoveryDriversView,
  driversReadStart,
  parseDriverWindow,
  windowStart,
  type FactorReady,
  type FactorResult,
  type RecoveryDriversViewInputs,
} from "./recoveryDriversView";

// All data here is synthetic and generated in-test.
const H = 3_600_000;
const TODAY = "2026-11-27";

function dates(end: string, n: number): string[] {
  const endMs = Date.parse(`${end}T00:00:00Z`);
  return Array.from({ length: n }, (_, i) =>
    new Date(endMs - (n - 1 - i) * 86_400_000).toISOString().slice(0, 10),
  );
}

/** Deterministic pseudo-random in [0, 1). */
function rng(seed: number) {
  let s = seed >>> 0;
  return () => {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0;
    return s / 2 ** 32;
  };
}

const empty = (): RecoveryDriversViewInputs => ({
  recovery: [],
  sleep: [],
  cycles: [],
  workouts: [],
  journal: [],
});

type Day = {
  date: string;
  recovery?: number | null;
  hrv?: number | null;
  rhr?: number | null;
  sleepH?: number;
  consistency?: number | null;
  bedtime?: string | null;
  strain?: number | null;
  workout?: boolean;
  tags?: string | null;
};

function build(days: Day[]): RecoveryDriversViewInputs {
  const i = empty();
  const rec: RecoveryDriversViewInputs["recovery"][number][] = [];
  const sleep: RecoveryDriversViewInputs["sleep"][number][] = [];
  const cycles: RecoveryDriversViewInputs["cycles"][number][] = [];
  const workouts: RecoveryDriversViewInputs["workouts"][number][] = [];
  const journal: RecoveryDriversViewInputs["journal"][number][] = [];
  for (const d of days) {
    if (d.recovery !== undefined || d.hrv !== undefined || d.rhr !== undefined) {
      rec.push({ date: d.date, recovery_score: d.recovery ?? null, hrv: d.hrv ?? null, rhr: d.rhr ?? null });
    }
    if (d.sleepH !== undefined || d.consistency !== undefined || d.bedtime !== undefined) {
      const ms = (d.sleepH ?? 0) * H;
      sleep.push({
        date: d.date,
        light_ms: ms * 0.6,
        deep_ms: ms * 0.2,
        rem_ms: ms * 0.2,
        consistency: d.consistency ?? null,
        start_local: d.bedtime ?? null,
      });
    }
    if (d.strain !== undefined) cycles.push({ date: d.date, strain: d.strain });
    if (d.workout) workouts.push({ date: d.date });
    if (d.tags !== undefined) journal.push({ date: d.date, tags: d.tags });
  }
  return { ...i, recovery: rec, sleep, cycles, workouts, journal };
}

const byKey = (fs: FactorResult[], key: string) => {
  const f = fs.find((x) => x.key === key);
  if (!f) throw new Error(`no factor ${key}`);
  return f;
};
const ready = (fs: FactorResult[], key: string): FactorReady => {
  const f = byKey(fs, key);
  if (f.status !== "ready") throw new Error(`${key} is ${f.status}: ${"reason" in f ? f.reason : ""}`);
  return f;
};

describe("window parsing", () => {
  it("accepts 30/90/180 and falls back to 90", () => {
    expect(parseDriverWindow("30")).toBe(30);
    expect(parseDriverWindow("90")).toBe(90);
    expect(parseDriverWindow("180")).toBe(180);
    for (const bad of [undefined, "", "60", "abc", "30.5", "-30"]) {
      expect(parseDriverWindow(bad)).toBe(DEFAULT_DRIVER_WINDOW);
    }
    expect(DEFAULT_DRIVER_WINDOW).toBe(90);
  });

  it("window is inclusive of today; the read starts one day earlier", () => {
    expect(windowStart(TODAY, 30)).toBe("2026-10-29");
    expect(driversReadStart(TODAY, 30)).toBe("2026-10-28");
    // DST (US fall-back on 2026-11-01) never shifts a calendar day.
    expect(windowStart("2026-11-02", 30)).toBe("2026-10-04");
  });
});

describe("bedtimeClock", () => {
  it("maps the 18:00-anchored hour back to a wall clock, wrapping midnight", () => {
    expect(bedtimeClock(0)).toBe("18:00");
    expect(bedtimeClock(5.5)).toBe("23:30");
    expect(bedtimeClock(6.5)).toBe("00:30");
    expect(bedtimeClock(23.999)).toBe("18:00");
  });
});

describe("computeRecoveryDriversView", () => {
  it("reports not enough data below the minimum scored recovery days", () => {
    const ds = dates(TODAY, MIN_FACTOR_DAYS - 1);
    const r = computeRecoveryDriversView(
      build(ds.map((date) => ({ date, recovery: 60, sleepH: 7 }))),
      TODAY,
      30,
    );
    expect(r.enough).toBe(false);
    expect(r.recoveryDays).toBe(MIN_FACTOR_DAYS - 1);
    expect(r.factors.every((f) => f.status === "insufficient")).toBe(true);
  });

  it("finds a clear positive sleep-duration effect with its day counts and interval", () => {
    const rand = rng(1);
    const ds = dates(TODAY, 90);
    const days = ds.map((date) => {
      const sleepH = 5.5 + rand() * 3;
      return { date, sleepH, recovery: Math.round(20 + sleepH * 7 + rand() * 6) };
    });
    const r = computeRecoveryDriversView(build(days), TODAY, 90);
    expect(r.enough).toBe(true);
    const f = ready(r.factors, "sleep_duration");
    expect(f.pattern).toBe("clear");
    expect(f.strength).toBe("strong");
    expect(f.effect).toBeGreaterThan(10);
    expect(f.ciLow).toBeGreaterThan(0);
    expect(f.ciHigh).toBeGreaterThan(f.effect);
    expect(f.r).toBeGreaterThan(0.8);
    expect(f.n).toBe(90);
    expect(f.high.n + f.low.n).toBeLessThanOrEqual(90);
    expect(f.high.n).toBeGreaterThanOrEqual(29);
    expect(f.high.label).toMatch(/^\d+\.\d h or more asleep$/);
    expect(f.timing).toBe("night");
    // Clear patterns rank first.
    expect(r.factors[0].key).toBe("sleep_duration");
  });

  it("calls random noise 'no clear pattern', never a finding", () => {
    const rand = rng(7);
    const ds = dates(TODAY, 90);
    const days = ds.map((date) => ({ date, sleepH: 5 + rand() * 4, recovery: Math.round(30 + rand() * 60) }));
    const f = ready(computeRecoveryDriversView(build(days), TODAY, 90).factors, "sleep_duration");
    expect(f.pattern).toBe("unclear");
    expect(f.strength).toBeNull();
    expect(f.ciLow).toBeLessThan(0);
    expect(f.ciHigh).toBeGreaterThan(0);
  });

  it("pairs strain with the PREVIOUS day, not the same day", () => {
    const rand = rng(3);
    const ds = dates(TODAY, 91);
    const strain = ds.map(() => 4 + rand() * 14);
    const days = ds.map((date, i) => ({
      date,
      strain: strain[i],
      // Recovery falls with yesterday's strain; today's strain is unrelated.
      recovery: i === 0 ? 60 : Math.round(95 - strain[i - 1] * 3 + rand() * 4),
    }));
    const f = ready(computeRecoveryDriversView(build(days), TODAY, 90).factors, "prior_strain");
    expect(f.pattern).toBe("clear");
    expect(f.effect).toBeLessThan(-15);
    expect(f.r).toBeLessThan(-0.8);
    expect(f.timing).toBe("day");
  });

  it("pairs HRV/RHR with the previous morning, never the same morning", () => {
    const rand = rng(11);
    const ds = dates(TODAY, 91);
    // Same-morning HRV is perfectly tied to recovery (as in Whoop's formula),
    // but yesterday's HRV is noise against today's recovery.
    const rec = ds.map(() => Math.round(20 + rand() * 70));
    const days = ds.map((date, i) => ({ date, recovery: rec[i], hrv: rec[i] * 1.2, rhr: 80 - rec[i] * 0.3 }));
    const r = computeRecoveryDriversView(build(days), TODAY, 90);
    const hrv = ready(r.factors, "prior_hrv");
    const rhr = ready(r.factors, "prior_rhr");
    expect(hrv.timing).toBe("morning");
    expect(Math.abs(hrv.r)).toBeLessThan(0.5);
    expect(Math.abs(rhr.r)).toBeLessThan(0.5);
    expect(hrv.n).toBe(90);
  });

  it("only counts rest days when the band was worn and within the workout span", () => {
    const ds = dates(TODAY, 60);
    const days: Day[] = ds.map((date, i) => ({
      date,
      // Cycles only on even days; workouts every 4th day from day 10.
      strain: i % 2 === 0 ? 10 : undefined,
      workout: i >= 10 && i % 4 === 0,
      recovery: i > 0 && (i - 1) >= 10 && (i - 1) % 4 === 0 ? 45 : 70,
    }));
    const r = computeRecoveryDriversView(build(days), TODAY, 90);
    const f = byKey(r.factors, "workout_day");
    // First workout is day 12. Prior day must be even (has a cycle) and >= 12:
    // prior days 12, 14, ..., 58 → 24 outcomes, 12 of them after a workout.
    expect(f.n).toBe(24);
    expect(f.status).toBe("ready");
    const w = f as FactorReady;
    expect(w.high.n).toBe(12);
    expect(w.high.mean).toBe(45);
    expect(w.low.mean).toBe(70);
    expect(w.effect).toBe(-25);
    expect(w.pattern).toBe("clear");
  });

  it("compares journal days with a tag to journal days without it, ignoring days with no entry", () => {
    const rand = rng(5);
    const ds = dates(TODAY, 91);
    const days: Day[] = ds.map((date, i) => {
      // Journal on 2 of every 3 days; "Alcohol" on every other journal day.
      const journal = i % 3 !== 0;
      const alcohol = journal && i % 2 === 0;
      return {
        date,
        tags: journal ? (alcohol ? "alcohol, Late meal" : "late meal") : undefined,
        recovery: 0, // overwritten below
        _alcohol: alcohol,
      } as Day & { _alcohol: boolean };
    });
    for (let i = 0; i < days.length; i++) {
      const prev = days[i - 1] as (Day & { _alcohol?: boolean }) | undefined;
      days[i].recovery = Math.round((prev?._alcohol ? 45 : 70) + rand() * 6);
    }
    const r = computeRecoveryDriversView(build(days), TODAY, 90);
    const alc = ready(r.factors, "tag:alcohol");
    expect(alc.label).toBe("Journal: alcohol");
    expect(alc.pattern).toBe("clear");
    expect(alc.effect).toBeLessThan(-20);
    // Only days whose prior day had a journal entry are compared.
    expect(alc.n).toBe(60);
    // "Late meal" is on every journal day (case-folded), so there is no "without" group.
    const meal = byKey(r.factors, "tag:late meal");
    expect(meal.status).toBe("insufficient");
    expect(r.journalDays).toBeGreaterThan(0);
  });

  it("has no tag factors without journal data and says the journal is empty", () => {
    const ds = dates(TODAY, 40);
    const r = computeRecoveryDriversView(build(ds.map((date) => ({ date, recovery: 60, sleepH: 7 }))), TODAY, 90);
    expect(r.factors.some((f) => f.key.startsWith("tag:"))).toBe(false);
    expect(r.journalDays).toBe(0);
  });

  it("treats constant values as not enough variation", () => {
    const ds = dates(TODAY, 40);
    const r = computeRecoveryDriversView(
      build(ds.map((date, i) => ({ date, recovery: 40 + i, sleepH: 7, consistency: 80 }))),
      TODAY,
      90,
    );
    const f = byKey(r.factors, "sleep_duration");
    expect(f.status).toBe("insufficient");
    expect(f.status === "insufficient" && f.reason).toMatch(/variation/);
  });

  it("scores only recoveries inside the selected window", () => {
    const rand = rng(9);
    const ds = dates(TODAY, 200);
    const days = ds.map((date) => ({ date, recovery: Math.round(30 + rand() * 60), sleepH: 6 + rand() * 2 }));
    const inputs = build(days);
    expect(computeRecoveryDriversView(inputs, TODAY, 30).recoveryDays).toBe(30);
    expect(computeRecoveryDriversView(inputs, TODAY, 90).recoveryDays).toBe(90);
    expect(computeRecoveryDriversView(inputs, TODAY, 180).recoveryDays).toBe(180);
    expect(byKey(computeRecoveryDriversView(inputs, TODAY, 30).factors, "sleep_duration").n).toBe(30);
  });

  it("ignores malformed dates, future rows, and unscored recoveries", () => {
    const ds = dates(TODAY, 30);
    const days: Day[] = ds.map((date, i) => ({ date, recovery: i % 5 === 0 ? null : 60 + (i % 7) }));
    const inputs = build(days);
    inputs.recovery = [
      ...inputs.recovery,
      { date: "2026-11-28", recovery_score: 99, hrv: 1, rhr: 1 },
      { date: "not-a-date", recovery_score: 99, hrv: 1, rhr: 1 },
      { date: "2026-11-27T00:00", recovery_score: 99, hrv: 1, rhr: 1 },
    ];
    const r = computeRecoveryDriversView(inputs, TODAY, 30);
    expect(r.recoveryDays).toBe(24);
  });

  it("uses bedtime relative to an 18:00 anchor so late nights read as later, not earlier", () => {
    const rand = rng(13);
    const ds = dates(TODAY, 60);
    const days: Day[] = ds.map((date) => {
      // 22:00 .. 01:30; later bedtime → lower recovery.
      const offsetMin = Math.floor(rand() * 210);
      const t = new Date(Date.parse(`${date}T22:00:00Z`) - 86_400_000 + offsetMin * 60_000);
      const local = t.toISOString().slice(0, 16);
      return { date, bedtime: `${local}:00`, recovery: Math.round(85 - offsetMin / 5 + rand() * 4) };
    });
    const f = ready(computeRecoveryDriversView(build(days), TODAY, 90).factors, "bedtime");
    expect(f.pattern).toBe("clear");
    expect(f.effect).toBeLessThan(0);
    expect(f.high.label).toMatch(/^In bed at \d{2}:\d{2} or later$/);
  });
});
