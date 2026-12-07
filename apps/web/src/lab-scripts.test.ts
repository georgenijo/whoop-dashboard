// @vitest-environment node
// Tests for the Coach Lab helper scripts in scripts/lab/ (LAB ONLY tooling).
import { execFileSync, spawnSync } from "node:child_process";
import path from "node:path";
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const WEB = path.resolve(__dirname, "..");
const SCRIPTS = path.resolve(WEB, "../../scripts/lab");
const MAKE = path.join(SCRIPTS, "make-lab-db.mjs");

const tmpRoot = mkdtempSync(path.join(tmpdir(), "lab-scripts-"));
const source = path.join(tmpRoot, "prod-like.db");
const out = path.join(tmpRoot, "coach-lab.db");
const SECRET = "SECRET-VALUE-MUST-NOT-APPEAR";

function run(args: string[]) {
  return spawnSync(process.execPath, [MAKE, ...args], { encoding: "utf8" });
}

beforeAll(async () => {
  // Real schema, created by the app's own migrations.
  process.env.WHOOP_DB_PATH = source;
  new Database(source).close();
  const { openWrite } = await import("@/lib/db/connection");
  openWrite()?.close();

  const d = new Database(source);
  try {
    d.pragma("foreign_keys = OFF");
    for (const [id, sub] of [[11, "sub-owner"], [12, "sub-other"]] as const) {
      d.prepare("INSERT INTO users (id, apple_sub, email) VALUES (?, ?, ?)").run(id, sub, `${sub}@example.com`);
      d.prepare("INSERT INTO recovery (user_id, date, recovery_score) VALUES (?, '2026-01-01', ?)").run(id, 50 + id);
      d.prepare("INSERT INTO sessions (user_id, token, expires_at) VALUES (?, ?, '2099-01-01')").run(id, `${SECRET}-s${id}`);
      d.prepare(
        "INSERT INTO device_tokens (user_id, token, platform, env, created_at, updated_at) VALUES (?, ?, 'ios', 'production', 'x', 'x')",
      ).run(id, `${SECRET}-d${id}`);
      d.prepare(
        "INSERT INTO integrations (user_id, provider, access_token, refresh_token, expires_at, updated_at) VALUES (?, 'whoop', ?, ?, 'x', 'x')",
      ).run(id, `${SECRET}-a${id}`, `${SECRET}-r${id}`);
      d.prepare(
        "INSERT INTO user_settings (user_id, anthropic_key, anthropic_key_version, cursor_key, cursor_key_version, tz, updated_at) VALUES (?, ?, 1, ?, 1, 'UTC', 'x')",
      ).run(id, `${SECRET}-k${id}`, `${SECRET}-c${id}`);
      d.prepare("INSERT INTO chat_threads (id, user_id) VALUES (?, ?)").run(id, id);
      d.prepare("INSERT INTO chat_messages (thread_id, role, content, created_at) VALUES (?, 'user', ?, 'x')").run(id, `hello-${id}`);
      d.prepare("INSERT INTO app_settings (key, value) VALUES (?, '1')").run(`marker:${id}`);
    }
    d.prepare("INSERT INTO webhook_events (received_at, event_type, resource_id, payload) VALUES ('x', 'recovery.updated', 'r', ?)").run(SECRET);
    d.prepare("INSERT INTO server_logs (created_at, level, module, message, user_id) VALUES ('x', 'info', 'm', ?, 11)").run(SECRET);
    d.prepare("INSERT INTO app_settings (key, value) VALUES ('feature_flag:GARMIN', '1')").run();
  } finally {
    d.close();
  }
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

describe("make-lab-db", () => {
  it("refuses bad invocations", () => {
    expect(run(["--source", source, "--out", source, "--keep-user", "11"]).status).not.toBe(0);
    const notLab = path.join(tmpRoot, "plain.db");
    const r = run(["--source", source, "--out", notLab, "--keep-user", "11"]);
    expect(r.status).not.toBe(0);
    expect(r.stderr).toContain("lab");
    expect(existsSync(notLab)).toBe(false);
    const missingUser = run(["--source", source, "--out", out, "--keep-user", "99"]);
    expect(missingUser.status).not.toBe(0);
    expect(existsSync(out)).toBe(false);
    expect(existsSync(`${out}.partial`)).toBe(false);
  });

  it("keeps one user and wipes every credential, without printing values", () => {
    const r = run(["--source", source, "--out", out, "--keep-user", "11"]);
    expect(r.status, r.stderr).toBe(0);
    expect(r.stdout + r.stderr).not.toContain(SECRET);
    expect(r.stdout).toContain("sessions");
    expect(statSync(out).mode & 0o777).toBe(0o600);

    const d = new Database(out, { readonly: true });
    try {
      const n = (sql: string) => (d.prepare(sql).get() as { n: number }).n;
      expect(d.prepare("SELECT id FROM users").all()).toEqual([{ id: 11 }]);
      expect(n("SELECT COUNT(*) n FROM recovery WHERE user_id = 12")).toBe(0);
      expect(n("SELECT COUNT(*) n FROM recovery WHERE user_id = 11")).toBe(1);
      for (const t of ["sessions", "device_tokens", "integrations", "webhook_events", "server_logs"]) {
        expect(n(`SELECT COUNT(*) n FROM ${t}`), t).toBe(0);
      }
      expect(d.prepare("SELECT user_id, anthropic_key, anthropic_key_version, cursor_key, cursor_key_version, tz FROM user_settings").all()).toEqual([
        { user_id: 11, anthropic_key: null, anthropic_key_version: null, cursor_key: null, cursor_key_version: null, tz: "UTC" },
      ]);
      expect(d.prepare("SELECT id FROM chat_threads").all()).toEqual([{ id: 11 }]);
      expect(d.prepare("SELECT content FROM chat_messages").all()).toEqual([{ content: "hello-11" }]);
      const keys = (d.prepare("SELECT key FROM app_settings").all() as { key: string }[]).map((r) => r.key);
      expect(keys).not.toContain("marker:12");
      expect(keys).toContain("marker:11");
    } finally {
      d.close();
    }
    // No secret string survives anywhere in the file (VACUUMed, so no free pages).
    expect(readFileSync(out).includes(SECRET)).toBe(false);
  });

  it("refuses to overwrite without --force, and overwrites with it", () => {
    const again = run(["--source", source, "--out", out, "--keep-user", "11"]);
    expect(again.status).not.toBe(0);
    expect(again.stderr).toContain("--force");
    const forced = run(["--source", source, "--out", out, "--keep-user", "12", "--force"]);
    expect(forced.status, forced.stderr).toBe(0);
    const d = new Database(out, { readonly: true });
    try {
      expect(d.prepare("SELECT id FROM users").all()).toEqual([{ id: 12 }]);
    } finally {
      d.close();
    }
  });

  it("never modifies the source", () => {
    const d = new Database(source, { readonly: true });
    try {
      expect((d.prepare("SELECT COUNT(*) n FROM users").get() as { n: number }).n).toBeGreaterThanOrEqual(2);
      expect((d.prepare("SELECT COUNT(*) n FROM sessions").get() as { n: number }).n).toBe(2);
    } finally {
      d.close();
    }
  });

  it("aborts, leaving no output, on a credential-looking column it does not know", () => {
    const odd = path.join(tmpRoot, "odd.db");
    writeFileSync(odd, "");
    const d = new Database(odd);
    d.exec("CREATE TABLE users (id INTEGER PRIMARY KEY); INSERT INTO users VALUES (11); CREATE TABLE gadgets (user_id INTEGER, api_secret TEXT);");
    d.close();
    const target = path.join(tmpRoot, "odd-lab.db");
    const r = run(["--source", odd, "--out", target, "--keep-user", "11"]);
    expect(r.status).not.toBe(0);
    expect(r.stderr).toContain("gadgets.api_secret");
    expect(existsSync(target)).toBe(false);
    expect(existsSync(`${target}.partial`)).toBe(false);
  });
});

describe("mint-lab-session", () => {
  it("writes a 0600 token file for a lab db user, validates, and never prints the token", async () => {
    const envFile = path.join(tmpRoot, "coach-lab.env");
    const key = Buffer.alloc(32, 7).toString("base64");
    writeFileSync(envFile, `JWT_SIGNING_KEY=${key}\n`);
    const tokenFile = path.join(tmpRoot, "token.txt");
    const stdout = execFileSync(
      path.join(SCRIPTS, "mint-lab-session"),
      ["--db", out, "--user", "12", "--out", tokenFile, "--env", envFile],
      { encoding: "utf8" },
    );
    const token = readFileSync(tokenFile, "utf8").trim();
    expect(token.split(".")).toHaveLength(3);
    expect(stdout).not.toContain(token);
    expect(statSync(tokenFile).mode & 0o777).toBe(0o600);

    process.env.JWT_SIGNING_KEY = key;
    const { verifySessionToken } = await import("@/lib/auth/jwt");
    expect(await verifySessionToken(token)).toEqual({ userId: 12 });
  });

  it("refuses a database whose filename lacks \"lab\" and unknown users", () => {
    const envFile = path.join(tmpRoot, "coach-lab.env");
    const tokenFile = path.join(tmpRoot, "nope.txt");
    const notLab = spawnSync(
      path.join(SCRIPTS, "mint-lab-session"),
      ["--db", source, "--user", "11", "--out", tokenFile, "--env", envFile],
      { encoding: "utf8" },
    );
    expect(notLab.status).not.toBe(0);
    const noUser = spawnSync(
      path.join(SCRIPTS, "mint-lab-session"),
      ["--db", out, "--user", "11", "--out", tokenFile, "--env", envFile],
      { encoding: "utf8" },
    );
    expect(noUser.status).not.toBe(0);
    expect(existsSync(tokenFile)).toBe(false);
  });
});
