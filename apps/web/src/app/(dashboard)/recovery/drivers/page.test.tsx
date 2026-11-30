// @vitest-environment node
import { renderToString } from "react-dom/server";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

// All rows here are synthetic and generated in-test.
const m = vi.hoisted(() => ({
  notFound: vi.fn((): never => {
    throw new Error("NEXT_NOT_FOUND");
  }),
  requireAuthOrSignin: vi.fn(async () => ({ user: { id: 7 }, source: "web" })),
  getRecoveryRange: vi.fn(),
  getSleepRange: vi.fn(),
  getStrainRange: vi.fn(),
  getWorkoutRowsRange: vi.fn(),
  getJournalRange: vi.fn(),
  getUserSettings: vi.fn(),
}));

vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("next/navigation", () => ({ notFound: m.notFound }));
vi.mock("@/lib/auth", () => ({ requireAuthOrSignin: m.requireAuthOrSignin }));
vi.mock("@/lib/db", () => ({
  getRecoveryRange: m.getRecoveryRange,
  getSleepRange: m.getSleepRange,
  getStrainRange: m.getStrainRange,
  getWorkoutRowsRange: m.getWorkoutRowsRange,
  getJournalRange: m.getJournalRange,
  getUserSettings: m.getUserSettings,
}));

import RecoveryDriversPage from "./page";

const H = 3_600_000;
const READERS = () => [
  m.getRecoveryRange,
  m.getSleepRange,
  m.getStrainRange,
  m.getWorkoutRowsRange,
  m.getJournalRange,
];

function dates(end: string, n: number): string[] {
  const endMs = Date.parse(`${end}T00:00:00Z`);
  return Array.from({ length: n }, (_, i) =>
    new Date(endMs - (n - 1 - i) * 86_400_000).toISOString().slice(0, 10),
  );
}

/** Recovery driven by sleep hours; everything else has mild variation. */
function seed(end: string, n: number) {
  const ds = dates(end, n);
  const sleepH = (i: number) => 5.5 + ((i * 7) % 30) / 10;
  m.getRecoveryRange.mockReturnValue(
    ds.map((d, i) => ({ date: d, recovery_score: Math.round(10 + sleepH(i) * 8), hrv: 50 + (i % 9), rhr: 50 + (i % 5) })),
  );
  m.getSleepRange.mockReturnValue(
    ds.map((d, i) => ({
      date: d,
      light_ms: sleepH(i) * 0.6 * H,
      deep_ms: sleepH(i) * 0.2 * H,
      rem_ms: sleepH(i) * 0.2 * H,
      consistency: 60 + (i % 30),
      start_local: `${d}T00:${String(i % 60).padStart(2, "0")}:00`,
    })),
  );
  m.getStrainRange.mockReturnValue(ds.map((d, i) => ({ date: d, strain: 6 + (i % 11) })));
  m.getWorkoutRowsRange.mockReturnValue(ds.filter((_, i) => i % 3 === 0).map((d) => ({ date: d })));
}

const call = (window?: string) => RecoveryDriversPage({ searchParams: Promise.resolve({ window }) });
/** SSR output with React's text-node separators removed. */
const html = async (window?: string) => renderToString(await call(window)).replace(/<!-- -->/g, "");

beforeEach(() => {
  vi.clearAllMocks();
  for (const fn of READERS()) fn.mockReturnValue([]);
  m.getUserSettings.mockReturnValue({ tz: "America/New_York" });
});
afterEach(() => {
  vi.unstubAllEnvs();
  vi.useRealTimers();
});

