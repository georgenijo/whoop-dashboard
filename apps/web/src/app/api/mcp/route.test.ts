// @vitest-environment node
import path from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, afterEach, beforeAll, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const tmpRoot = mkdtempSync(path.join(tmpdir(), "lab-mcp-route-"));
const dbFile = path.join(tmpRoot, "test-lab.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.JWT_SIGNING_KEY = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
new Database(dbFile).close();

type RouteModule = typeof import("./route");
let route: RouteModule;
let tokenA: string;
let tokenB: string;
let idA: number;
let idB: number;

function rpc(body: unknown, headers: Record<string, string> = {}): Request {
  return new Request("http://localhost/api/mcp", {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: JSON.stringify(body),
  });
}
const bearer = (t: string) => ({ authorization: `Bearer ${t}` });

async function call(token: string, body: unknown) {
  const res = await route.POST(rpc(body, bearer(token)));
  return { res, json: res.status === 202 ? null : await res.json() };
}

beforeAll(async () => {
  const connection = await import("@/lib/db/connection");
  connection.openWrite()?.close();
  route = await import("./route");
  const { upsertUserByAppleSub } = await import("@/lib/db");
  const { signSessionToken } = await import("@/lib/auth/jwt");
  idA = upsertUserByAppleSub("sub-a", "a@example.com", "UTC").id;
  idB = upsertUserByAppleSub("sub-b", "b@example.com", "UTC").id;
  tokenA = (await signSessionToken(idA)).token;
  tokenB = (await signSessionToken(idB)).token;
  const d = new Database(dbFile);
  try {
    const ins = d.prepare(
      "INSERT INTO recovery (user_id, date, recovery_score, hrv, rhr) VALUES (?, ?, ?, ?, ?)",
    );
    ins.run(idA, "2026-01-05", 71, 55.5, 50);
    ins.run(idB, "2026-01-05", 23, 31.5, 61);
  } finally {
    d.close();
  }
});

afterEach(() => {
  vi.unstubAllEnvs();
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

describe("POST /api/mcp (Coach Lab)", () => {
  it("is a 404 (Next not-found) when COACH_LAB_MCP is unset", async () => {
    vi.stubEnv("COACH_LAB_MCP", "");
    await expect(
      route.POST(rpc({ jsonrpc: "2.0", id: 1, method: "ping" }, bearer(tokenA))),
    ).rejects.toMatchObject({ digest: expect.stringContaining("404") });
    expect(() => route.GET()).toThrow(/404/);
  });

  describe("with COACH_LAB_MCP=1", () => {
    beforeAll(() => {
      process.env.COACH_LAB_MCP = "1";
    });
    afterAll(() => {
      delete process.env.COACH_LAB_MCP;
    });

    it("401s with a JSON-RPC error without a token", async () => {
      const res = await route.POST(rpc({ jsonrpc: "2.0", id: 1, method: "ping" }));
      expect(res.status).toBe(401);
      expect(await res.json()).toMatchObject({
        jsonrpc: "2.0",
        error: { code: expect.any(Number), message: expect.any(String) },
      });
    });

    it("401s for a bad token and for a cookie-only caller", async () => {
      const bad = await route.POST(
        rpc({ jsonrpc: "2.0", id: 1, method: "ping" }, bearer("not-a-jwt")),
      );
      expect(bad.status).toBe(401);
      const cookie = await route.POST(
        rpc(
          { jsonrpc: "2.0", id: 1, method: "ping" },
          { cookie: `__Host-coach_session=${tokenA}` },
        ),
      );
      expect(cookie.status).toBe(401);
    });

    it("405s on GET", async () => {
      const res = await route.GET();
      expect(res.status).toBe(405);
      expect(res.headers.get("allow")).toBe("POST");
    });

    it("initialize echoes a supported protocol version, else the default", async () => {
      const ok = await call(tokenA, {
        jsonrpc: "2.0",
        id: 1,
        method: "initialize",
        params: { protocolVersion: "2025-03-26" },
      });
      expect(ok.json).toEqual({
        jsonrpc: "2.0",
        id: 1,
        result: {
          protocolVersion: "2025-03-26",
          capabilities: { tools: {} },
          serverInfo: { name: "coach-lab", version: expect.any(String) },
        },
      });
      const unknown = await call(tokenA, {
        jsonrpc: "2.0",
        id: 2,
        method: "initialize",
        params: { protocolVersion: "1999-01-01" },
      });
      expect(unknown.json.result.protocolVersion).toBe("2025-06-18");
    });

    it("ignores an Mcp-Session-Id header", async () => {
      const res = await route.POST(
        rpc(
          { jsonrpc: "2.0", id: 1, method: "ping" },
          { ...bearer(tokenA), "mcp-session-id": "whatever" },
        ),
      );
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ jsonrpc: "2.0", id: 1, result: {} });
    });

    it("acknowledges notifications with 202 and an empty body", async () => {
      const res = await route.POST(
        rpc({ jsonrpc: "2.0", method: "notifications/initialized" }, bearer(tokenA)),
      );
      expect(res.status).toBe(202);
      expect(await res.text()).toBe("");
    });

    it("tools/list returns exactly the read-only lab set", async () => {
      const { json } = await call(tokenA, { jsonrpc: "2.0", id: 3, method: "tools/list" });
      const names = json.result.tools.map((t: { name: string }) => t.name);
      expect(names).toEqual([
        "query_recovery",
        "query_sleep",
        "query_strain",
        "query_workouts",
        "query_naps",
        "query_steps",
        "query_journal",
        "query_daily_snapshot",
        "query_workout_plans",
      ]);
      for (const tool of json.result.tools) {
        expect(typeof tool.description).toBe("string");
        expect(tool.inputSchema).toMatchObject({ type: "object" });
      }
    });

    it("tools/call runs for the authenticated user only", async () => {
      const args = { start_date: "2026-01-01", end_date: "2026-01-10" };
      const a = await call(tokenA, {
        jsonrpc: "2.0",
        id: 4,
        method: "tools/call",
        params: { name: "query_recovery", arguments: args },
      });
      expect(a.json.result.isError).toBe(false);
      const textA = a.json.result.content[0].text as string;
      expect(a.json.result.content[0].type).toBe("text");
      expect(textA).toContain("71");
      expect(textA).not.toContain("23");

      const b = await call(tokenB, {
        jsonrpc: "2.0",
        id: 5,
        method: "tools/call",
        params: { name: "query_recovery", arguments: args },
      });
      const textB = b.json.result.content[0].text as string;
      expect(textB).toContain("23");
      expect(textB).not.toContain("71");
      expect(idA).not.toBe(idB);
    });

    it("returns isError results for unknown and write/sync tools", async () => {
      for (const name of [
        "save_workout_plan",
        "trigger_whoop_sync",
        "view_chat_image",
        "shell",
      ]) {
        const { json } = await call(tokenA, {
          jsonrpc: "2.0",
          id: 6,
          method: "tools/call",
          params: { name, arguments: {} },
        });
        expect(json.result.isError, name).toBe(true);
      }
    });

    it("returns isError (not a protocol error) for bad tool arguments", async () => {
      const { json } = await call(tokenA, {
        jsonrpc: "2.0",
        id: 7,
        method: "tools/call",
        params: { name: "query_recovery", arguments: { start_date: "nope" } },
      });
      expect(json.result.isError).toBe(true);
    });

    it("answers unknown methods with -32601 and rejects batches / bad JSON", async () => {
      const unknown = await call(tokenA, { jsonrpc: "2.0", id: 8, method: "resources/list" });
      expect(unknown.json.error.code).toBe(-32601);
      const batch = await route.POST(rpc([{ jsonrpc: "2.0", id: 1, method: "ping" }], bearer(tokenA)));
      expect(batch.status).toBe(400);
      const bad = await route.POST(
        new Request("http://localhost/api/mcp", {
          method: "POST",
          headers: bearer(tokenA),
          body: "{nope",
        }),
      );
      expect(bad.status).toBe(400);
      expect((await bad.json()).error.code).toBe(-32700);
    });
  });
});
