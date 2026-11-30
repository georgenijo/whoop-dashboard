// @vitest-environment node
// Environment cache refresh: pure planning + an end-to-end run against a
// temp SQLite file with a fake fetch. No live network.
import { mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeEach, describe, expect, it, vi } from "vitest";
import type { EnvironmentDayRow } from "@/lib/db/environment";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "env-refresh-db-"));
afterAll(() => rmSync(tmpRoot, { recursive: true, force: true }));

function newDbFile(): string {
  const file = path.join(tmpRoot, `db-${Math.random().toString(36).slice(2)}.db`);
  new Database(file).close();
  return file;
}

async function load() {
  vi.resetModules();
  process.env.WHOOP_DB_PATH = newDbFile();
  const refresh = await import("./refresh");
  const meteo = await import("./open-meteo");
  const db = await import("@/lib/db");
  return { ...refresh, ...meteo, db };
}

function row(date: string, over: Partial<EnvironmentDayRow> = {}): EnvironmentDayRow {
  return {
    date,
    temp_min_c: 1,
    temp_max_c: 10,
    precip_mm: 0,
    sunrise: null,
    sunset: null,
    daylight_h: 10,
    weather_source: "archive",
    weather_fetched_at: "2026-11-01T00:00:00.000Z",
    pm25_mean: 5,
    us_aqi_max: 20,
    aq_fetched_at: "2026-11-01T00:00:00.000Z",
    ...over,
  };
}

function dates(start: string, end: string): string[] {
  const out: string[] = [];
  for (let d = new Date(`${start}T00:00:00Z`); d.toISOString().slice(0, 10) <= end; d.setUTCDate(d.getUTCDate() + 1)) {
    out.push(d.toISOString().slice(0, 10));
  }
  return out;
}

/**
 * Fake Open-Meteo: answers each endpoint for whatever span was asked, with
 * deterministic values (archive low = 0 °C, forecast low = 5 °C so the two
 * sources are distinguishable). `failAq` makes air quality 500.
 */
function fakeOpenMeteo(opts: { today: string; failAq?: boolean }) {
  const calls: URL[] = [];
  const impl = vi.fn(async (input: string) => {
    const u = new URL(input);
    calls.push(u);
    if (u.hostname === "air-quality-api.open-meteo.com") {
      if (opts.failAq) return new Response(JSON.stringify({ error: true, reason: "boom" }), { status: 500 });
      const time = dates(u.searchParams.get("start_date")!, u.searchParams.get("end_date")!).flatMap((d) => [
        `${d}T00:00`,
        `${d}T12:00`,
      ]);
      return Response.json({ hourly: { time, pm2_5: time.map(() => 8), us_aqi: time.map((_, i) => 30 + (i % 2)) } });
    }
    const isForecast = u.hostname === "api.open-meteo.com";
    const ds = isForecast
      ? dates(new Date(Date.parse(`${opts.today}T00:00:00Z`) - 7 * 86_400_000).toISOString().slice(0, 10), opts.today)
      : dates(u.searchParams.get("start_date")!, u.searchParams.get("end_date")!);
    return Response.json({
      daily: {
        time: ds,
        temperature_2m_min: ds.map(() => (isForecast ? 5 : 0)),
        temperature_2m_max: ds.map(() => 12),
        precipitation_sum: ds.map(() => 0),
        sunrise: ds.map((d) => `${d}T06:30`),
        sunset: ds.map((d) => `${d}T16:30`),
        daylight_duration: ds.map(() => 36_000),
      },
    });
  });
  return { impl, calls };
}

