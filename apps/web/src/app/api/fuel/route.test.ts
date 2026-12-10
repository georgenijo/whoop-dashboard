// @vitest-environment node
//
// The /api/fuel routes against a real temp SQLite file, two users.
import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const auth = vi.hoisted(() => ({ userId: 1 }));
vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => ({
    user: { id: auth.userId, email: null, name: null, apple_sub: `sub-${auth.userId}`, timezone: "UTC" },
    source: "ios" as const,
  })),
}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "fuel-route-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

let day: typeof import("./route");
let profile: typeof import("./profile/route");
let entries: typeof import("./entries/route");
let entry: typeof import("./entries/[id]/route");
let fuel: typeof import("@/lib/db/fuel");

const A = 1;
const B = 2;
const TODAY = new Date().toISOString().slice(0, 10);

beforeAll(async () => {
  const { openWrite } = await import("@/lib/db/connection");
  openWrite()?.close();
  const d = new Database(dbFile);
  try {
    for (const u of [A, B]) d.prepare("INSERT OR IGNORE INTO users (id) VALUES (?)").run(u);
    // A 6 mi run today: 2,720 kJ = 650 kcal.
    d.prepare(
      `INSERT INTO workouts (id, user_id, date, sport, duration_sec, kilojoule, distance_m, raw)
       VALUES ('run-1', ?, ?, 'running', 3000, 2719.6, 9656, json_object('start', ?))`,
    ).run(A, TODAY, `${TODAY}T12:00:00.000Z`);
  } finally {
    d.close();
  }
  day = await import("./route");
  profile = await import("./profile/route");
  entries = await import("./entries/route");
  entry = await import("./entries/[id]/route");
  fuel = await import("@/lib/db/fuel");
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

beforeEach(() => {
  auth.userId = A;
});

const json = (method: string, url: string, body?: unknown) =>
  new Request(url, {
    method,
    headers: { "Content-Type": "application/json" },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });

const slider = {
  name: "Hot slider", quantity: 2, unit: "slider", step: 1,
  per_unit: { kcal: 680, protein_g: 31, carbs_g: 42, fat_g: 43 },
  source: "published", source_title: "Dave's nutrition", source_url: null, confidence: "high", note: null,
};
const sauce = { ...slider, name: "Dave's Sauce", quantity: 1, per_unit: { kcal: 290, protein_g: 0, carbs_g: 3, fat_g: 30 }, confidence: "low" };

describe("first run", () => {
  it("has no profile and offers a suggestion until the questions are answered", async () => {
    const res = await day.GET(new Request("http://localhost/api/fuel"));
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body).toMatchObject({ date: TODAY, profile: null, target: null, meals: [], history: [] });
    expect(body.suggestion).toMatchObject({ goal: "train", base_kcal: 2200, base_source: "A starting point" });
    // Today's row asks for the summary only.
    const summary = await (await day.GET(new Request("http://localhost/api/fuel?summary=1"))).json();
    expect(summary).toMatchObject({ date: TODAY, profile: null, target: null, history: [] });
    expect(summary.suggestion).toBeUndefined();
  });

  it("validates and saves the answers, then targets base plus today's run", async () => {
    const bad = await profile.PUT(json("PUT", "http://localhost/api/fuel/profile", { goal: "bulk", base_kcal: 2150, protein_g: 130, fat_g: 65 }));
    expect(bad.status).toBe(400);
    const res = await profile.PUT(
      json("PUT", "http://localhost/api/fuel/profile", {
        goal: "train", base_kcal: 2150, protein_g: 130, fat_g: 65, weight_kg: 72, training_for: "  Half marathon in March ",
      }),
    );
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.profile).toMatchObject({ goal: "train", base_kcal: 2150, training_for: "Half marathon in March" });
    expect(body.target).toMatchObject({ kcal: 2800, workout_kcal: 650, carbs_g: 424 });
  });
});

describe("logging", () => {
  it("logs the items with quantities applied, once per estimate, and Undo removes them", async () => {
    const estimate = fuel.saveFuelEstimate(A, {
      origin: "sheet", date: TODAY, meal: "dinner", place: "Dave's Hot Chicken", items: [slider as never, sauce as never],
    })!;
    const body = {
      date: TODAY, meal: "dinner", eaten_at: `${TODAY}T23:42:00Z`, place: "Dave's Hot Chicken",
      estimate_id: estimate.id, items: [slider, { ...sauce, quantity: 0 }],
    };
    const first = await entries.POST(json("POST", "http://localhost/api/fuel/entries", body));
    expect(first.status).toBe(201);
    const logged = await first.json();
    expect(logged.ids).toHaveLength(1);
    expect(logged.day.totals).toEqual({ kcal: 1360, protein_g: 62, carbs_g: 84, fat_g: 86 });
    expect(logged.day.meals[0]).toMatchObject({ meal: "dinner", place: "Dave's Hot Chicken", kcal: 1360 });

    const again = await entries.POST(json("POST", "http://localhost/api/fuel/entries", body));
    expect(again.status).toBe(200);
    expect((await again.json()).deduped).toBe(true);

    // B can't see or undo A's estimate.
    auth.userId = B;
    const foreign = await entries.DELETE(new Request(`http://localhost/api/fuel/entries?estimate_id=${estimate.id}`, { method: "DELETE" }));
    expect(foreign.status).toBe(404);
    expect((await (await day.GET(new Request("http://localhost/api/fuel"))).json()).meals).toEqual([]);

    auth.userId = A;
    const undo = await entries.DELETE(new Request(`http://localhost/api/fuel/entries?estimate_id=${estimate.id}`, { method: "DELETE" }));
    expect(await undo.json()).toMatchObject({ removed: 1, day: { totals: { kcal: 0 } } });
  });

  it("rejects bad items and unknown estimates", async () => {
    const empty = await entries.POST(json("POST", "http://localhost/api/fuel/entries", { items: [] }));
    expect(empty.status).toBe(400);
    const allRemoved = await entries.POST(json("POST", "http://localhost/api/fuel/entries", { items: [{ ...slider, quantity: 0 }] }));
    expect((await allRemoved.json()).error).toBe("every item was removed");
    const unknown = await entries.POST(
      json("POST", "http://localhost/api/fuel/entries", { estimate_id: "00000000-0000-0000-0000-000000000000", items: [slider] }),
    );
    expect(unknown.status).toBe(404);
  });

  it("deletes one row, only for its owner", async () => {
    const res = await entries.POST(json("POST", "http://localhost/api/fuel/entries", { meal: "snack", items: [{ ...slider, name: "Banana", quantity: 1, source: "typed" }] }));
    const [id] = (await res.json()).ids as number[];
    const ctx = { params: Promise.resolve({ id: String(id) }) };
    auth.userId = B;
    expect((await entry.DELETE(new Request("http://localhost", { method: "DELETE" }), ctx)).status).toBe(404);
    auth.userId = A;
    expect((await entry.DELETE(new Request("http://localhost", { method: "DELETE" }), ctx)).status).toBe(204);
  });
});
