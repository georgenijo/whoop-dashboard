// @vitest-environment node
import { randomBytes } from "node:crypto";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { closeConnections, openWrite } from "@/lib/db/connection";
import { CHATGPT_ISSUER } from "@/lib/coach/chatgpt-oauth";

vi.mock("server-only", () => ({}));

let currentUser = 2;
vi.mock("@/lib/auth", () => ({
  requireAuth: vi.fn(async () => ({ user: { id: currentUser } })),
}));

const exchangeMock = vi.fn();
vi.mock("@/lib/coach/chatgpt-oauth", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/coach/chatgpt-oauth")>();
  return { ...actual, exchangeAuthorizationCode: (...args: unknown[]) => exchangeMock(...args) };
});
const listModelsMock = vi.fn();
vi.mock("@/lib/coach/chatgpt-client", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/coach/chatgpt-client")>();
  return { ...actual, listChatGptModels: (...args: unknown[]) => listModelsMock(...args) };
});

import { getUserSettings, upsertUserSettings } from "@/lib/db";
import { DELETE, GET } from "./route";
import { POST as CONNECT } from "./connect/route";
import { POST as CALLBACK } from "./callback/route";

const scopes = ["openid", "offline_access", "chatgpt.tokens.use.direct"];
let dir: string;

function post(body: unknown): Request {
  return new Request("http://localhost/api/me/chatgpt", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

async function startSignIn(port?: number) {
  const response = await CONNECT(post(port === undefined ? {} : { port }));
  expect(response.status).toBe(200);
  return (await response.json()) as { authorize_url: string; redirect_uri: string };
}

function approvedCallback(started: { authorize_url: string; redirect_uri: string }) {
  const state = new URL(started.authorize_url).searchParams.get("state");
  return `${started.redirect_uri}?code=fixture-code&state=${state}&client_id=oaiapp_issued`;
}

function approve() {
  exchangeMock.mockResolvedValueOnce({
    registration: { issuer: CHATGPT_ISSUER, subject: "cousin-chatgpt", clientId: "oaiapp_issued" },
    grant: { idToken: "id", accessToken: "a", refreshToken: "r", expiresAt: Date.now() + 3_600_000, scopes },
  });
}

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "whoop-chatgpt-routes-"));
  const dbFile = join(dir, "whoop.sqlite");
  writeFileSync(dbFile, "");
  vi.stubEnv("WHOOP_DB_PATH", dbFile);
  vi.stubEnv("VAULT_KEY", randomBytes(32).toString("base64"));
  vi.stubEnv("ADMIN_APPLE_SUB", "admin-sub");
  vi.stubEnv("ANTHROPIC_API_KEY", "server-anthropic-key");
  vi.stubEnv("COACH_CHATGPT_CREDENTIALS_FILE", "");
  const db = openWrite();
  if (!db) throw new Error("Fixture database could not be opened.");
  db.prepare("UPDATE users SET apple_sub = 'admin-sub' WHERE id = 1").run();
  db.prepare("INSERT INTO users (id, apple_sub) VALUES (2, 'cousin-sub')").run();
  currentUser = 2;
  exchangeMock.mockReset();
  listModelsMock.mockReset();
  listModelsMock.mockResolvedValue([{ id: "gpt-6.2", display_name: "GPT-6.2" }]);
});

afterEach(() => {
  closeConnections();
  vi.unstubAllEnvs();
  rmSync(dir, { recursive: true, force: true });
});

describe("/api/me/chatgpt", () => {
  it("connects through a pasted callback address and selects a ChatGPT model", async () => {
    expect(await (await GET(new Request("http://localhost/api/me/chatgpt"))).json())
      .toEqual({ status: "not_connected", source: null });

    const started = await startSignIn();
    const authorize = new URL(started.authorize_url);
    expect(authorize.origin).toBe("https://auth.openai.com");
    expect(started.redirect_uri).toMatch(/^http:\/\/127\.0\.0\.1:\d{5}\/auth\/callback$/);
    expect(authorize.searchParams.get("redirect_uri")).toBe(started.redirect_uri);

    approve();
    const response = await CALLBACK(post({ callback: approvedCallback(started) }));
    expect(await response.json()).toEqual({
      ok: true,
      result: "connected",
      status: "connected",
      source: "app",
      // The cousin has no Anthropic key of their own and may not use the
      // server's, so their plan's first model becomes the Coach model.
      model_pref: "chatgpt:gpt-6.2",
    });
    expect(getUserSettings(2)?.model_pref).toBe("chatgpt:gpt-6.2");

    const removed = await DELETE(new Request("http://localhost/api/me/chatgpt", { method: "DELETE" }));
    expect(await removed.json()).toEqual({ status: "not_connected", source: null });
  });

  it("keeps a working model choice when connecting", async () => {
    upsertUserSettings({ user_id: 2, anthropic_key: "sk-ant-cousin", model_pref: "anthropic:claude-sonnet-5-5" });
    const started = await startSignIn();
    approve();
    const body = await (await CALLBACK(post({ callback: approvedCallback(started) }))).json();
    expect(body.model_pref).toBe("anthropic:claude-sonnet-5-5");
    expect(listModelsMock).not.toHaveBeenCalled();
  });

  it("uses the iPhone app's loopback port", async () => {
    const started = await startSignIn(52001);
    expect(started.redirect_uri).toBe("http://127.0.0.1:52001/auth/callback");
    for (const port of [80, 70000, 1.5]) {
      expect((await CONNECT(post({ port }))).status).toBe(400);
    }
  });

  it("reports why a callback failed", async () => {
    expect(await (await CALLBACK(post({ callback: "?code=x&state=y" }))).json())
      .toEqual({ ok: false, code: "no_pending" });
    const started = await startSignIn();
    expect(await (await CALLBACK(post({ callback: `${started.redirect_uri}?code=x&state=wrong` }))).json())
      .toEqual({ ok: false, code: "invalid_callback" });
    const state = new URL(started.authorize_url).searchParams.get("state");
    expect(await (await CALLBACK(post({ callback: `?error=access_denied&state=${state}` }))).json())
      .toEqual({ ok: false, code: "denied" });
    expect((await CALLBACK(post({}))).status).toBe(400);
  });
});
