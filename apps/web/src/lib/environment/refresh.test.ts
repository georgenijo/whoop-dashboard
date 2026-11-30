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
    archive_checked_at: "2026-11-01T00:00:00.000Z",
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
function fakeOpenMeteo(opts: {
  today: string;
  failAq?: boolean;
  archiveStatus?: (u: URL) => number;
  /** Air quality answers 200 with an empty hourly series for spans before this date. */
  aqEmptyBefore?: string;
}) {
  const calls: URL[] = [];
  const impl = vi.fn(async (input: string) => {
    const u = new URL(input);
    calls.push(u);
    if (u.hostname === "air-quality-api.open-meteo.com") {
      if (opts.failAq) return new Response(JSON.stringify({ error: true, reason: "boom" }), { status: 500 });
      if (opts.aqEmptyBefore && u.searchParams.get("start_date")! < opts.aqEmptyBefore) {
        return Response.json({ hourly: { time: [], pm2_5: [], us_aqi: [] } });
      }
      const time = dates(u.searchParams.get("start_date")!, u.searchParams.get("end_date")!).flatMap((d) => [
        `${d}T00:00`,
        `${d}T12:00`,
      ]);
      return Response.json({ hourly: { time, pm2_5: time.map(() => 8), us_aqi: time.map((_, i) => 30 + (i % 2)) } });
    }
    const isForecast = u.hostname === "api.open-meteo.com";
    const status = isForecast ? 200 : opts.archiveStatus?.(u) ?? 200;
    if (status !== 200) return new Response(JSON.stringify({ error: true, reason: "bad span" }), { status });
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
  it("backfillStartFor starts the day before the first Whoop day, capped at ~5 years, 90 days with none", async () => {
    const { backfillStartFor, MAX_BACKFILL_DAYS } = await load();
    // One day early so the first recovery day can pair with its prior-day daylight.
    expect(backfillStartFor("2026-06-01", "2026-11-30")).toBe("2026-05-31");
    expect(backfillStartFor("2001-01-01", "2026-11-30")).toBe(
      new Date(Date.parse("2026-11-30T00:00:00Z") - (MAX_BACKFILL_DAYS - 1) * 86_400_000).toISOString().slice(0, 10),
    );
    // 90 shown days plus the one-day lead.
    expect(backfillStartFor(null, "2026-11-30")).toBe("2026-09-01");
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
    const ok = { last_attempt: at, last_ok: at, status: "ok" as const, error: null, archive_cursor: null, aq_cursor: null };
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

  it("hasBackfillGap is true while any historical date (incl. interior gaps) was never asked", async () => {
    const { hasBackfillGap } = await load();
    const full = dates("2026-09-01", "2026-11-30").map((d) => row(d));
    expect(hasBackfillGap([], "2026-09-01", "2026-11-30")).toBe(true);
    expect(hasBackfillGap(full, "2026-09-01", "2026-11-30")).toBe(false);
    // Interior gap, not just the first date.
    expect(hasBackfillGap(full.filter((r) => r.date !== "2026-10-10"), "2026-09-01", "2026-11-30")).toBe(true);
    // Asked once and the archive had nothing: not a gap any more.
    const askedEmpty = full.map((r) =>
      r.date === "2026-10-10" ? row(r.date, { weather_source: null, temp_min_c: null }) : r,
    );
    expect(hasBackfillGap(askedEmpty, "2026-09-01", "2026-11-30")).toBe(false);
    // Backfill start inside the archive lag: nothing historical to backfill.
    expect(hasBackfillGap([], "2026-11-28", "2026-11-30")).toBe(false);
  });

  it("planRefresh re-asks an archive row that is missing daylight", async () => {
    const { planRefresh } = await load();
    const cached = dates("2026-09-01", "2026-11-30").map((d) =>
      d === "2026-11-20" ? row(d, { daylight_h: null }) : row(d),
    );
    expect(planRefresh(cached, "2026-09-01", "2026-11-30").archive).toEqual([
      { start: "2026-11-20", end: "2026-11-20" },
    ]);
  });

  it("planRefresh resumes the sweep at the cursor and covers every span within a few runs", async () => {
    const { planRefresh } = await load();
    // Eight old AQ gaps 40 days apart + the recent span: 1 reserved + 5 sweeping slots.
    const cached = dates("2026-01-01", "2026-11-30").map((d, i) => row(d, i % 40 === 0 ? { aq_fetched_at: null } : {}));
    const first = planRefresh(cached, "2026-01-01", "2026-11-30").airQuality;
    expect(first).toHaveLength(6);
    // Older gaps sweep oldest-first behind the reserved recent span.
    expect(first[1].start).toBe("2026-01-01");
    // Resuming the day after the third older span starts at the fourth.
    const resumed = planRefresh(cached, "2026-01-01", "2026-11-30", { airQuality: "2026-03-23" }).airQuality;
    expect(resumed[1].start).toBe(first[4].start);
    // Two runs that start everything they plan cover every gap, wrapping round.
    const seen = new Set<string>();
    let cursor: string | null = null;
    for (let run = 0; run < 2; run += 1) {
      const aq: { start: string; end: string }[] = planRefresh(cached, "2026-01-01", "2026-11-30", { airQuality: cursor }).airQuality;
      aq.forEach((sp) => seen.add(sp.start));
      cursor = aq[aq.length - 1].end; // a later date resumes after it
    }
    const gaps = dates("2026-01-01", "2026-11-30").filter((_, i) => i % 40 === 0 && i < 330);
    for (const g of gaps) expect(seen).toContain(g);
  });

  it("planRefresh keeps the newest air-quality span first wherever the sweep is", async () => {
    const { planRefresh } = await load();
    const cached = dates("2026-01-01", "2026-11-30").map((d, i) => row(d, i % 40 === 0 ? { aq_fetched_at: null } : {}));
    for (const c of [null, "2026-02-10", "2026-07-01", "2026-11-29", "2030-01-01"]) {
      const aq = planRefresh(cached, "2026-01-01", "2026-11-30", { airQuality: c }).airQuality;
      expect(aq[0].end).toBe("2026-11-30");
      // A cursor past every gap wraps back to the oldest.
      if (c === "2030-01-01") expect(aq[1].start).toBe("2026-01-01");
    }
  });

  it("planRefresh asks old archive dates once, recent ones until the archive supplies them", async () => {
    const { planRefresh } = await load();
    const cached = dates("2026-09-01", "2026-11-30").map((d) =>
      // Asked before, archive had nothing: an old date and a recent one.
      d === "2026-09-15" || d === "2026-11-20" ? row(d, { weather_source: null }) : row(d),
    );
    expect(planRefresh(cached, "2026-09-01", "2026-11-30").archive).toEqual([
      { start: "2026-11-20", end: "2026-11-20" },
    ]);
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
      // The sweep resumes after the last span this run started; the only AQ
      // span was the reserved recent one, so the older-gap sweep is untouched.
      archive_cursor: "2026-11-25",
      aq_cursor: null,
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
    const res = await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: "2026-11-01", now, fetchImpl: impl, retryDelayMs: 0 });
    expect(res.errors).toHaveLength(1);
    expect(res.errors[0]).toMatch(/^air-quality 2026-11-01\.\.2026-11-30: open-meteo HTTP 500: boom/);
    const rows = m.db.getEnvironmentRange("norwood-ma", "2026-11-01", today);
    expect(rows).toHaveLength(30);
    expect(rows.every((r) => r.temp_max_c === 12 && r.aq_fetched_at === null)).toBe(true);
    const state = m.readRefreshState(m.NORWOOD_MA)!;
    expect(state.status).toBe("error");
    expect(state.last_ok).toBeNull();
  });

  it("a permanent (4xx) archive failure marks the span checked so it is never re-asked", async () => {
    const m = await load();
    const backfill = "2019-01-01";
    // Eight 366-day spans are needed but only six are tried per run.
    const failing = (u: URL) => (u.searchParams.get("start_date")! < "2025-01-01" ? 400 : 200);
    const first = fakeOpenMeteo({ today, archiveStatus: failing });
    await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: backfill, now, fetchImpl: first.impl, retryDelayMs: 0 });
    const failedFirst = first.calls
      .filter((u) => u.hostname === "archive-api.open-meteo.com" && failing(u) === 400)
      .map((u) => u.searchParams.get("start_date"));
    expect(failedFirst.length).toBeGreaterThan(0);
    const second = fakeOpenMeteo({ today, archiveStatus: failing });
    await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: backfill, now, fetchImpl: second.impl, retryDelayMs: 0 });
    const secondStarts = second.calls
      .filter((u) => u.hostname === "archive-api.open-meteo.com")
      .map((u) => u.searchParams.get("start_date"));
    expect(secondStarts.filter((d) => failedFirst.includes(d))).toEqual([]);
  });

  it.each([
    ["every gap cooldown", 10 * 60_000],
    ["hourly (failure cooldown)", 60 * 60_000],
    ["daily visits", 24 * 60 * 60_000],
  ])("spans that keep failing transiently cannot starve the rest — runs %s", async (_label, stepMs) => {
    const m = await load();
    const backfill = "2019-01-01"; // eight archive spans, six per run
    const failing = (u: URL) => (u.searchParams.get("start_date")! < "2025-01-01" ? 503 : 200);
    const reached = new Set<string>();
    // The rotation is a run counter, so the visit cadence cannot alias with it.
    for (let run = 0; run < 4; run += 1) {
      const runNow = new Date(now.getTime() + run * stepMs);
      const f = fakeOpenMeteo({ today, archiveStatus: failing });
      await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: backfill, now: runNow, fetchImpl: f.impl, retryDelayMs: 0 });
      for (const u of f.calls) {
        if (u.hostname === "archive-api.open-meteo.com" && failing(u) === 200) reached.add(u.searchParams.get("start_date")!);
      }
    }
    // The healthy spans (2025 and 2026) were eventually fetched and cached.
    expect([...reached].some((d) => d < "2026-01-01")).toBe(true);
    expect([...reached].some((d) => d >= "2026-01-01")).toBe(true);
    const rows = m.db.getEnvironmentRange("norwood-ma", "2025-01-01", "2026-11-24");
    expect(rows.filter((r) => r.weather_source === "archive").length).toBeGreaterThan(600);
  });

  it("a gap the run budget deferred goes first next run, so failing gaps cannot strand it", async () => {
    const m = await load();
    const backfill = "2025-09-01";
    // Weather is complete; ten separated (unmergeable) historical AQ gaps that always 503.
    const gapDays = dates(backfill, "2026-10-31").filter((_, i) => i % 40 === 0).slice(0, 10);
    const all = dates(backfill, today);
    m.db.upsertEnvironmentWeather(
      "norwood-ma",
      all.map((date) => ({ date, temp_min_c: 1, temp_max_c: 9, precip_mm: 0, sunrise: null, sunset: null, daylight_h: 10 })),
      "archive",
      "2026-11-29T00:00:00.000Z",
    );
    m.db.upsertEnvironmentAirQuality(
      "norwood-ma",
      all.filter((d) => !gapDays.includes(d)).map((date) => ({ date, pm25_mean: 4, us_aqi_max: 15 })),
      "2026-11-29T00:00:00.000Z",
    );
    let t = 0;
    const started = new Set<string>();
    // Each fetch costs a quarter budget: forecast + recent span + one failing
    // (retried) gap use it all, so every run defers the other planned gaps.
    for (let run = 0; run < 10; run += 1) {
      const { impl } = fakeOpenMeteo({ today });
      const fetchImpl = vi.fn(async (url: string) => {
        t += m.RUN_BUDGET_MS / 4;
        const u = new URL(url);
        if (u.hostname === "air-quality-api.open-meteo.com" && u.searchParams.get("start_date")! < "2026-11-01") {
          started.add(u.searchParams.get("start_date")!);
          return new Response("upstream", { status: 503 });
        }
        return impl(url);
      });
      const res = await m.runEnvironmentRefresh({
        loc: m.NORWOOD_MA,
        backfillStart: backfill,
        now: new Date(now.getTime() + run * 60 * 60_000),
        fetchImpl,
        clock: () => t,
        retryDelayMs: 0,
      });
      expect(res.deferred).toBe(4);
      t += m.RUN_BUDGET_MS; // next run gets a fresh budget
    }
    // One gap per run, each a different one: all ten were tried in ten runs.
    expect([...started].sort()).toEqual(gapDays);
  });

  it("a transient archive failure is retried on the next run", async () => {
    const m = await load();
    const first = fakeOpenMeteo({ today, archiveStatus: () => 503 });
    await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: "2026-09-01", now, fetchImpl: first.impl, retryDelayMs: 0 });
    const second = fakeOpenMeteo({ today });
    await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: "2026-09-01", now, fetchImpl: second.impl, retryDelayMs: 0 });
    expect(second.calls[0].hostname).toBe("archive-api.open-meteo.com");
    expect(second.calls[0].searchParams.get("start_date")).toBe("2026-09-01");
  });

  it("air quality: empty-but-OK old spans are marked asked, and the recent span always runs", async () => {
    const m = await load();
    // Seven separated historical AQ gaps (weather cached, AQ never asked).
    const backfill = "2026-01-01";
    const gapDays = [0, 32, 64, 96, 128, 160, 192].map((k) => {
      const d = new Date(Date.parse(`${backfill}T00:00:00Z`) + k * 86_400_000);
      return d.toISOString().slice(0, 10);
    });
    m.db.upsertEnvironmentAirQuality(
      "norwood-ma",
      dates(backfill, today).filter((d) => !gapDays.includes(d)).map((date) => ({ date, pm25_mean: 4, us_aqi_max: 15 })),
      "2026-11-29T00:00:00.000Z",
    );
    const first = fakeOpenMeteo({ today, aqEmptyBefore: "2026-11-01" });
    await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: backfill, now, fetchImpl: first.impl, retryDelayMs: 0 });
    const aqStarts = first.calls
      .filter((u) => u.hostname === "air-quality-api.open-meteo.com")
      .map((u) => u.searchParams.get("start_date"));
    // The recent span is asked even though old gaps outnumber the cap.
    expect(aqStarts[0]).toBe("2026-11-28");
    const second = fakeOpenMeteo({ today, aqEmptyBefore: "2026-11-01" });
    await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: backfill, now, fetchImpl: second.impl, retryDelayMs: 0 });
    const secondStarts = second.calls
      .filter((u) => u.hostname === "air-quality-api.open-meteo.com")
      .map((u) => u.searchParams.get("start_date")!);
    // The five old gaps asked last time (empty answer) are not asked again.
    const askedFirst = new Set(aqStarts.slice(1));
    expect(secondStarts.filter((d) => askedFirst.has(d))).toEqual([]);
    expect(secondStarts).toContain("2026-11-28");
  });

  it("upgrades an environment_daily created before archive_checked_at existed", async () => {
    vi.resetModules();
    const file = newDbFile();
    const raw = new Database(file);
    raw.exec(`CREATE TABLE environment_daily (
      location_key TEXT NOT NULL, date TEXT NOT NULL, temp_min_c REAL, temp_max_c REAL, precip_mm REAL,
      sunrise TEXT, sunset TEXT, daylight_h REAL, weather_source TEXT, weather_fetched_at TEXT,
      pm25_mean REAL, us_aqi_max REAL, aq_fetched_at TEXT, PRIMARY KEY (location_key, date))`);
    raw.prepare("INSERT INTO environment_daily (location_key, date, temp_min_c, weather_source) VALUES ('norwood-ma', ?, 3, 'archive')").run(today);
    raw.close();
    process.env.WHOOP_DB_PATH = file;
    const db = await import("@/lib/db");
    db.markEnvironmentArchiveChecked("norwood-ma", [today], now.toISOString());
    expect(db.getEnvironmentRange("norwood-ma", today, today)[0]).toMatchObject({
      temp_min_c: 3,
      archive_checked_at: now.toISOString(),
    });
  });

  it("a null air-quality reading never erases a cached one", async () => {
    const m = await load();
    m.db.upsertEnvironmentAirQuality("norwood-ma", [{ date: today, pm25_mean: 9, us_aqi_max: 40 }], now.toISOString());
    m.db.upsertEnvironmentAirQuality("norwood-ma", [{ date: today, pm25_mean: null, us_aqi_max: null }], "2026-11-30T18:00:00.000Z");
    expect(m.db.getEnvironmentRange("norwood-ma", today, today)[0]).toMatchObject({
      pm25_mean: 9,
      us_aqi_max: 40,
      aq_fetched_at: "2026-11-30T18:00:00.000Z",
    });
  });

  it("stops starting requests once the run budget is spent, well inside the lock lease", async () => {
    const m = await load();
    expect(m.RUN_BUDGET_MS + 2 * 15_000 + 5_000).toBeLessThan(m.REFRESH_LOCK_TTL_MS);
    let t = 0;
    const { impl } = fakeOpenMeteo({ today });
    const slow = vi.fn(async (url: string) => {
      t += m.RUN_BUDGET_MS; // every request "takes" the whole budget
      return impl(url);
    });
    const res = await m.runEnvironmentRefresh({
      loc: m.NORWOOD_MA,
      backfillStart: "2026-09-01",
      now,
      fetchImpl: slow,
      clock: () => t,
    });
    expect(slow).toHaveBeenCalledTimes(1);
    expect(res.deferred).toBe(2); // forecast + air quality wait for the next run
    expect(res.errors).toEqual([]);
  });

  it("onlyIfDue re-checks the cooldown under the lock (a queued callback does not re-run)", async () => {
    const m = await load();
    const first = fakeOpenMeteo({ today });
    await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: "2026-09-01", now, fetchImpl: first.impl });
    const second = fakeOpenMeteo({ today });
    const res = await m.runEnvironmentRefresh({
      loc: m.NORWOOD_MA,
      backfillStart: "2026-09-01",
      now: new Date(now.getTime() + 60_000),
      fetchImpl: second.impl,
      onlyIfDue: true,
    });
    expect(res.ran).toBe(false);
    expect(second.impl).not.toHaveBeenCalled();
    // The lock was released: a forced run can take it.
    const third = await m.runEnvironmentRefresh({ loc: m.NORWOOD_MA, backfillStart: "2026-09-01", now, fetchImpl: second.impl });
    expect(third.ran).toBe(true);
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
