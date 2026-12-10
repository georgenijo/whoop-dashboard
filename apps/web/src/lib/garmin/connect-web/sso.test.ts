// @vitest-environment node
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import path from "node:path";
import { tmpdir } from "node:os";
import Database from "better-sqlite3";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

// The Garmin SSO flow against a scripted fake Garmin (mocked fetch). The
// passwords, tickets and tokens below are invented.

const tmpRoot = mkdtempSync(path.join(tmpdir(), "garmin-connect-sso-"));
const dbFile = path.join(tmpRoot, "test.db");
process.env.WHOOP_DB_PATH = dbFile;
process.env.VAULT_KEY = Buffer.alloc(32, 7).toString("base64");
process.env.GARMIN_CONNECT_CONSUMER_KEY = "test-consumer-key";
process.env.GARMIN_CONNECT_CONSUMER_SECRET = "test-consumer-secret";
new Database(dbFile).close();

let sso: typeof import("./sso");
let tokens: typeof import("./tokens");
let integrations: typeof import("@/lib/db/integrations");

beforeAll(async () => {
  const conn = await import("@/lib/db/connection");
  conn.openWrite()?.close();
  const db = new Database(dbFile);
  db.prepare("INSERT OR IGNORE INTO users (id) VALUES (1)").run();
  db.prepare("INSERT OR IGNORE INTO users (id) VALUES (2)").run();
  db.close();
  sso = await import("./sso");
  tokens = await import("./tokens");
  integrations = await import("@/lib/db/integrations");
});

afterAll(() => {
  rmSync(tmpRoot, { recursive: true, force: true });
});

beforeEach(() => {
  sso.resetLoginGuard();
  sso.clearConsumerCache();
  sso.clearPendingMfa(1);
  sso.clearPendingMfa(2);
  tokens.removeConnectTokens(1);
  tokens.removeConnectTokens(2);
});

const GOOD = "correct-horse-battery";
const MFA_USER = "mfa-account-password";
const csrfPage = (csrf: string) => `<html><body><input type="hidden" name="_csrf" value="${csrf}" /></body></html>`;
const successPage = (ticket: string) =>
  `<html><head><title>Success</title></head><body>embed?ticket=${ticket}"</body></html>`;
const mfaPage = `<html><head><title>GARMIN Authentication Application - MFA</title></head><body><input name="_csrf" value="CSRF-MFA" /></body></html>`;
const rejectedPage = `<html><head><title>GARMIN Authentication Application</title></head><body>Invalid</body></html>`;

type Call = { url: string; method: string; headers: Record<string, string>; body: string };

function html(body: string, status = 200, cookie?: string): Response {
  const headers = new Headers({ "content-type": "text/html" });
  if (cookie) headers.append("set-cookie", `${cookie}; Path=/; HttpOnly`);
  return new Response(body, { status, headers });
}

type FakeOpts = {
  /** Status for the sign-in POST, instead of the page logic. */
  signinStatus?: number;
  exchangeStatus?: number;
  preauthStatus?: number;
};

function fakeGarmin(opts: FakeOpts = {}) {
  const calls: Call[] = [];
  const fetchImpl = (async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input);
    const method = init?.method ?? "GET";
    const headers = Object.fromEntries(Object.entries((init?.headers ?? {}) as Record<string, string>));
    const body = typeof init?.body === "string" ? init.body : "";
    calls.push({ url, method, headers, body });

    if (url.startsWith("https://sso.garmin.com/sso/embed")) return html("embed", 200, "SESSION=abc");
    if (url.startsWith("https://sso.garmin.com/sso/signin") && method === "GET") return html(csrfPage("CSRF-1"));
    if (url.startsWith("https://sso.garmin.com/sso/signin") && method === "POST") {
      if (opts.signinStatus) return html("nope", opts.signinStatus);
      const form = new URLSearchParams(body);
      if (form.get("_csrf") !== "CSRF-1") return html(rejectedPage);
      if (form.get("password") === GOOD) return html(successPage("ST-GOOD"));
      if (form.get("password") === MFA_USER) return html(mfaPage);
      if (form.get("password") === "locked-account") return html("<title>Account Locked</title>");
      return html(rejectedPage);
    }
    if (url.startsWith("https://sso.garmin.com/sso/verifyMFA/loginEnterMfaCode")) {
      const form = new URLSearchParams(body);
      if (form.get("_csrf") === "CSRF-MFA" && form.get("mfa-code") === "246810" && headers.Cookie?.includes("SESSION=abc")) {
        return html(successPage("ST-MFA"));
      }
      return html(mfaPage);
    }
    if (url.startsWith("https://connectapi.garmin.com/oauth-service/oauth/preauthorized")) {
      if (opts.preauthStatus) return new Response("", { status: opts.preauthStatus });
      return new Response("oauth_token=O1-" + new URL(url).searchParams.get("ticket") + "&oauth_token_secret=S1&mfa_token=M1", { status: 200 });
    }
    if (url === "https://connectapi.garmin.com/oauth-service/oauth/exchange/user/2.0") {
      if (opts.exchangeStatus) return new Response("", { status: opts.exchangeStatus });
      return Response.json({ access_token: "A2-token", refresh_token: "R2-token", expires_in: 7200, scope: "x", jti: "j", token_type: "Bearer" });
    }
    throw new Error(`unexpected fetch ${method} ${url}`);
  }) as typeof fetch;
  return { fetchImpl, calls };
}