describe("planning helpers (pure)", () => {
  it("backfillStartFor uses the first Whoop day, capped at ~5 years, 90 days with none", async () => {
    const { backfillStartFor, MAX_BACKFILL_DAYS } = await load();
    expect(backfillStartFor("2026-06-01", "2026-11-30")).toBe("2026-06-01");
    expect(backfillStartFor("2001-01-01", "2026-11-30")).toBe(
      new Date(Date.parse("2026-11-30T00:00:00Z") - (MAX_BACKFILL_DAYS - 1) * 86_400_000).toISOString().slice(0, 10),
    );
    expect(backfillStartFor(null, "2026-11-30")).toBe("2026-09-02");
  });

  it("datesToSpans merges small gaps and cuts long runs into 366-day chunks", async () => {
    const { datesToSpans } = await load();
    expect(datesToSpans(["2026-01-01", "2026-01-02", "2026-01-20", "2026-06-01"])).toEqual([
      { start: "2026-01-01", end: "2026-01-20" },
      { start: "2026-06-01", end: "2026-06-01" },
    ]);
    const long = datesToSpans(dates("2024-01-01", "2025-12-31"));
    expect(long).toEqual([
      { start: "2024-01-01", end: "2024-12-31" },
      { start: "2025-01-01", end: "2025-12-31" },
    ]);
    expect(datesToSpans([])).toEqual([]);
  });

  it("planRefresh: empty cache → archive to today-6, AQ to today, forecast always", async () => {
    const { planRefresh } = await load();
    const plan = planRefresh([], "2026-09-01", "2026-11-30");
    expect(plan.archive).toEqual([{ start: "2026-09-01", end: "2026-11-24" }]);
    expect(plan.airQuality).toEqual([{ start: "2026-09-01", end: "2026-11-30" }]);
    expect(plan.forecast).toBe(true);
  });

  it("planRefresh: archive rows are final; forecast rows past the lag are re-asked; AQ re-asks only the last 3 days", async () => {
    const { planRefresh } = await load();
    const cached = dates("2026-09-01", "2026-11-30").map((d) =>
      row(d, d >= "2026-11-20" ? { weather_source: "forecast" } : {}),
    );
    const plan = planRefresh(cached, "2026-09-01", "2026-11-30");
    expect(plan.archive).toEqual([{ start: "2026-11-20", end: "2026-11-24" }]);
    expect(plan.airQuality).toEqual([{ start: "2026-11-28", end: "2026-11-30" }]);
  });

  it("isRefreshDue: 6h after success, 1h after failure, 10 min while a backfill gap remains", async () => {
    const { isRefreshDue } = await load();
    const at = "2026-11-30T12:00:00.000Z";
    const ok = { last_attempt: at, last_ok: at, status: "ok" as const, error: null };
    const err = { ...ok, status: "error" as const, error: "x" };
    const t = (mins: number) => new Date(Date.parse(at) + mins * 60_000);
    expect(isRefreshDue(null, t(0), false)).toBe(true);
    expect(isRefreshDue(ok, t(359), false)).toBe(false);
    expect(isRefreshDue(ok, t(360), false)).toBe(true);
    expect(isRefreshDue(err, t(59), false)).toBe(false);
    expect(isRefreshDue(err, t(60), false)).toBe(true);
    expect(isRefreshDue(ok, t(9), true)).toBe(false);
    expect(isRefreshDue(ok, t(10), true)).toBe(true);
  });

  it("hasBackfillGap is true until an archive row reaches the backfill start", async () => {
    const { hasBackfillGap } = await load();
    expect(hasBackfillGap([], "2026-09-01", "2026-11-30")).toBe(true);
    expect(hasBackfillGap([row("2026-09-05")], "2026-09-01", "2026-11-30")).toBe(true);
    expect(hasBackfillGap([row("2026-09-01")], "2026-09-01", "2026-11-30")).toBe(false);
    // Backfill start inside the archive lag: nothing to backfill from the archive.
    expect(hasBackfillGap([], "2026-11-28", "2026-11-30")).toBe(false);
  });
});

