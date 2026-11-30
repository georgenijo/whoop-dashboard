// @vitest-environment node
import { renderToString } from "react-dom/server";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const m = vi.hoisted(() => ({
  notFound: vi.fn((): never => {
    throw new Error("NEXT_NOT_FOUND");
  }),
  after: vi.fn(),
  requireAuthOrSignin: vi.fn(async () => ({ user: { id: 7 }, source: "web" })),
  getEarliestRecoveryDate: vi.fn(),
  getEnvironmentRange: vi.fn(),
  getRecoveryRange: vi.fn(),
  getSleepRange: vi.fn(),
  getSetting: vi.fn(),
  fetch: vi.fn(),
}));

vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("next/navigation", () => ({ notFound: m.notFound }));
vi.mock("next/server", () => ({ after: m.after }));
vi.mock("@/lib/auth", () => ({ requireAuthOrSignin: m.requireAuthOrSignin }));
vi.mock("@/lib/db", () => ({
  getEarliestRecoveryDate: m.getEarliestRecoveryDate,
  getEnvironmentRange: m.getEnvironmentRange,
  getRecoveryRange: m.getRecoveryRange,
  getSleepRange: m.getSleepRange,
  getSetting: m.getSetting,
  acquireSettingLock: vi.fn(),
  releaseSettingLock: vi.fn(),
  setSetting: vi.fn(),
  upsertEnvironmentWeather: vi.fn(),
  upsertEnvironmentAirQuality: vi.fn(),
}));

import EnvironmentPage from "./page";
import { titleForPath } from "@/components/chrome/TopBar";

const NOW = new Date("2026-11-30T17:00:00Z"); // 12:00 in Norwood
const TODAY = "2026-11-30";