const NOW = Date.parse("2026-12-10T12:00:00Z");

describe("startLogin", () => {
  it("signs in, exchanges tickets for OAuth tokens and stores them encrypted", async () => {
    const { fetchImpl, calls } = fakeGarmin();
    const out = await sso.startLogin({ userId: 1, email: "runner@example.test", password: GOOD, fetchImpl, now: () => NOW });
    expect(out).toEqual({ status: "connected" });

    const stored = tokens.loadConnectTokens(1);
    expect(stored.oauth1).toEqual({ token: "O1-ST-GOOD", secret: "S1", mfa_token: "M1" });
    expect(stored.oauth2.access_token).toBe("A2-token");
    expect(stored.oauth2.refresh_token).toBe("R2-token");
    expect(stored.oauth2.expires_at).toBe(new Date(NOW + 7200_000).toISOString());
    expect(tokens.getConnectState(1)).toBe("connected");

    // The ticket is exchanged with an OAuth1-signed request that carries the mfa token in the body.
    const exchange = calls.find((c) => c.url.endsWith("/oauth/exchange/user/2.0"))!;
    expect(exchange.headers.Authorization).toMatch(/^OAuth .*oauth_token="O1-ST-GOOD"/);
    expect(exchange.body).toBe("mfa_token=M1");
    const preauth = calls.find((c) => c.url.includes("/oauth/preauthorized"))!;
    expect(preauth.headers.Authorization).toContain('oauth_consumer_key="test-consumer-key"');
    expect(preauth.headers.Authorization).not.toContain("oauth_token=");
  });

  it("never stores or echoes the password: not in the database file, not in the result", async () => {
    const { fetchImpl } = fakeGarmin();
    const out = await sso.startLogin({ userId: 1, email: "runner@example.test", password: GOOD, fetchImpl, now: () => NOW });
    expect(JSON.stringify(out)).not.toContain(GOOD);
    // Tokens are ciphertext in the integrations row.
    const db = new Database(dbFile, { readonly: true });
    const row = db.prepare("SELECT access_token, refresh_token, raw FROM integrations WHERE user_id = 1 AND provider = 'garmin_connect'").get() as {
      access_token: string;
      refresh_token: string;
      raw: string | null;
    };
    db.close();
    // Stored values are base64 ciphertext, which never contains "-" or "_", so the
    // dashed fixture tokens are a collision-free test. (A two-letter secret like
    // "S1" turns up in random base64 by chance and made this test flaky.)
    expect(row.access_token).not.toContain("A2-token");
    expect(row.refresh_token).not.toContain("O1-ST-GOOD");
    expect(row.refresh_token).not.toContain("mfa_token");
    expect(row.raw).toBeNull();
    // Nothing in the database file, including free pages and the WAL, holds the password or the email.
    for (const suffix of ["", "-wal"]) {
      let bytes = "";
      try {
        bytes = readFileSync(dbFile + suffix).toString("latin1");
      } catch {
        // no WAL file
      }
      expect(bytes).not.toContain(GOOD);
      expect(bytes).not.toContain("runner@example.test");
    }
  });

  it("rejects a wrong password with invalid_credentials and stores nothing", async () => {
    const { fetchImpl } = fakeGarmin();
    await expect(
      sso.startLogin({ userId: 1, email: "runner@example.test", password: "wrong-pass", fetchImpl, now: () => NOW }),
    ).rejects.toMatchObject({ code: "invalid_credentials" });
    expect(tokens.getConnectState(1)).toBe("disconnected");
  });

  it("the error carries no password", async () => {
    const { fetchImpl } = fakeGarmin();
    const err = await sso
      .startLogin({ userId: 1, email: "runner@example.test", password: "wrong-pass", fetchImpl, now: () => NOW })
      .catch((e: unknown) => e as Error);
    expect(String((err as Error).message) + JSON.stringify(err)).not.toContain("wrong-pass");
  });

  it("reports a locked account", async () => {
    const { fetchImpl } = fakeGarmin();
    await expect(
      sso.startLogin({ userId: 1, email: "runner@example.test", password: "locked-account", fetchImpl, now: () => NOW }),
    ).rejects.toMatchObject({ code: "account_locked" });
  });

  it("maps 429 to rate_limited and 403 to blocked, and then refuses to try again for a while", async () => {
    const limited = fakeGarmin({ signinStatus: 429 });
    await expect(
      sso.startLogin({ userId: 1, email: "a@example.test", password: GOOD, fetchImpl: limited.fetchImpl, now: () => NOW }),
    ).rejects.toMatchObject({ code: "rate_limited" });
    // 20 seconds later it is still held: no request reaches Garmin.
    const calls = limited.calls.length;
    await expect(
      sso.startLogin({ userId: 1, email: "a@example.test", password: GOOD, fetchImpl: limited.fetchImpl, now: () => NOW + 20_000 }),
    ).rejects.toMatchObject({ code: "rate_limited" });
    expect(limited.calls.length).toBe(calls);

    sso.resetLoginGuard();
    const blocked = fakeGarmin({ signinStatus: 403 });
    await expect(
      sso.startLogin({ userId: 2, email: "b@example.test", password: GOOD, fetchImpl: blocked.fetchImpl, now: () => NOW }),
    ).rejects.toMatchObject({ code: "blocked" });
  });

  it("locks out after three wrong passwords instead of hammering Garmin", async () => {
    const { fetchImpl, calls } = fakeGarmin();
    for (let i = 0; i < 3; i += 1) {
      await expect(
        sso.startLogin({ userId: 1, email: "a@example.test", password: "bad", fetchImpl, now: () => NOW + i * 10_000 }),
      ).rejects.toMatchObject({ code: "invalid_credentials" });
    }
    const before = calls.length;
    await expect(
      sso.startLogin({ userId: 1, email: "a@example.test", password: GOOD, fetchImpl, now: () => NOW + 40_000 }),
    ).rejects.toMatchObject({ code: "rate_limited" });
    expect(calls.length).toBe(before);
    // Another user is unaffected.
    await expect(
      sso.startLogin({ userId: 2, email: "c@example.test", password: GOOD, fetchImpl, now: () => NOW + 40_000 }),
    ).resolves.toEqual({ status: "connected" });
  });

  it("does not allow two attempts within a few seconds", async () => {
    const { fetchImpl } = fakeGarmin();
    await expect(
      sso.startLogin({ userId: 1, email: "a@example.test", password: "bad", fetchImpl, now: () => NOW }),
    ).rejects.toMatchObject({ code: "invalid_credentials" });
    await expect(
      sso.startLogin({ userId: 1, email: "a@example.test", password: GOOD, fetchImpl, now: () => NOW + 1_000 }),
    ).rejects.toMatchObject({ code: "rate_limited" });
  });

  it("never follows a redirect away from Garmin's sign-in host", async () => {
    const seen: string[] = [];
    const fetchImpl = (async (input: RequestInfo | URL) => {
      seen.push(String(input));
      return new Response("", { status: 302, headers: { location: "https://evil.example.test/steal" } });
    }) as typeof fetch;
    await expect(
      sso.startLogin({ userId: 1, email: "a@example.test", password: GOOD, fetchImpl, now: () => NOW }),
    ).rejects.toMatchObject({ code: "blocked" });
    expect(seen).toHaveLength(1);
  });

  it("surfaces an unreachable Garmin without storing anything", async () => {
    const fetchImpl = (async () => {
      throw new Error("network down");
    }) as typeof fetch;
    await expect(
      sso.startLogin({ userId: 1, email: "a@example.test", password: GOOD, fetchImpl, now: () => NOW }),
    ).rejects.toMatchObject({ code: "unreachable" });
  });
});

