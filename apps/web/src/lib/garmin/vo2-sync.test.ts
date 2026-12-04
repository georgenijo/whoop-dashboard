// @vitest-environment node
import { mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "garmin-vo2-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 7).toString("base64");

const NOW = new Date("2026-12-04T12:00:00Z");
const MAXMET = "/metrics-service/metrics/maxmet/daily/";

type Mods = {
  sync: typeof import("./sync");
  client: typeof import("./client");
  garminDb: typeof import("@/lib/db/garmin");
};
let m: Mods;

beforeAll(async () => {
  new Database(dbFile).close();
  const conn = await import("@/lib/db/connection");
  conn.openWrite()?.close();
  const db = new Database(dbFile);
  for (const id of [1, 2]) db.prepare("INSERT OR IGNORE INTO users (id, timezone) VALUES (?, 'UTC')").run(id);
  db.close();
  m = {
    sync: await import("./sync"),
    client: await import("./client"),
    garminDb: await import("@/lib/db/garmin"),
  };
});

beforeEach(() => {
  process.env.GARMIN = "1";
  m.sync.clearGarminTokenCache();
  const db = new Database(dbFile);
  for (const t of ["workouts", "garmin_activities", "garmin_vo2max", "sync_logs", "integrations", "daily_summary"]) {
    db.prepare(`DELETE FROM ${t}`).run();
  }
  db.close();
});

afterEach(() => {
  delete process.env.GARMIN;
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

type Window = { from: string; to: string };

/** A Garmin fake: token endpoint, empty activity list, and a scripted maxmet. */
function garmin(maxmet: (w: Window) => Response | unknown[]) {
  const exp = Math.floor(NOW.getTime() / 1000) + 86_400;
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const token = `${b64({ alg: "x" })}.${b64({ exp })}.s`;
  const windows: Window[] = [];
  const auth: (string | null)[] = [];
  const fetchImpl = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input);
    if (url.includes("personalapitoken-service")) return new Response(token);
    if (url.includes(MAXMET)) {
      const [from, to] = url.split(MAXMET)[1].split("/");
      const w = { from, to };
      windows.push(w);
      auth.push((init?.headers as Record<string, string> | undefined)?.Authorization ?? null);
      const out = maxmet(w);
      return out instanceof Response ? out : Response.json(out);
    }
    return Response.json([]);
  }) as unknown as typeof fetch;
  return { fetchImpl, windows, auth, token };
}

function entry(date: string, precise: number, rounded = Math.round(precise)) {
  return {
    generic: { calendarDate: date, vo2MaxPreciseValue: precise, vo2MaxValue: rounded, sport: "RUNNING", subSport: "GENERIC" },
    cycling: null,
  };
}

const stored = () =>
  new Database(dbFile, { readonly: true })
    .prepare("SELECT user_id, calendar_date, sport, value_precise, value FROM garmin_vo2max ORDER BY calendar_date, sport")
    .all() as { user_id: number; calendar_date: string; sport: string; value_precise: number | null; value: number | null }[];

async function connect(fetchImpl: typeof fetch) {
  await m.sync.saveGarminKey(1, "personal-key", fetchImpl);
}

const dayMs = 86_400_000;
const spanDays = (w: Window) => (Date.parse(w.to) - Date.parse(w.from)) / dayMs + 1;

