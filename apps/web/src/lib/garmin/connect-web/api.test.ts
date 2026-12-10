// @vitest-environment node
import { mkdtempSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "garmin-connect-api-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 5).toString("base64");
process.env.GARMIN_CONNECT_CONSUMER_KEY = "test-consumer-key";
process.env.GARMIN_CONNECT_CONSUMER_SECRET = "test-consumer-secret";
new Database(dbFile).close();

let api: typeof import("./api");
let tokens: typeof import("./tokens");
let adapterMod: typeof import("./index");

beforeAll(async () => {
  const conn = await import("@/lib/db/connection");
  conn.openWrite()?.close();
  const db = new Database(dbFile);
  db.prepare("INSERT OR IGNORE INTO users (id) VALUES (1)").run();
  db.prepare("INSERT OR IGNORE INTO users (id) VALUES (2)").run();
  db.close();
  api = await import("./api");
  tokens = await import("./tokens");
  adapterMod = await import("./index");
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

const NOW = Date.parse("2026-12-10T12:00:00Z");

function seed(userId: number, expiresAt: string, access = "OLD-access") {
  tokens.saveConnectTokens(userId, {
    oauth1: { token: "O1", secret: "S1", mfa_token: "M1" },
    oauth2: { access_token: access, refresh_token: "R2", expires_at: expiresAt },
  });
}

beforeEach(() => {
  tokens.removeConnectTokens(1);
  tokens.removeConnectTokens(2);
});

type Seen = { url: string; method: string; auth: string; body: string };

function scripted(handler: (seen: Seen) => Response | undefined) {
  const calls: Seen[] = [];
  const fetchImpl = (async (input: RequestInfo | URL, init?: RequestInit) => {
    const headers = init?.headers as Record<string, string> | undefined;
    const seen: Seen = {
      url: String(input),
      method: init?.method ?? "GET",
      auth: headers?.Authorization ?? "",
      body: typeof init?.body === "string" ? init.body : "",
    };
    calls.push(seen);
    const res = handler(seen);
    if (res) return res;
    if (seen.url.endsWith("/oauth/exchange/user/2.0")) {
      return Response.json({ access_token: "NEW-access", refresh_token: "R2b", expires_in: 3600 });
    }
    throw new Error(`unexpected ${seen.method} ${seen.url}`);
  }) as typeof fetch;
  return { fetchImpl, calls };
}

describe("authenticated Garmin Connect calls", () => {
  it("uses a still-valid access token without refreshing", async () => {
    seed(1, new Date(NOW + 3600_000).toISOString());
    const { fetchImpl, calls } = scripted((s) => (s.url.endsWith("/workout-service/workout") ? Response.json({ workoutId: 123456789 }) : undefined));
    const id = await api.apiCreateWorkout(1, { workoutName: "x" }, { fetchImpl, now: () => NOW });
    expect(id).toBe("123456789");
    expect(calls).toHaveLength(1);
    expect(calls[0].auth).toBe("Bearer OLD-access");
  });

  it("refreshes an expired OAuth2 token through the OAuth1 grant, stores it, then calls", async () => {
    seed(1, new Date(NOW - 60_000).toISOString());
    const { fetchImpl, calls } = scripted((s) => (s.url.endsWith("/workout-service/workout") ? Response.json({ workoutId: "42" }) : undefined));
    await api.apiCreateWorkout(1, { workoutName: "x" }, { fetchImpl, now: () => NOW });
    expect(calls.map((c) => new URL(c.url).pathname)).toEqual(["/oauth-service/oauth/exchange/user/2.0", "/workout-service/workout"]);
    expect(calls[0].auth).toMatch(/oauth_token="O1"/);
    expect(calls[1].auth).toBe("Bearer NEW-access");
    expect(tokens.loadConnectTokens(1).oauth2.access_token).toBe("NEW-access");
    expect(tokens.getConnectState(1)).toBe("connected");
  });

  it("on a 401 refreshes once and retries the call", async () => {
    seed(1, new Date(NOW + 3600_000).toISOString());
    let first = true;
    const { fetchImpl, calls } = scripted((s) => {
      if (s.url.endsWith("/workout-service/workout")) {
        if (first) {
          first = false;
          return new Response("", { status: 401 });
        }
        return Response.json({ workoutId: 7 });
      }
      return undefined;
    });
    await expect(api.apiCreateWorkout(1, {}, { fetchImpl, now: () => NOW })).resolves.toBe("7");
    expect(calls.map((c) => new URL(c.url).pathname)).toEqual([
      "/workout-service/workout",
      "/oauth-service/oauth/exchange/user/2.0",
      "/workout-service/workout",
    ]);
  });

  it("a revoked OAuth1 grant flags the connection and asks for a reconnect", async () => {
    seed(1, new Date(NOW - 60_000).toISOString());
    const { fetchImpl } = scripted((s) => (s.url.endsWith("/exchange/user/2.0") ? new Response("", { status: 401 }) : undefined));
    await expect(api.apiCreateWorkout(1, {}, { fetchImpl, now: () => NOW })).rejects.toMatchObject({ code: "needs_reconnect" });
    expect(tokens.getConnectState(1)).toBe("needs_reconnect");
    // From now on no request is made at all.
    const again = scripted(() => {
      throw new Error("must not call Garmin");
    });
    await expect(api.apiCreateWorkout(1, {}, { fetchImpl: again.fetchImpl, now: () => NOW })).rejects.toMatchObject({
      code: "needs_reconnect",
    });
    expect(again.calls).toHaveLength(0);
  });

  it("a Garmin 403 on a call also flags the connection", async () => {
    seed(1, new Date(NOW + 3600_000).toISOString());
    const { fetchImpl } = scripted((s) => (s.url.includes("/workout-service/") ? new Response("", { status: 403 }) : undefined));
    await expect(api.apiScheduleWorkout(1, "55", "2026-12-12", { fetchImpl, now: () => NOW })).rejects.toMatchObject({
      code: "needs_reconnect",
    });
    expect(tokens.getConnectState(1)).toBe("needs_reconnect");
  });

  it("maps 429 and 5xx without flagging the connection", async () => {
    seed(1, new Date(NOW + 3600_000).toISOString());
    const limited = scripted(() => new Response("", { status: 429, headers: { "retry-after": "120" } }));
    await expect(api.apiCreateWorkout(1, {}, { fetchImpl: limited.fetchImpl, now: () => NOW })).rejects.toMatchObject({
      code: "rate_limited",
      retryAfterS: 120,
    });
    const down = scripted(() => new Response("", { status: 503 }));
    await expect(api.apiCreateWorkout(1, {}, { fetchImpl: down.fetchImpl, now: () => NOW })).rejects.toMatchObject({ code: "unreachable" });
    expect(tokens.getConnectState(1)).toBe("connected");
  });

  it("never touches another user's tokens", async () => {
    seed(1, new Date(NOW + 3600_000).toISOString(), "USER-ONE");
    const { fetchImpl, calls } = scripted(() => Response.json({ workoutId: 1 }));
    await expect(api.apiCreateWorkout(2, {}, { fetchImpl, now: () => NOW })).rejects.toMatchObject({ code: "not_connected" });
    expect(calls).toHaveLength(0);
  });

  it("only puts numeric ids into URL paths", async () => {
    seed(1, new Date(NOW + 3600_000).toISOString());
    const { fetchImpl, calls } = scripted(() => Response.json({}));
    await expect(api.apiScheduleWorkout(1, "12/../../x", "2026-12-12", { fetchImpl, now: () => NOW })).rejects.toMatchObject({
      code: "invalid_response",
    });
    expect(calls).toHaveLength(0);
  });
});

describe("workout endpoints", () => {
  it("schedules a workout on a date and returns the schedule id", async () => {
    seed(1, new Date(NOW + 3600_000).toISOString());
    const { fetchImpl, calls } = scripted((s) =>
      s.url.endsWith("/workout-service/schedule/55") ? Response.json({ workoutScheduleId: 987 }) : undefined,
    );
    await expect(api.apiScheduleWorkout(1, "55", "2026-12-12", { fetchImpl, now: () => NOW })).resolves.toBe("987");
    expect(JSON.parse(calls[0].body)).toEqual({ date: "2026-12-12" });
  });

  it("treats an already-gone calendar entry or workout as removed", async () => {
    seed(1, new Date(NOW + 3600_000).toISOString());
    const { fetchImpl } = scripted(() => new Response("", { status: 404 }));
    await expect(api.apiUnschedule(1, "9", { fetchImpl, now: () => NOW })).resolves.toBeUndefined();
    await expect(api.apiDeleteWorkout(1, "9", { fetchImpl, now: () => NOW })).resolves.toBeUndefined();
  });

  it("sends to the primary device, falling back to the first registered device", async () => {
    seed(1, new Date(NOW + 3600_000).toISOString());
    const primary = scripted((s) => {
      if (s.url.endsWith("/primary-training-device")) return Response.json({ PrimaryTrainingDevice: { deviceId: 3999 } });
      if (s.url.endsWith("/devicemessage/messages")) return Response.json([{ messageId: 1 }]);
      return undefined;
    });
    const adapter = adapterMod.createGarminConnectWebAdapter({ fetchImpl: primary.fetchImpl, now: () => NOW });
    await expect(adapter.sendToDevice(1, "55", "Tempo")).resolves.toEqual({ deviceId: "3999" });
    const sent = primary.calls.find((c) => c.url.endsWith("/devicemessage/messages"))!;
    expect(JSON.parse(sent.body)).toEqual([
      expect.objectContaining({ deviceId: 3999, messageType: "workouts", fileType: "FIT", metaDataId: 55, messageName: "Tempo" }),
    ]);

    const fallback = scripted((s) => {
      if (s.url.endsWith("/primary-training-device")) return new Response("", { status: 404 });
      if (s.url.endsWith("/deviceregistration/devices")) return Response.json([{ deviceId: 777 }]);
      if (s.url.endsWith("/devicemessage/messages")) return Response.json([]);
      return undefined;
    });
    const adapter2 = adapterMod.createGarminConnectWebAdapter({ fetchImpl: fallback.fetchImpl, now: () => NOW });
    await expect(adapter2.sendToDevice(1, "55", "Tempo")).resolves.toEqual({ deviceId: "777" });
  });

  it("reports no_device when the account has no watch", async () => {
    seed(1, new Date(NOW + 3600_000).toISOString());
    const { fetchImpl } = scripted((s) => {
      if (s.url.endsWith("/primary-training-device")) return Response.json({});
      if (s.url.endsWith("/deviceregistration/devices")) return Response.json([]);
      return undefined;
    });
    const adapter = adapterMod.createGarminConnectWebAdapter({ fetchImpl, now: () => NOW });
    await expect(adapter.sendToDevice(1, "55", "Tempo")).rejects.toMatchObject({ code: "no_device" });
  });
});
