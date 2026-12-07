import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, it } from "node:test";
import { loadConfig, loadOrCreatePairingKey, resolveBinary } from "../src/config.ts";
import { LabTokenValidator } from "../src/lab-mcp.ts";
import { ThreadStore, deriveTitleFromText } from "../src/store.ts";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");

function tempHome(): string {
  return mkdtempSync(join(tmpdir(), "bridge-home-"));
}

describe("config", () => {
  it("creates home dirs and a 0600 pairing key on first start, then reuses it", () => {
    const home = tempHome();
    try {
      const env = { COACH_BRIDGE_HOME: home, PATH: "/usr/bin:/bin" };
      const first = loadConfig(env);
      const second = loadConfig(env);
      assert.equal(first.pairingKey, second.pairingKey);
      assert.ok(first.pairingKey.length >= 40);
      assert.equal(statSync(join(home, "config.json")).mode & 0o777, 0o600);
      assert.equal(first.claudeConfigDir, join(home, "claude"));
      assert.equal(first.workDir, join(home, "work"));
      assert.equal(statSync(first.workDir).isDirectory(), true);
      assert.equal(first.port, 3791);
      assert.equal(first.host, "127.0.0.1");
      assert.equal(first.labServerUrl, "http://127.0.0.1:3790");
      assert.equal(first.model, undefined);
    } finally {
      rmSync(home, { recursive: true, force: true });
    }
  });

  it("honours PORT, HOST, LAB_SERVER_URL, CLAUDE_MODEL and rejects a bad PORT", () => {
    const home = tempHome();
    try {
      const config = loadConfig({
        COACH_BRIDGE_HOME: home,
        PORT: "4000",
        HOST: "0.0.0.0",
        LAB_SERVER_URL: "https://lab.example/",
        CLAUDE_MODEL: "m",
        CLAUDE_BIN: "/opt/claude",
      });
      assert.equal(config.port, 4000);
      assert.equal(config.host, "0.0.0.0");
      assert.equal(config.labServerUrl, "https://lab.example");
      assert.equal(config.model, "m");
      assert.equal(config.claudeBin, "/opt/claude");
      assert.throws(() => loadConfig({ COACH_BRIDGE_HOME: home, PORT: "nope" }), /PORT/);
    } finally {
      rmSync(home, { recursive: true, force: true });
    }
  });

  it("resolves a bare binary name on PATH", () => {
    assert.equal(resolveBinary("sh", { PATH: "/nonexistent:/bin:/usr/bin" }).endsWith("/sh"), true);
    assert.equal(resolveBinary("definitely-not-a-real-binary", { PATH: "/bin" }), "definitely-not-a-real-binary");
  });

  it("`npm run pair` writes the key to a 0600 file and prints only its path", () => {
    const home = tempHome();
    try {
      const out = execFileSync(process.execPath, ["src/pair.ts"], {
        cwd: root,
        env: { ...process.env, COACH_BRIDGE_HOME: home, NODE_NO_WARNINGS: "1" },
        encoding: "utf8",
      });
      const key = loadOrCreatePairingKey(home);
      const keyFile = join(home, "pairing-key.txt");
      assert.equal(statSync(keyFile).mode & 0o777, 0o600);
      assert.equal(readFileSync(keyFile, "utf8").trim(), key);
      assert.ok(out.includes(keyFile));
      assert.ok(!out.includes(key), "pair must not print the key");
    } finally {
      rmSync(home, { recursive: true, force: true });
    }
  });
});

describe("ThreadStore", () => {
  it("persists threads to a 0600 file and reloads them", () => {
    const home = tempHome();
    try {
      const path = join(home, "threads.json");
      const store = new ThreadStore(path);
      const thread = store.createThread(new Date("2026-12-07T10:00:00Z"));
      store.appendMessage(thread, { role: "user", content: "hello" }, new Date("2026-12-07T10:00:01Z"));
      store.setSessionId(thread, "sess-1");
      assert.equal(statSync(path).mode & 0o777, 0o600);

      const reloaded = new ThreadStore(path);
      const again = reloaded.getThread(thread.id)!;
      assert.equal(again.session_id, "sess-1");
      assert.equal(again.title, "hello");
      assert.equal(again.messages[0].created_at, "2026-12-07T10:00:01.000Z");
      assert.equal(reloaded.createThread().id, thread.id + 1);
    } finally {
      rmSync(home, { recursive: true, force: true });
    }
  });

  it("derives titles like the production route and keeps the first one", () => {
    assert.equal(deriveTitleFromText("  short   question \n"), "short question");
    const long = deriveTitleFromText("How has my heart rate variability trended across the last month compared to before");
    assert.ok(long.endsWith("…") && long.length <= 49);
    const store = new ThreadStore(null);
    const thread = store.createThread();
    store.appendMessage(thread, { role: "user", content: "first" });
    store.appendMessage(thread, { role: "user", content: "second" });
    assert.equal(thread.title, "first");
  });
});

describe("LabTokenValidator", () => {
  function validator(status: number | "throw", calls: Array<{ url: string; auth: string | null; body: string }>, now = { t: 0 }) {
    const fetchImpl = (async (url: string, init: RequestInit) => {
      calls.push({ url, auth: new Headers(init.headers).get("authorization"), body: String(init.body) });
      if (status === "throw") throw new Error("ECONNREFUSED");
      return new Response("{}", { status });
    }) as unknown as typeof fetch;
    return new LabTokenValidator("http://lab:3790", fetchImpl, () => now.t);
  }

  it("posts an MCP initialize with the bearer token and treats 2xx as ok", async () => {
    const calls: Array<{ url: string; auth: string | null; body: string }> = [];
    assert.equal(await validator(200, calls).check("tok"), "ok");
    assert.equal(calls[0].url, "http://lab:3790/api/mcp");
    assert.equal(calls[0].auth, "Bearer tok");
    assert.equal(JSON.parse(calls[0].body).method, "initialize");
  });

  it("maps 401 to unauthorized and everything else to unreachable", async () => {
    assert.equal(await validator(401, []).check("t"), "unauthorized");
    assert.equal(await validator(500, []).check("t"), "unreachable");
    assert.equal(await validator(404, []).check("t"), "unreachable");
    assert.equal(await validator("throw", []).check("t"), "unreachable");
  });

  it("caches successes briefly but never caches rejections", async () => {
    const calls: Array<{ url: string; auth: string | null; body: string }> = [];
    const clock = { t: 0 };
    const v = validator(200, calls, clock);
    await v.check("tok");
    await v.check("tok");
    assert.equal(calls.length, 1);
    clock.t = 61_000;
    await v.check("tok");
    assert.equal(calls.length, 2);

    const rejected: Array<{ url: string; auth: string | null; body: string }> = [];
    const r = validator(401, rejected);
    await r.check("bad");
    await r.check("bad");
    assert.equal(rejected.length, 2);
  });
});