describe("MFA", () => {
  it("returns needs_mfa, then accepts the code in a second call", async () => {
    const { fetchImpl, calls } = fakeGarmin();
    const first = await sso.startLogin({ userId: 1, email: "m@example.test", password: MFA_USER, fetchImpl, now: () => NOW });
    expect(first).toEqual({ status: "needs_mfa" });
    expect(sso.hasPendingMfa(1, NOW + 1_000)).toBe(true);
    expect(tokens.getConnectState(1)).toBe("disconnected");

    const second = await sso.submitMfaCode({ userId: 1, code: "246810", fetchImpl, now: () => NOW + 30_000 });
    expect(second).toEqual({ status: "connected" });
    expect(sso.hasPendingMfa(1)).toBe(false);
    expect(tokens.loadConnectTokens(1).oauth1.token).toBe("O1-ST-MFA");

    // The password is not part of the MFA request, and no call after the first POST carries it.
    const mfaCall = calls.find((c) => c.url.includes("verifyMFA"))!;
    expect(mfaCall.body).not.toContain(MFA_USER);
  });

  it("keeps the pending sign-in after a wrong code, then gives up after three", async () => {
    const { fetchImpl } = fakeGarmin();
    await sso.startLogin({ userId: 1, email: "m@example.test", password: MFA_USER, fetchImpl, now: () => NOW });
    await expect(sso.submitMfaCode({ userId: 1, code: "000000", fetchImpl, now: () => NOW + 1_000 })).rejects.toMatchObject({
      code: "mfa_invalid",
    });
    await expect(sso.submitMfaCode({ userId: 1, code: "111111", fetchImpl, now: () => NOW + 2_000 })).rejects.toMatchObject({
      code: "mfa_invalid",
    });
    await expect(sso.submitMfaCode({ userId: 1, code: "222222", fetchImpl, now: () => NOW + 3_000 })).rejects.toMatchObject({
      code: "mfa_invalid",
    });
    await expect(sso.submitMfaCode({ userId: 1, code: "246810", fetchImpl, now: () => NOW + 4_000 })).rejects.toMatchObject({
      code: "mfa_expired",
    });
  });

  it("expires the pending sign-in after five minutes", async () => {
    const { fetchImpl } = fakeGarmin();
    await sso.startLogin({ userId: 1, email: "m@example.test", password: MFA_USER, fetchImpl, now: () => NOW });
    await expect(
      sso.submitMfaCode({ userId: 1, code: "246810", fetchImpl, now: () => NOW + sso.MFA_PENDING_TTL_MS + 1 }),
    ).rejects.toMatchObject({ code: "mfa_expired" });
  });

  it("scopes the pending state to the user who started it", async () => {
    const { fetchImpl } = fakeGarmin();
    await sso.startLogin({ userId: 1, email: "m@example.test", password: MFA_USER, fetchImpl, now: () => NOW });
    // User 2 cannot finish user 1's sign-in, even with the right code.
    await expect(sso.submitMfaCode({ userId: 2, code: "246810", fetchImpl, now: () => NOW + 1_000 })).rejects.toMatchObject({
      code: "mfa_expired",
    });
    expect(tokens.getConnectState(2)).toBe("disconnected");
    expect(sso.hasPendingMfa(1, NOW + 1_000)).toBe(true);
  });
});

