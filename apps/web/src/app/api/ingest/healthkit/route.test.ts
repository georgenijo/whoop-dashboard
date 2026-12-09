// @vitest-environment node
//
// POST /api/ingest/healthkit: the daily_metrics extension, against a real temp
// SQLite file with two users. Older clients (no daily_metrics) must keep working.
import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const auth = vi.hoisted(() => ({ userId: 1, reject: false }));
vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => {
    if (auth.reject) throw new Response("Unauthorized", { status: 401 });
    return {
      user: { id: auth.userId, email: null, name: null, apple_sub: `sub-${auth.userId}`, timezone: null },
      source: "ios" as const,
    };
  }),
}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "hk-ingest-route-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

let route: typeof import("./route");

beforeAll(async () => {
  const { openWrite } = await import("@/lib/db/connection");
  openWrite()?.close();
  const d = new Database(dbFile);
  for (const u of [1, 2]) d.prepare("INSERT OR IGNORE INTO users (id) VALUES (?)").run(u);
  d.close();
  route = await import("./route");
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

const post = (body: unknown) =>
  route.POST(
    new Request("http://localhost/api/ingest/healthkit", {
      method: "POST",
      body: typeof body === "string" ? body : JSON.stringify(body),
    }),
  );

const count = (userId: number) => {
  const d = new Database(dbFile);
  try {
    return (d.prepare("SELECT COUNT(*) AS n FROM apple_recovery WHERE user_id = ?").get(userId) as { n: number }).n;
  } finally {
    d.close();
  }
};

describe("POST /api/ingest/healthkit daily_metrics", () => {
  it("rejects an unauthenticated call before writing", async () => {
    auth.reject = true;
    const res = await post({ daily_metrics: [{ date: "2026-03-02", resting_hr: 50 }] });
    auth.reject = false;
    expect(res.status).toBe(401);
    expect(count(1)).toBe(0);
  });

  it("still accepts the old body shape (no daily_metrics)", async () => {
    const res = await post({ workouts: [], daily: [{ date: "2026-03-02", steps: 1000 }] });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({
      steps: { upserted: 1, skipped: 0 },
      daily_metrics: { upserted: 0, skipped: 0 },
    });
  });

  it("validates the payload shape and size", async () => {
    expect((await post("{not json")).status).toBe(400);
    const notArray = await post({ daily_metrics: { date: "2026-03-02" } });
    expect(notArray.status).toBe(400);
    expect(await notArray.json()).toEqual({ error: "daily_metrics_must_be_array" });
    const tooMany = await post({
      daily_metrics: Array.from({ length: 121 }, () => ({ date: "2026-03-02", resting_hr: 50 })),
    });
    expect(tooMany.status).toBe(400);
    expect(await tooMany.json()).toEqual({ error: "daily_metrics_batch_too_large" });
    expect(count(1)).toBe(0);
  });

  it("upserts for the authenticated user only, skips bad rows, and replays cleanly", async () => {
    const body = {
      daily_metrics: [
        { date: "2026-03-02", resting_hr: 50, hrv_sdnn_ms: 45 },
        { date: "2026-03-03", resting_hr: 9999 },
        { date: "garbage", resting_hr: 50 },
      ],
    };
    const first = await post(body);
    expect(first.status).toBe(200);
    expect((await first.json()).daily_metrics).toEqual({ upserted: 1, skipped: 2 });
    expect(count(1)).toBe(1);
    expect(count(2)).toBe(0);
    const again = await post(body);
    expect((await again.json()).daily_metrics).toEqual({ upserted: 1, skipped: 2 });
    expect(count(1)).toBe(1);

    auth.userId = 2;
    await post({ daily_metrics: [{ date: "2026-03-02", resting_hr: 60 }] });
    auth.userId = 1;
    expect(count(2)).toBe(1);
    const d = new Database(dbFile);
    const rhr = (u: number) =>
      (d.prepare("SELECT rhr FROM apple_recovery WHERE user_id = ?").get(u) as { rhr: number }).rhr;
    expect([rhr(1), rhr(2)]).toEqual([50, 60]);
    d.close();
  });
});
