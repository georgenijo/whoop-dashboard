// @vitest-environment node
//
// GET/PUT /api/me/devices against a real temp SQLite file, two users.
import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const auth = vi.hoisted(() => ({ userId: 1, calls: 0, reject: false }));
vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => {
    auth.calls++;
    if (auth.reject) throw new Response("Unauthorized", { status: 401 });
    return {
      user: { id: auth.userId, email: null, name: null, apple_sub: `sub-${auth.userId}`, timezone: null },
      source: "ios" as const,
    };
  }),
}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "devices-route-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
new Database(dbFile).close();

type RouteModule = typeof import("./route");
let route: RouteModule;
let settings: typeof import("@/lib/db/user_settings");

const A = 1; // whoop integration + rows
const B = 2; // healthkit rows only

beforeAll(async () => {
  const { openWrite } = await import("@/lib/db/connection");
  openWrite();
  const d = new Database(dbFile);
  try {
    for (const u of [A, B]) d.prepare("INSERT OR IGNORE INTO users (id) VALUES (?)").run(u);
    d.prepare(
      "INSERT INTO integrations (user_id, provider, access_token, refresh_token, expires_at, updated_at) VALUES (?, 'whoop', 'a', 'r', '2030-01-01T00:00:00Z', '2026-03-02T00:00:00Z')",
    ).run(A);
    d.prepare("INSERT INTO recovery (user_id, date, recovery_score) VALUES (?, '2026-03-02', 70)").run(A);
    d.prepare("INSERT INTO daily_steps (user_id, date, steps, source) VALUES (?, '2026-03-03', 900, 'apple_health')").run(B);
  } finally {
    d.close();
  }
  route = await import("./route");
  settings = await import("@/lib/db/user_settings");
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

beforeEach(() => {
  process.env.MULTI_DEVICE = "1";
  auth.userId = A;
  auth.calls = 0;
  auth.reject = false;
});
afterEach(() => {
  delete process.env.MULTI_DEVICE;
});

const url = "http://localhost/api/me/devices";
const put = (body: unknown, raw?: string) =>
  route.PUT(
    new Request(url, {
      method: "PUT",
      headers: { "Content-Type": "application/json" },
      body: raw ?? JSON.stringify(body),
    }),
  );

describe("flag", () => {
  it.each([undefined, "0", "true", ""])("MULTI_DEVICE=%s: both verbs 404 before auth", async (v) => {
    if (v === undefined) delete process.env.MULTI_DEVICE;
    else process.env.MULTI_DEVICE = v;
    expect((await route.GET(new Request(url))).status).toBe(404);
    expect((await put({ main_device: "whoop" })).status).toBe(404);
    expect(auth.calls).toBe(0);
    expect(settings.getUserSettings(A)).toBeNull();
  });
});

describe("auth", () => {
  it("passes a rejected session through as 401", async () => {
    auth.reject = true;
    expect((await route.GET(new Request(url))).status).toBe(401);
    expect((await put({ main_device: "whoop" })).status).toBe(401);
  });
});

describe("GET", () => {
  it("returns the caller's devices only", async () => {
    const a = await (await route.GET(new Request(url))).json();
    expect(a.main_device).toBe("whoop");
    expect(a.devices.find((d: { id: string }) => d.id === "whoop").connected).toBe(true);
    expect(a.devices.find((d: { id: string }) => d.id === "apple_health").connected).toBe(false);
    auth.userId = B;
    const b = await (await route.GET(new Request(url))).json();
    expect(b.main_device).toBeNull();
    expect(b.devices.find((d: { id: string }) => d.id === "apple_health")).toMatchObject({
      connected: true,
      last_data_date: "2026-03-03",
    });
  });
});

describe("PUT", () => {
  it("validates the device and the body", async () => {
    expect((await put({ main_device: "fitbit" })).status).toBe(400);
    expect((await put({})).status).toBe(400);
    expect((await put(null, "not json")).status).toBe(400);
    expect((await put(null, "null")).status).toBe(400);
    const notConnected = await put({ main_device: "oura" });
    expect(notConnected.status).toBe(409);
    expect((await notConnected.json()).error).toBe("not_connected");
    expect((await put({ main_device: "apple_health" })).status).toBe(409);
    // Garmin can be main but this user has no key.
    expect((await put({ main_device: "garmin" })).status).toBe(409);
    expect(settings.getUserSettings(A)).toBeNull();
  });

  it("sets the main device for the authenticated user only", async () => {
    auth.userId = B;
    const res = await put({ main_device: "apple_health" });
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body.main_device).toBe("apple_health");
    expect(body.devices.find((d: { id: string }) => d.id === "apple_health").is_main).toBe(true);
    expect(settings.getUserSettings(B)?.primary_device).toBe("apple_health");
    // A user cannot be targeted through the body.
    expect(settings.getUserSettings(A)).toBeNull();
    const res2 = await put({ main_device: "whoop", user_id: A });
    expect(res2.status).toBe(409);
    expect(settings.getUserSettings(A)).toBeNull();
  });
});