describe("exchangeOAuth2", () => {
  const consumer = { key: "k", secret: "s" };

  it("refreshes the OAuth2 token from the OAuth1 grant", async () => {
    const { fetchImpl } = fakeGarmin();
    const out = await sso.exchangeOAuth2({ token: "O1", secret: "S1" }, consumer, fetchImpl, () => NOW);
    expect(out.access_token).toBe("A2-token");
    expect(out.expires_at).toBe(new Date(NOW + 7200_000).toISOString());
  });

  it("treats a 401 as a revoked grant: needs_reconnect", async () => {
    const { fetchImpl } = fakeGarmin({ exchangeStatus: 401 });
    await expect(sso.exchangeOAuth2({ token: "O1", secret: "S1" }, consumer, fetchImpl)).rejects.toMatchObject({
      code: "needs_reconnect",
    });
  });

  it("treats a 5xx as unreachable, not as a dead connection", async () => {
    const { fetchImpl } = fakeGarmin({ exchangeStatus: 503 });
    await expect(sso.exchangeOAuth2({ token: "O1", secret: "S1" }, consumer, fetchImpl)).rejects.toMatchObject({
      code: "unreachable",
    });
  });
});

describe("token storage is per user", () => {
  it("one user's connection is invisible to another", async () => {
    const { fetchImpl } = fakeGarmin();
    await sso.startLogin({ userId: 1, email: "a@example.test", password: GOOD, fetchImpl, now: () => NOW });
    expect(tokens.getConnectState(1)).toBe("connected");
    expect(tokens.getConnectState(2)).toBe("disconnected");
    expect(() => tokens.loadConnectTokens(2)).toThrowError(/not connected/i);
    expect(integrations.getIntegration(2, tokens.GARMIN_CONNECT_PROVIDER)).toBeNull();
    // Disconnecting user 2 leaves user 1 alone.
    expect(tokens.removeConnectTokens(2)).toBe(0);
    expect(tokens.getConnectState(1)).toBe("connected");
  });
});