describe("VO2 max sync", () => {
  it("backfills about a year in contiguous windows of at most 28 days, newest first", async () => {
    const g = garmin(() => []);
    await connect(g.fetchImpl);
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl, now: NOW });
    expect(r.success).toBe(true);

    expect(g.windows).toHaveLength(13);
    expect(g.windows[0].to).toBe("2026-12-04");
    for (const w of g.windows) expect(spanDays(w)).toBeLessThanOrEqual(m.client.VO2_MAX_WINDOW_DAYS);
    // Newest first, no gaps and no overlaps.
    for (let i = 1; i < g.windows.length; i++) {
      expect(Date.parse(g.windows[i].to) + dayMs).toBe(Date.parse(g.windows[i - 1].from));
    }
    const oldest = g.windows[g.windows.length - 1].from;
    expect((Date.parse("2026-12-04") - Date.parse(oldest)) / dayMs + 1).toBe(m.sync.GARMIN_VO2_BACKFILL_DAYS);
    // Every maxmet call carries the bearer token, never the personal key.
    expect(new Set(g.auth)).toEqual(new Set([`Bearer ${g.token}`]));
    expect(JSON.stringify(g.windows)).not.toContain("personal-key");
  });

  it("stores the rows and then only re-reads the recent window", async () => {
    const g = garmin((w) => (w.to === "2026-12-04" ? [entry("2026-11-30", 44.3), entry("2026-12-02", 44.9)] : []));
    await connect(g.fetchImpl);
    const first = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl, now: NOW });
    expect(first.vo2_synced).toBe(2);
    expect(stored()).toEqual([
      { user_id: 1, calendar_date: "2026-11-30", sport: "running", value_precise: 44.3, value: 44 },
      { user_id: 1, calendar_date: "2026-12-02", sport: "running", value_precise: 44.9, value: 45 },
    ]);

    g.windows.length = 0;
    const second = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl, now: NOW });
    expect(g.windows).toEqual([{ from: "2026-11-07", to: "2026-12-04" }]);
    expect(second.vo2_synced).toBe(2);
    expect(stored()).toHaveLength(2); // upsert, not duplicate
  });

  it("refreshes a revised estimate in place, and keeps cycling as its own series", async () => {
    let revised = false;
    const g = garmin((w) =>
      w.to !== "2026-12-04"
        ? []
        : [
            entry("2026-12-01", revised ? 45.2 : 44.6),
            { generic: null, cycling: { calendarDate: "2026-12-01", vo2MaxPreciseValue: 50.4, vo2MaxValue: 50, sport: "CYCLING" } },
          ],
    );
    await connect(g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl, now: NOW });
    revised = true;
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl, now: NOW });
    expect(stored().map((r) => [r.sport, r.value_precise])).toEqual([
      ["cycling", 50.4],
      ["running", 45.2],
    ]);
  });

  it("does not repeat the long backfill on every tick for a user with no VO2 max", async () => {
    const g = garmin(() => []);
    await connect(g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl, now: NOW });
    expect(g.windows).toHaveLength(13);
    g.windows.length = 0;
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl, now: new Date(NOW.getTime() + 30 * 60_000) });
    expect(g.windows).toHaveLength(1);
    // A day later the backfill is allowed to try again.
    g.windows.length = 0;
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl, now: new Date(NOW.getTime() + 25 * 3_600_000) });
    expect(g.windows).toHaveLength(13);
  });

  it("never fails the sync: a rejected maxmet call is swallowed, a failed old window keeps newer data", async () => {
    const forbidden = garmin(() => new Response("no", { status: 403 }));
    await connect(forbidden.fetchImpl);
    const r1 = await m.sync.runGarminSync({ userId: 1, fetchImpl: forbidden.fetchImpl, now: NOW });
    expect(r1).toMatchObject({ success: true, vo2_synced: 0 });
    expect(forbidden.windows).toHaveLength(1); // credential problem: stop at once
    expect(stored()).toEqual([]);

    m.sync.clearGarminTokenCache();
    const flaky = garmin((w) =>
      w.to === "2026-12-04" ? [entry("2026-12-03", 44.1)] : new Response("boom", { status: 500 }),
    );
    const r2 = await m.sync.runGarminSync({ userId: 1, fetchImpl: flaky.fetchImpl, now: NOW });
    expect(r2).toMatchObject({ success: true, vo2_synced: 1 });
    expect(flaky.windows).toHaveLength(2); // newest landed, then the 500 ended the phase
    expect(stored()).toHaveLength(1);
  });

  it("is a no-op with the flag off", async () => {
    const g = garmin(() => [entry("2026-12-03", 44.1)]);
    await connect(g.fetchImpl);
    process.env.GARMIN = "0";
    const r = await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl, now: NOW });
    expect(r.skipped).toBe("disabled");
    expect(g.windows).toEqual([]);
  });

  it("reads back per user, in range, oldest first", async () => {
    const g = garmin((w) =>
      w.to === "2026-12-04" ? [entry("2026-12-02", 44.9), entry("2026-11-20", 44.0), entry("2026-10-01", 43.0)] : [],
    );
    await connect(g.fetchImpl);
    await m.sync.runGarminSync({ userId: 1, fetchImpl: g.fetchImpl, now: NOW });
    expect(m.garminDb.getGarminVo2Max(1, "2026-11-01", "2026-12-04")).toEqual([
      { date: "2026-11-20", sport: "running", vo2max: 44 },
      { date: "2026-12-02", sport: "running", vo2max: 44.9 },
    ]);
    // The precise value is preferred, but a row that only has the rounded one still reads.
    const db = new Database(dbFile);
    db.prepare("UPDATE garmin_vo2max SET value_precise = NULL WHERE calendar_date = '2026-12-02'").run();
    db.close();
    expect(m.garminDb.getGarminVo2Max(1, "2026-12-01", "2026-12-04")[0].vo2max).toBe(45);
    // Another tenant sees nothing.
    expect(m.garminDb.getGarminVo2Max(2, "2026-01-01", "2026-12-31")).toEqual([]);
  });
});
