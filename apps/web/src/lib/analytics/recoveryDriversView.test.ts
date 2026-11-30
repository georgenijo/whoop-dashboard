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
//
// The fixture models Whoop's timeline in UTC (tz = UTC): for wake day D the
// sleep starts at `bedHourUtc` on D-1 (default 23:00, before midnight), and
// D's Whoop cycle starts at that sleep onset and ends at the next one. So the
// cycle holding D's waking-hours activity is keyed by local START day D-1,
// and recovery D belongs to that same cycle.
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

type Day = {
  /** Wake day. */
  date: string;
  recovery?: number | null;
  hrv?: number | null;
  rhr?: number | null;
  sleepH?: number;
  consistency?: number | null;
  /** Hours after 18:00 UTC on D-1 that sleep starts (default 5 → 23:00). */
  bedOffsetH?: number;
  /** Strain of the cycle that STARTS at this night's sleep onset (day D's activity). */
  strain?: number | null;
  /** A workout during day D (inside D's cycle). */
  workout?: boolean;
  /** Whoop steps for D's cycle. */
  whoopSteps?: number;
  /** Apple Health steps for calendar day D. */
  appleSteps?: number;
  tags?: string | null;
  mood?: string | null;
  /** Drop the recovery's Whoop links (legacy row). */
  noLinks?: boolean;
};

const iso = (ms: number) => new Date(ms).toISOString();
const onsetMs = (d: Day) => Date.parse(`${d.date}T00:00:00Z`) - 6 * H + (d.bedOffsetH ?? 5) * H;

function build(days: Day[]): RecoveryDriversViewInputs {
  const out: RecoveryDriversViewInputs = { recovery: [], sleep: [], cycles: [], workouts: [], steps: [], journal: [] };
  days.forEach((d, i) => {
    const cycleId = 1000 + i;
    const onset = onsetMs(d);
    const nextOnset = days[i + 1] ? onsetMs(days[i + 1]) : null;
    if (d.recovery !== undefined || d.hrv !== undefined || d.rhr !== undefined) {
      (out.recovery as unknown[]).push({
        date: d.date,
        recovery_score: d.recovery ?? null,
        hrv: d.hrv ?? null,
        rhr: d.rhr ?? null,
        cycle_id: d.noLinks ? null : cycleId,
        sleep_id: d.noLinks ? null : `s-${d.date}`,
      });
    }
    if (d.sleepH !== undefined || d.consistency !== undefined || d.bedOffsetH !== undefined) {
      const ms = (d.sleepH ?? 7) * H;
      (out.sleep as unknown[]).push({
        sleep_id: `s-${d.date}`,
        date: d.date,
        nap: 0,
        in_bed_ms: ms,
        light_ms: ms * 0.6,
        deep_ms: ms * 0.2,
        rem_ms: ms * 0.2,
        consistency: d.consistency ?? null,
        start_local: iso(onset).slice(0, 19),
      });
    }
    (out.cycles as unknown[]).push({
      date: iso(onset).slice(0, 10),
      strain: d.strain ?? null,
      cycle_id: cycleId,
      start_utc: iso(onset),
      end_utc: nextOnset == null ? null : iso(nextOnset),
    });
    if (d.workout) {
      (out.workouts as unknown[]).push({ date: d.date, start_utc: `${d.date}T17:00:00.000Z` });
    }
    if (d.whoopSteps !== undefined) {
      (out.steps as unknown[]).push({
        date: d.date,
        steps: d.whoopSteps,
        source: "whoop",
        cycle_id: cycleId,
        cycle_end: nextOnset == null ? null : iso(nextOnset),
      });
    }
    if (d.appleSteps !== undefined) {
      (out.steps as unknown[]).push({ date: d.date, steps: d.appleSteps, source: "apple_health" });
    }
    if (d.tags !== undefined || d.mood !== undefined) {
      (out.journal as unknown[]).push({ date: d.date, tags: d.tags ?? null, mood: d.mood ?? null });
    }
  });
  return out;
}