describe("/recovery/drivers page", () => {
  it.each([undefined, "", "0", "true", "yes", " 1"])(
    "404s with RECOVERY_DRIVERS_PAGE=%s before auth or any DB read",
    async (v) => {
      vi.stubEnv("RECOVERY_DRIVERS_PAGE", v as string);
      await expect(call()).rejects.toThrow("NEXT_NOT_FOUND");
      expect(m.requireAuthOrSignin).not.toHaveBeenCalled();
      for (const fn of READERS()) expect(fn).not.toHaveBeenCalled();
      expect(m.getUserSettings).not.toHaveBeenCalled();
    },
  );

  it("flag on: five user-scoped reads from one day before the window, dated in the user's zone", async () => {
    vi.stubEnv("RECOVERY_DRIVERS_PAGE", "1");
    vi.useFakeTimers();
    // 03:30 UTC Nov 28 is still Nov 27 in New York.
    vi.setSystemTime(new Date("2026-11-28T03:30:00Z"));
    seed("2026-11-27", 120);
    const out = await html();
    for (const fn of READERS()) {
      expect(fn).toHaveBeenCalledTimes(1);
      expect(fn).toHaveBeenCalledWith(7, "2026-08-29", "2026-11-27");
    }
    expect(m.getUserSettings).toHaveBeenCalledWith(7);
    expect(out).toContain("Recovery drivers");
    expect(out).toContain("last 90 days (Aug 30–Nov 27)");
    expect(out).toContain("90 scored recovery days");
    expect(out).toContain('aria-current="page" href="/recovery/drivers?window=90"');
    // Correlation-not-cause caveat is always on the page.
    expect(out).toContain('data-testid="drivers-caveat"');
    expect(out).toContain("Correlation, not cause.");
    // The sleep-driven synthetic data surfaces sleep duration as a clear pattern.
    expect(out).toMatch(/data-testid="factor-sleep_duration" data-status="ready" data-pattern="clear"/);
    expect(out).toMatch(/data-testid="effect-sleep_duration">\+\d+</);
    expect(out).toMatch(/based on 90 days/);
    for (const key of ["sleep_consistency", "bedtime", "prior_strain", "workout_day", "prior_hrv", "prior_rhr"]) {
      expect(out).toContain(`data-testid="factor-${key}"`);
    }
    expect(out).toContain('data-testid="drivers-no-journal"');
    expect(out).not.toContain('data-testid="drivers-empty"');
  });

  it.each([
    ["30", "2026-10-28"],
    ["180", "2026-05-31"],
  ])("?window=%s reads from one day before that window", async (w, start) => {
    vi.stubEnv("RECOVERY_DRIVERS_PAGE", "1");
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-11-27T15:00:00Z"));
    seed("2026-11-27", 200);
    const out = await html(w);
    expect(m.getRecoveryRange).toHaveBeenCalledWith(7, start, "2026-11-27");
    expect(out).toContain(`${w} scored recovery days`);
    expect(out).toContain(`aria-current="page" href="/recovery/drivers?window=${w}"`);
  });

  it("an unknown window falls back to 90 days", async () => {
    vi.stubEnv("RECOVERY_DRIVERS_PAGE", "1");
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-11-27T15:00:00Z"));
    await call("60");
    expect(m.getRecoveryRange).toHaveBeenCalledWith(7, "2026-08-29", "2026-11-27");
  });

  it("empty data renders the not-enough-data state and still shows the caveat", async () => {
    vi.stubEnv("RECOVERY_DRIVERS_PAGE", "1");
    const out = await html("30");
    expect(out).toContain('data-testid="drivers-empty"');
    expect(out).toContain("Not enough data yet");
    expect(out).toContain("0 of 20 scored recovery days");
    expect(out).toContain("Try a longer window");
    expect(out).toContain("Correlation, not cause.");
    expect(out).not.toContain('data-status="ready"');
  });

  it("journal tags become factors when the journal has them", async () => {
    vi.stubEnv("RECOVERY_DRIVERS_PAGE", "1");
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-11-27T15:00:00Z"));
    seed("2026-11-27", 120);
    m.getJournalRange.mockReturnValue(
      dates("2026-11-27", 120).map((d, i) => ({ date: d, tags: i % 2 ? "travel" : "home" })),
    );
    const out = await html();
    expect(out).toContain('data-testid="factor-tag:travel"');
    expect(out).toContain("Journal: travel");
    expect(out).not.toContain('data-testid="drivers-no-journal"');
  });

  it("falls back to UTC on a bad tz", async () => {
    vi.stubEnv("RECOVERY_DRIVERS_PAGE", "1");
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-11-28T03:30:00Z"));
    m.getUserSettings.mockReturnValue({ tz: "Not/AZone" });
    await call();
    expect(m.getRecoveryRange).toHaveBeenCalledWith(7, "2026-08-30", "2026-11-28");
  });
});