describe("runEnvironmentRefresh (temp DB, fake fetch)", () => {
  const now = new Date("2026-11-30T17:00:00Z"); // 12:00 in Norwood
  const today = "2026-11-30";

  beforeEach(() => vi.useRealTimers());

  it("backfills archive, fills recent days from forecast, stores air quality, records ok state", async () => {
    const m = await load();
    const { impl, calls } = fakeOpenMeteo({ today });
    const res = await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: "2026-09-01", now, fetchImpl: impl });
    expect(res.ran).toBe(true);
    expect(res.errors).toEqual([]);
    expect(calls.map((u) => u.hostname)).toEqual([
      "archive-api.open-meteo.com",
      "api.open-meteo.com",
      "air-quality-api.open-meteo.com",
    ]);

    const rows = m.db.getEnvironmentRange("norwood-ma", "2026-09-01", today);
    expect(rows).toHaveLength(91);
    const byDate = new Map(rows.map((r) => [r.date, r]));
    // Archive day stays archive even though the forecast also covered it.
    expect(byDate.get("2026-11-24")).toMatchObject({ weather_source: "archive", temp_min_c: 0 });
    // Inside the lag the forecast fills in.
    expect(byDate.get("2026-11-25")).toMatchObject({ weather_source: "forecast", temp_min_c: 5 });
    expect(byDate.get(today)).toMatchObject({ weather_source: "forecast", daylight_h: 10 });
    expect(byDate.get("2026-09-01")).toMatchObject({ pm25_mean: 8, us_aqi_max: 31 });
    expect(rows.every((r) => r.aq_fetched_at === now.toISOString())).toBe(true);

    expect(m.readRefreshState(m.NORWOOD_MA)).toEqual({
      last_attempt: now.toISOString(),
      last_ok: now.toISOString(),
      status: "ok",
      error: null,
    });
  });

  it("a second run asks only for the forecast and the last few days of air quality", async () => {
    const m = await load();
    const first = fakeOpenMeteo({ today });
    await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: "2026-09-01", now, fetchImpl: first.impl });
    const second = fakeOpenMeteo({ today });
    await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: "2026-09-01", now, fetchImpl: second.impl });
    expect(second.calls.map((u) => u.hostname)).toEqual(["api.open-meteo.com", "air-quality-api.open-meteo.com"]);
    const aq = second.calls[1];
    expect(aq.searchParams.get("start_date")).toBe("2026-11-28");
    expect(aq.searchParams.get("end_date")).toBe(today);
  });

  it("weather lands on rows the air-quality upsert created first (NULL weather_source)", async () => {
    const m = await load();
    m.db.upsertEnvironmentAirQuality("norwood-ma", [{ date: today, pm25_mean: 3, us_aqi_max: 12 }], now.toISOString());
    m.db.upsertEnvironmentWeather(
      "norwood-ma",
      [{ date: today, temp_min_c: 1, temp_max_c: 9, precip_mm: 0, sunrise: null, sunset: null, daylight_h: 9.4 }],
      "forecast",
      now.toISOString(),
    );
    expect(m.db.getEnvironmentRange("norwood-ma", today, today)[0]).toMatchObject({
      weather_source: "forecast",
      temp_min_c: 1,
      pm25_mean: 3,
    });
    // …and a later forecast still never overwrites an archive value.
    const archived = { date: today, temp_min_c: -2, temp_max_c: 8, precip_mm: 0, sunrise: null, sunset: null, daylight_h: 9.4 };
    m.db.upsertEnvironmentWeather("norwood-ma", [archived], "archive", now.toISOString());
    m.db.upsertEnvironmentWeather("norwood-ma", [{ ...archived, temp_min_c: 7 }], "forecast", now.toISOString());
    expect(m.db.getEnvironmentRange("norwood-ma", today, today)[0]).toMatchObject({
      weather_source: "archive",
      temp_min_c: -2,
    });
  });

  it("an air-quality failure keeps the weather and records an error state", async () => {
    const m = await load();
    const { impl } = fakeOpenMeteo({ today, failAq: true });
    const res = await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: "2026-11-01", now, fetchImpl: impl });
    expect(res.errors).toHaveLength(1);
    expect(res.errors[0]).toMatch(/^air-quality 2026-11-01\.\.2026-11-30: open-meteo HTTP 500: boom/);
    const rows = m.db.getEnvironmentRange("norwood-ma", "2026-11-01", today);
    expect(rows).toHaveLength(30);
    expect(rows.every((r) => r.temp_max_c === 12 && r.aq_fetched_at === null)).toBe(true);
    const state = m.readRefreshState(m.NORWOOD_MA)!;
    expect(state.status).toBe("error");
    expect(state.last_ok).toBeNull();
  });

  it("skips (ran: false, no requests) while another run holds the lock", async () => {
    const m = await load();
    const lock = m.db.acquireSettingLock("environment_refresh_lock:norwood-ma", 60_000);
    expect(lock).not.toBeNull();
    const { impl } = fakeOpenMeteo({ today });
    const res = await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: "2026-11-01", now, fetchImpl: impl });
    expect(res.ran).toBe(false);
    expect(impl).not.toHaveBeenCalled();
    m.db.releaseSettingLock(lock!);
  });
});