function shift(date: string, days: number): string {
  const d = new Date(`${date}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

/** 120 cached days ending today; lows run from 0 °C up, recovery tracks them. */
function cache(n = 120) {
  return Array.from({ length: n }, (_, i) => {
    const date = shift(TODAY, -(n - 1 - i));
    return {
      date,
      temp_min_c: (i % 30) - 5,
      temp_max_c: (i % 30) + 5,
      precip_mm: i % 4 === 0 ? 3 : 0,
      sunrise: `${date}T06:30`,
      sunset: `${date}T16:30`,
      daylight_h: 9 + (i % 50) / 10,
      weather_source: i > n - 6 ? "forecast" : "archive",
      weather_fetched_at: NOW.toISOString(),
      pm25_mean: 3 + (i % 7),
      us_aqi_max: 20 + (i % 7),
      aq_fetched_at: NOW.toISOString(),
    };
  });
}

const okState = (minsAgo: number) => {
  const at = new Date(NOW.getTime() - minsAgo * 60_000).toISOString();
  return JSON.stringify({ last_attempt: at, last_ok: at, status: "ok", error: null });
};

const call = (window?: string) => EnvironmentPage({ searchParams: Promise.resolve({ window }) });

beforeEach(() => {
  vi.clearAllMocks();
  vi.useFakeTimers();
  vi.setSystemTime(NOW);
  vi.stubGlobal("fetch", m.fetch);
  m.getEarliestRecoveryDate.mockReturnValue("2026-08-03");
  m.getEnvironmentRange.mockReturnValue([]);
  m.getRecoveryRange.mockReturnValue([]);
  m.getSleepRange.mockReturnValue([]);
  m.getSetting.mockReturnValue(null);
});
afterEach(() => {
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
  vi.useRealTimers();
});

describe("/environment page", () => {
  it.each([undefined, "", "0", "true", "yes"])(
    "404s with ENVIRONMENT_PAGE=%s before auth, DB reads, or any network",
    async (v) => {
      vi.stubEnv("ENVIRONMENT_PAGE", v as string);
      await expect(call()).rejects.toThrow("NEXT_NOT_FOUND");
      expect(m.requireAuthOrSignin).not.toHaveBeenCalled();
      expect(m.getEnvironmentRange).not.toHaveBeenCalled();
      expect(m.getRecoveryRange).not.toHaveBeenCalled();
      expect(m.after).not.toHaveBeenCalled();
      expect(m.fetch).not.toHaveBeenCalled();
    },
  );

  it("empty cache: schedules a background refresh in after() and renders the fetching state", async () => {
    vi.stubEnv("ENVIRONMENT_PAGE", "1");
    const html = renderToString(await call());
    // Backfill starts the day before the user's first Whoop day (2026-08-03).
    expect(m.getEarliestRecoveryDate).toHaveBeenCalledWith(7);
    expect(m.getEnvironmentRange).toHaveBeenCalledWith("norwood-ma", "2026-08-02", TODAY);
    expect(m.after).toHaveBeenCalledTimes(1);
    // Nothing was fetched during render — the network only happens in after().
    expect(m.fetch).not.toHaveBeenCalled();
    expect(html).toContain('data-testid="environment-empty"');
    expect(html).toContain("Fetching weather history");
    expect(html).toContain("Norwood, MA");
  });

  it("fresh cache: no refresh, charts and correlations with sample sizes and the causation note", async () => {
    vi.stubEnv("ENVIRONMENT_PAGE", "1");
    const rows = cache();
    // Cache starts the day before the first Whoop day, as a real backfill would.
    m.getEarliestRecoveryDate.mockReturnValue(shift(rows[0].date, 1));
    m.getEnvironmentRange.mockReturnValue(rows);
    m.getSetting.mockReturnValue(okState(30));
    m.getRecoveryRange.mockReturnValue(
      rows.map((r, i) => ({ date: r.date, recovery_score: 40 + (i % 30), hrv: 50 + (i % 9), rhr: 55, spo2: null, skin_temp: null })),
    );
    m.getSleepRange.mockReturnValue(rows.map((r, i) => ({ date: r.date, performance: 70 + (i % 30) })));

    const html = renderToString(await call("90"));
    expect(m.after).not.toHaveBeenCalled();
    // User-scoped Whoop reads over the 90-day window.
    expect(m.getRecoveryRange).toHaveBeenCalledWith(7, "2026-09-02", TODAY);
    expect(m.getSleepRange).toHaveBeenCalledWith(7, "2026-09-02", TODAY);

    expect(html).toContain("Updated 30 min ago.");
    for (const id of ["timeline-temperature", "timeline-daylight", "timeline-air", "environment-stats", "environment-caveat"]) {
      expect(html).toContain(`data-testid="${id}"`);
    }
    expect(html).toContain("Correlation isn&#x27;t causation");
    expect((html.match(/data-testid="pair-/g) ?? []).length).toBe(6);
    // Every pair shows its sample size; 90 matched days for same-day pairs.
    expect(html).toMatch(/data-testid="r-low_vs_sleep"[^>]*>r = 1\.00 · n = 90/);
    expect(html).toContain("95% range for r");
    expect(html).toContain('href="/environment?window=all"');
  });

  it("refreshes again once the 6h cooldown has passed", async () => {
    vi.stubEnv("ENVIRONMENT_PAGE", "1");
    const rows = cache();
    // Cache starts the day before the first Whoop day, as a real backfill would.
    m.getEarliestRecoveryDate.mockReturnValue(shift(rows[0].date, 1));
    m.getEnvironmentRange.mockReturnValue(rows);
    m.getSetting.mockReturnValue(okState(6 * 60 + 1));
    const html = renderToString(await call());
    expect(m.after).toHaveBeenCalledTimes(1);
    expect(html).toContain("Fetching new data in the background");
  });

  it("shows a failed last update but still renders cached data", async () => {
    vi.stubEnv("ENVIRONMENT_PAGE", "1");
    const rows = cache();
    // Cache starts the day before the first Whoop day, as a real backfill would.
    m.getEarliestRecoveryDate.mockReturnValue(shift(rows[0].date, 1));
    m.getEnvironmentRange.mockReturnValue(rows);
    m.getSetting.mockReturnValue(
      JSON.stringify({ last_attempt: new Date(NOW.getTime() - 5 * 60_000).toISOString(), last_ok: null, status: "error", error: "x" }),
    );
    const html = renderToString(await call());
    expect(m.after).not.toHaveBeenCalled();
    expect(html).toContain("The last update failed; showing cached data.");
    expect(html).toContain('data-testid="timeline-temperature"');
  });

  it("titles /environment", () => {
    expect(titleForPath("/environment")).toBe("Environment");
  });
});