const byKey = (fs: FactorResult[], key: string) => {
  const f = fs.find((x) => x.key === key);
  if (!f) throw new Error(`no factor ${key}; have ${fs.map((x) => x.key).join(", ")}`);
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

  it("window is inclusive of today; the read starts two days earlier", () => {
    expect(windowStart(TODAY, 30)).toBe("2026-10-29");
    expect(driversReadStart(TODAY, 30)).toBe("2026-10-27");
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
    const r = computeRecoveryDriversView(build(ds.map((date) => ({ date, recovery: 60, sleepH: 7 }))), TODAY, 30);
    expect(r.enough).toBe(false);
    expect(r.recoveryDays).toBe(MIN_FACTOR_DAYS - 1);
    expect(r.factors.every((f) => f.status === "insufficient")).toBe(true);
  });

  it("finds a clear positive sleep-duration effect with group ranges, counts and interval", () => {
    const rand = rng(1);
    const days = dates(TODAY, 90).map((date) => {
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
    expect(f.r).toBeGreaterThan(0.8);
    expect(f.n).toBe(90);
    expect(f.high.label).toBe("Higher");
    expect(f.low.label).toBe("Lower");
    expect(f.high.range).toMatch(/^\d\.\d–\d\.\d h asleep$/);
    expect(f.timing).toBe("night");
    expect(r.factors[0].key).toBe("sleep_duration");
  });

  it("group ranges are the actual spans, so they never misdescribe membership", () => {
    // Every night is above 7 h; the bottom third must not read "7.0 h or less".
    const days = dates(TODAY, 30).map((date, i) => ({ date, sleepH: 7.05 + (i % 10) * 0.1, recovery: 50 + (i % 10) * 3 }));
    const f = ready(computeRecoveryDriversView(build(days), TODAY, 30).factors, "sleep_duration");
    expect(f.low.range).toBe("7.0–7.3 h asleep");
    expect(f.high.range).toBe("7.7–8.0 h asleep");
    // The effect rests on the two groups only; r on every paired day.
    expect(f.high.n + f.low.n).toBeLessThan(f.n);
  });

  it("calls random noise 'no clear pattern', never a finding", () => {
    const rand = rng(7);
    const days = dates(TODAY, 90).map((date) => ({ date, sleepH: 5 + rand() * 4, recovery: Math.round(30 + rand() * 60) }));
    const f = ready(computeRecoveryDriversView(build(days), TODAY, 90).factors, "sleep_duration");
    expect(f.pattern).toBe("unclear");
    expect(f.strength).toBeNull();
    expect(f.ciLow).toBeLessThan(0);
    expect(f.ciHigh).toBeGreaterThan(0);
  });

  it("never highlights an effect whose 95% range crosses zero, even when r passes", () => {
    // 30 days: a few extreme outliers give a large r but a wide group interval.
    const rand = rng(21);
    const days = dates(TODAY, 30).map((date, i) => {
      const sleepH = 6 + (i % 10) * 0.2;
      const y = i % 10 === 9 ? 95 : Math.round(40 + rand() * 40);
      return { date, sleepH, recovery: y };
    });
    for (const f of computeRecoveryDriversView(build(days), TODAY, 30).factors) {
      if (f.status === "ready" && f.pattern === "clear") {
        expect(f.ciLow > 0 || f.ciHigh < 0).toBe(true);
      }
    }
  });

  it("pairs strain with the completed cycle BEFORE the recovery, not the cycle keyed D-1", () => {
    // Bedtime 23:00 (before midnight): D's own cycle is keyed D-1 and holds
    // D's activity, which happens AFTER the recovery. Recovery here depends
    // only on the previous day's activity.
    const rand = rng(3);
    const ds = dates(TODAY, 92);
    const strain = ds.map(() => 4 + rand() * 14);
    const days: Day[] = ds.map((date, i) => ({
      date,
      strain: strain[i],
      recovery: i === 0 ? 60 : Math.round(95 - strain[i - 1] * 3 + rand() * 4),
    }));
    const f = ready(computeRecoveryDriversView(build(days), TODAY, 90).factors, "prior_strain");
    expect(f.timing).toBe("cycle");
    expect(f.pattern).toBe("clear");
    expect(f.r).toBeLessThan(-0.8);

    // The same-day (post-recovery) strain must not show up as a driver.
    const same: Day[] = ds.map((date, i) => ({ date, strain: strain[i], recovery: Math.round(95 - strain[i] * 3) }));
    const g = ready(computeRecoveryDriversView(build(same), TODAY, 90).factors, "prior_strain");
    expect(Math.abs(g.r)).toBeLessThan(0.5);
  });

  it("drops cycle factors when the recovery has no Whoop links or the cycles are not contiguous", () => {
    const ds = dates(TODAY, 40);
    const legacy = computeRecoveryDriversView(
      build(ds.map((date, i) => ({ date, strain: 5 + (i % 9), recovery: 50 + (i % 7), noLinks: true }))),
      TODAY,
      30,
    );
    expect(byKey(legacy.factors, "prior_strain").n).toBe(0);
    // A gap (band off for a day): the cycle before the gap is not "prior".
    const inputs = build(ds.map((date, i) => ({ date, strain: 5 + (i % 9), recovery: 50 + (i % 7) })));
    inputs.cycles = inputs.cycles.filter((_, i) => i % 2 === 0);
    expect(byKey(computeRecoveryDriversView(inputs, TODAY, 30).factors, "prior_strain").n).toBe(0);
  });

  it("uses the session the recovery was scored from when a wake day has two sleeps", () => {
    const rand = rng(17);
    const days = dates(TODAY, 40).map((date) => {
      const sleepH = 5 + rand() * 3;
      return { date, sleepH, recovery: Math.round(10 + sleepH * 9) };
    });
    const inputs = build(days);
    // A longer, unrelated non-nap session on every date. The range reader's
    // longest-wins rule would pick it; the recovery's sleep_id must win.
    inputs.sleep = [
      ...inputs.sleep,
      ...days.map((d) => ({
        sleep_id: `z-${d.date}`,
        date: d.date,
        nap: 0,
        in_bed_ms: 12 * H,
        light_ms: 11 * H,
        deep_ms: 0.5 * H,
        rem_ms: 0.5 * H,
        consistency: null,
        start_local: null,
      })),
    ];
    const f = ready(computeRecoveryDriversView(inputs, TODAY, 30).factors, "sleep_duration");
    expect(f.r).toBeGreaterThan(0.95);
    expect(f.high.range).not.toContain("12.0");
  });

  it("falls back to the longest non-nap session only for a recovery without a sleep_id", () => {
    const days = dates(TODAY, 30).map((date, i) => ({ date, sleepH: 6 + (i % 5) * 0.5, recovery: 50 + (i % 5) * 5, noLinks: true }));
    const f = ready(computeRecoveryDriversView(build(days), TODAY, 30).factors, "sleep_duration");
    expect(f.n).toBe(30);
  });

  it("pairs HRV/RHR with the previous morning, never the same morning", () => {
    const rand = rng(11);
    const ds = dates(TODAY, 91);
    const rec = ds.map(() => Math.round(20 + rand() * 70));
    const days = ds.map((date, i) => ({ date, recovery: rec[i], hrv: rec[i] * 1.2, rhr: 80 - rec[i] * 0.3 }));
    const r = computeRecoveryDriversView(build(days), TODAY, 90);
    const hrv = ready(r.factors, "prior_hrv");
    expect(hrv.timing).toBe("morning");
    expect(Math.abs(hrv.r)).toBeLessThan(0.5);
    expect(Math.abs(ready(r.factors, "prior_rhr").r)).toBeLessThan(0.5);
    expect(hrv.n).toBe(90);
  });

  it("workout days come from the prior cycle and only count inside the workout span", () => {
    const ds = dates(TODAY, 62);
    // Workouts every 4th day from day 12; recovery is low the morning after one.
    const days: Day[] = ds.map((date, i) => ({
      date,
      strain: 10,
      workout: i >= 12 && i % 4 === 0,
      recovery: i > 0 && i - 1 >= 12 && (i - 1) % 4 === 0 ? 45 : 70,
    }));
    const f = byKey(computeRecoveryDriversView(build(days), TODAY, 90).factors, "workout_day");
    // Prior cycles 12..60 (49 of them) end after the first workout.
    expect(f.n).toBe(49);
    const w = f as FactorReady;
    expect(w.high.n).toBe(13);
    expect(w.high.mean).toBe(45);
    expect(w.low.mean).toBe(70);
    expect(w.effect).toBe(-25);
    expect(w.pattern).toBe("clear");
  });

  it("Whoop steps pair by cycle id; partial cycles are ignored", () => {
    const rand = rng(23);
    const ds = dates(TODAY, 62);
    const st = ds.map(() => Math.round(3000 + rand() * 12000));
    const days: Day[] = ds.map((date, i) => ({ date, whoopSteps: st[i], recovery: i === 0 ? 60 : Math.round(40 + st[i - 1] / 500) }));
    const r = computeRecoveryDriversView(build(days), TODAY, 30);
    expect(r.stepsSource).toBe("whoop");
    const f = ready(r.factors, "steps");
    expect(f.label).toBe("Steps (Whoop)");
    expect(f.timing).toBe("cycle");
    expect(f.r).toBeGreaterThan(0.95);
    expect(f.high.range).toMatch(/steps$/);
  });

  it("Apple Health steps pair with the calendar day before and are never blended with Whoop", () => {
    const ds = dates(TODAY, 40);
    const days: Day[] = ds.map((date, i) => ({ date, appleSteps: 4000 + (i % 8) * 1000, recovery: i === 0 ? 60 : 40 + ((i - 1) % 8) * 4 }));
    const r = computeRecoveryDriversView(build(days), TODAY, 30);
    expect(r.stepsSource).toBe("apple_health");
    const f = ready(r.factors, "steps");
    expect(f.label).toBe("Steps (Apple Health)");
    expect(f.timing).toBe("day");
    expect(f.r).toBeGreaterThan(0.95);
    expect(f.n).toBe(30);
  });

  it("compares journal days with a tag to journal days without it, ignoring days with no entry", () => {
    const rand = rng(5);
    const ds = dates(TODAY, 91);
    const alcohol = ds.map((_, i) => i % 3 !== 0 && i % 2 === 0);
    const days: Day[] = ds.map((date, i) => ({
      date,
      tags: i % 3 !== 0 ? (alcohol[i] ? "alcohol, Late meal" : "late meal") : undefined,
      recovery: Math.round((i > 0 && alcohol[i - 1] ? 45 : 70) + rand() * 6),
    }));
    const r = computeRecoveryDriversView(build(days), TODAY, 90);
    const alc = ready(r.factors, "tag:alcohol");
    expect(alc.label).toBe("Journal: alcohol");
    expect(alc.pattern).toBe("clear");
    expect(alc.effect).toBeLessThan(-20);
    expect(alc.n).toBe(60);
    // "Late meal" is on every journal day (case-folded): no "without" group.
    expect(byKey(r.factors, "tag:late meal").status).toBe("insufficient");
    expect(r.journalDays).toBeGreaterThan(0);
  });

  it("parses JSON-array tags the same as Day Detail, so one tag is one factor", () => {
    const days: Day[] = dates(TODAY, 40).map((date, i) => ({
      date,
      tags: i % 2 ? '["run"]' : '["Run","outdoor"]',
      recovery: 50 + (i % 2) * 10,
    }));
    const r = computeRecoveryDriversView(build(days), TODAY, 30);
    const tagKeys = r.factors.filter((f) => f.key.startsWith("tag:")).map((f) => f.key).sort();
    expect(tagKeys).toEqual(["tag:outdoor", "tag:run"]);
    // "run" is on every day, so it has no comparison group.
    expect(byKey(r.factors, "tag:run").status).toBe("insufficient");
    // Tags pair with the NEXT morning: an "outdoor" day precedes a 60, others a 50.
    expect(ready(r.factors, "tag:outdoor").effect).toBe(10);
  });

  it("numeric moods become a continuous factor; missing mood is unknown", () => {
    const days: Day[] = dates(TODAY, 50).map((date, i) => ({
      date,
      mood: i % 5 === 4 ? undefined : String(1 + (i % 5)),
      recovery: i === 0 ? 60 : 40 + (((i - 1) % 5) + 1) * 8,
    }));
    const r = computeRecoveryDriversView(build(days), TODAY, 30);
    const f = ready(r.factors, "mood");
    expect(f.label).toBe("Journal mood");
    expect(f.kind).toBe("continuous");
    expect(f.n).toBe(24); // 30 outcomes, 6 with no mood logged the day before
    expect(f.r).toBeGreaterThan(0.95);
  });

  it("word moods compare each frequent mood with other logged moods", () => {
    const days: Day[] = dates(TODAY, 40).map((date, i) => ({
      date,
      mood: i % 2 ? "Stressed" : "calm",
      recovery: i === 0 ? 60 : i % 2 ? 75 : 50,
    }));
    const r = computeRecoveryDriversView(build(days), TODAY, 30);
    const stressed = ready(r.factors, "mood:stressed");
    expect(stressed.label).toBe("Mood: Stressed");
    expect(stressed.effect).toBe(-25);
    expect(ready(r.factors, "mood:calm").effect).toBe(25);
  });

  it("shows mood and steps as not-enough-data when nothing is logged", () => {
    const days = dates(TODAY, 40).map((date) => ({ date, recovery: 60, sleepH: 7 }));
    const r = computeRecoveryDriversView(build(days), TODAY, 90);
    expect(byKey(r.factors, "mood").status).toBe("insufficient");
    expect(byKey(r.factors, "steps").status).toBe("insufficient");
    expect(byKey(r.factors, "steps").label).toBe("Steps");
    expect(r.factors.some((f) => f.key.startsWith("tag:"))).toBe(false);
    expect(r.journalDays).toBe(0);
    expect(r.stepsSource).toBeNull();
  });

  it("treats constant values as not enough variation", () => {
    const days = dates(TODAY, 40).map((date, i) => ({ date, recovery: 40 + i, sleepH: 7, consistency: 80 }));
    const f = byKey(computeRecoveryDriversView(build(days), TODAY, 90).factors, "sleep_duration");
    expect(f.status).toBe("insufficient");
    expect(f.status === "insufficient" && f.reason).toMatch(/variation/);
  });

  it("scores only recoveries inside the selected window", () => {
    const rand = rng(9);
    const days = dates(TODAY, 200).map((date) => ({ date, recovery: Math.round(30 + rand() * 60), sleepH: 6 + rand() * 2 }));
    const inputs = build(days);
    expect(computeRecoveryDriversView(inputs, TODAY, 30).recoveryDays).toBe(30);
    expect(computeRecoveryDriversView(inputs, TODAY, 90).recoveryDays).toBe(90);
    expect(computeRecoveryDriversView(inputs, TODAY, 180).recoveryDays).toBe(180);
    expect(byKey(computeRecoveryDriversView(inputs, TODAY, 30).factors, "sleep_duration").n).toBe(30);
  });

  it("ignores malformed dates, future rows, and unscored recoveries", () => {
    const days: Day[] = dates(TODAY, 30).map((date, i) => ({ date, recovery: i % 5 === 0 ? null : 60 + (i % 7) }));
    const inputs = build(days);
    inputs.recovery = [
      ...inputs.recovery,
      { date: "2026-11-28", recovery_score: 99, hrv: 1, rhr: 1 },
      { date: "not-a-date", recovery_score: 99, hrv: 1, rhr: 1 },
      { date: "2026-11-27T00:00", recovery_score: 99, hrv: 1, rhr: 1 },
    ];
    expect(computeRecoveryDriversView(inputs, TODAY, 30).recoveryDays).toBe(24);
  });

  it("uses bedtime relative to an 18:00 anchor so late nights read as later, not earlier", () => {
    const rand = rng(13);
    const days: Day[] = dates(TODAY, 60).map((date) => {
      // 22:00 .. 01:30; later bedtime → lower recovery.
      const offsetH = 4 + Math.floor(rand() * 210) / 60;
      return { date, bedOffsetH: offsetH, recovery: Math.round(85 - (offsetH - 4) * 12 + rand() * 4) };
    });
    const f = ready(computeRecoveryDriversView(build(days), TODAY, 90).factors, "bedtime");
    expect(f.pattern).toBe("clear");
    expect(f.effect).toBeLessThan(0);
    expect(f.high.label).toBe("Later");
    expect(f.high.range).toMatch(/^\d{2}:\d{2}–\d{2}:\d{2}$/);
  });

  it("splits plain-text tags on semicolons too, keeping JSON elements intact", () => {
    const days: Day[] = dates(TODAY, 40).map((date, i) => ({
      date,
      tags: i % 2 ? "late meal;alcohol" : '["late meal", "a;b"]',
      recovery: 50,
    }));
    const keys = computeRecoveryDriversView(build(days), TODAY, 30)
      .factors.filter((f) => f.key.startsWith("tag:"))
      .map((f) => f.key)
      .sort();
    expect(keys).toEqual(["tag:a;b", "tag:alcohol", "tag:late meal"]);
  });

  it("keeps the interval unrounded so a clear pattern's bound never collapses to zero", () => {
    const rand = rng(31);
    const days = dates(TODAY, 90).map((date) => {
      const sleepH = 5.5 + rand() * 3;
      return { date, sleepH, recovery: Math.round(20 + sleepH * 7 + rand() * 6) };
    });
    const f = ready(computeRecoveryDriversView(build(days), TODAY, 90).factors, "sleep_duration");
    // Not pre-rounded to one decimal.
    expect(f.ciLow).not.toBe(Math.round(f.ciLow * 10) / 10);
    expect(f.ciLow).toBeGreaterThan(0);
  });

  it("labels groups Higher/Lower, and tied values stay in one group", () => {
    // Moods 1 or 5 only: each group holds half the days, not a third.
    const days: Day[] = dates(TODAY, 40).map((date, i) => ({ date, mood: i % 2 ? "5" : "1", recovery: i % 2 ? 50 : 70 }));
    const f = ready(computeRecoveryDriversView(build(days), TODAY, 30).factors, "mood");
    expect(f.high.label).toBe("Higher");
    expect(f.low.label).toBe("Lower");
    expect(f.high.n).toBe(15);
    expect(f.low.n).toBe(15);
    expect(f.high.range).toBe("5");
    expect(f.low.range).toBe("1");
  });
});

