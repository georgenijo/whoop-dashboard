// @vitest-environment node
import { randomBytes } from "node:crypto";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { closeConnections, openWrite } from "../db/connection";
import { CHATGPT_ISSUER, ChatGptOAuthError, type ChatGptGrant, type ChatGptRegistration } from "./chatgpt-oauth";

vi.mock("server-only", () => ({}));

const exchangeMock = vi.fn();
const refreshMock = vi.fn();
vi.mock("./chatgpt-oauth", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./chatgpt-oauth")>();
  return {
    ...actual,
    exchangeAuthorizationCode: (...args: unknown[]) => exchangeMock(...args),
    refreshChatGptGrant: (...args: unknown[]) => refreshMock(...args),
  };
});

import { getChatGptAccessToken } from "./chatgpt-auth";
import {
  appConnectionStatus,
  callbackParams,
  disconnectChatGpt,
  finishChatGptConnection,
  loopbackRedirectUri,
  serverHostId,
  startChatGptConnection,
} from "./chatgpt-connections";

const scopes = ["openid", "offline_access", "resource.invoke", "chatgpt.tokens.use.direct"];
const COUSIN = 2;
const FRIEND = 3;
let dir: string;

function registration(subject: string, clientId = `oaiapp_${subject}`): ChatGptRegistration {
  return { issuer: CHATGPT_ISSUER, subject, clientId };
}

function grant(accessToken: string, expiresAt = Date.now() + 3_600_000): ChatGptGrant {
  return { idToken: "id", accessToken, refreshToken: `${accessToken}-refresh`, expiresAt, scopes };
}

/** Start a sign-in and return the callback address ChatGPT would redirect to. */
function startAndApprove(userId: number, port = 51234, extra = ""): string {
  const { authorizeUrl } = startChatGptConnection(userId, loopbackRedirectUri(port));
  const state = new URL(authorizeUrl).searchParams.get("state");
  // A first sign-in's callback carries the client ID ChatGPT just issued.
  const clientId = new URL(authorizeUrl).searchParams.get("client_id") === "dynamic_agent_client"
    ? `&client_id=oaiapp_issued_${userId}` : "";
  return `http://127.0.0.1:${port}/auth/callback?code=fixture-code&state=${state}${clientId}${extra}`;
}

async function connect(userId: number, subject: string, accessToken: string): Promise<void> {
  exchangeMock.mockResolvedValueOnce({ registration: registration(subject), grant: grant(accessToken) });
  await expect(finishChatGptConnection(userId, startAndApprove(userId))).resolves.toBe("connected");
}

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "whoop-chatgpt-connections-"));
  const dbFile = join(dir, "whoop.sqlite");
  writeFileSync(dbFile, "");
  vi.stubEnv("WHOOP_DB_PATH", dbFile);
  vi.stubEnv("VAULT_KEY", randomBytes(32).toString("base64"));
  vi.stubEnv("ADMIN_APPLE_SUB", "admin-sub");
  vi.stubEnv("COACH_CHATGPT_CREDENTIALS_FILE", "");
  const db = openWrite();
  if (!db) throw new Error("Fixture database could not be opened.");
  db.prepare("UPDATE users SET apple_sub = ? WHERE id = 1").run("admin-sub");
  db.prepare("INSERT INTO users (id, apple_sub) VALUES (?, ?), (?, ?)").run(COUSIN, "cousin-sub", FRIEND, "friend-sub");
  exchangeMock.mockReset();
  refreshMock.mockReset();
  vi.stubGlobal("fetch", vi.fn(() => { throw new Error("unexpected network call"); }));
});

afterEach(() => {
  closeConnections();
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
  rmSync(dir, { recursive: true, force: true });
});

describe("connecting ChatGPT from Coach", () => {
  it("lets a non-admin user connect and use their own plan, and nobody else's", async () => {
    await connect(COUSIN, "cousin-chatgpt", "cousin-access");
    await expect(getChatGptAccessToken(COUSIN)).resolves.toBe("cousin-access");
    expect(appConnectionStatus(COUSIN)).toBe("connected");
    // Neither the operator nor another user can reach the cousin's grant.
    await expect(getChatGptAccessToken(1)).rejects.toMatchObject({ reason: "not_configured" });
    await expect(getChatGptAccessToken(FRIEND)).rejects.toMatchObject({ reason: "not_configured" });

    await connect(FRIEND, "friend-chatgpt", "friend-access");
    await expect(getChatGptAccessToken(FRIEND)).resolves.toBe("friend-access");
    await expect(getChatGptAccessToken(COUSIN)).resolves.toBe("cousin-access");
  });

  it("builds the authorize request for this server's host and the client's loopback port", () => {
    const { authorizeUrl, redirectUri } = startChatGptConnection(COUSIN, loopbackRedirectUri(50999));
    const url = new URL(authorizeUrl);
    expect(redirectUri).toBe("http://127.0.0.1:50999/auth/callback");
    expect(url.searchParams.get("redirect_uri")).toBe(redirectUri);
    expect(url.searchParams.get("ext_agent_host_id")).toBe(serverHostId());
    expect(url.searchParams.get("code_challenge_method")).toBe("S256");
    // One host ID per server, shared by every user's grant.
    expect(serverHostId()).toBe(serverHostId());
    expect(() => loopbackRedirectUri(80)).toThrow();
    expect(() => loopbackRedirectUri(70000)).toThrow();
  });

  it("keeps the attempt open after a wrong paste and accepts the right one", async () => {
    const good = startAndApprove(COUSIN);
    const wrongState = good.replace(/state=[^&]+/, "state=not-the-state");
    await expect(finishChatGptConnection(COUSIN, wrongState)).rejects.toMatchObject({ reason: "invalid_callback" });
    await expect(finishChatGptConnection(COUSIN, good.replace("51234", "51235"))).rejects.toMatchObject({ reason: "invalid_callback" });
    await expect(finishChatGptConnection(COUSIN, "https://example.com/auth/callback?code=x")).rejects.toMatchObject({ reason: "invalid_callback" });
    exchangeMock.mockResolvedValueOnce({ registration: registration("cousin-chatgpt"), grant: grant("cousin-access") });
    // The iPhone app forwards just the query string.
    await expect(finishChatGptConnection(COUSIN, new URL(good).search)).resolves.toBe("connected");
    expect(exchangeMock).toHaveBeenCalledTimes(1);
  });

  it("cannot finish another user's sign-in", async () => {
    const cousinCallback = startAndApprove(COUSIN);
    await expect(finishChatGptConnection(FRIEND, cousinCallback)).rejects.toMatchObject({ reason: "no_pending" });
    startChatGptConnection(FRIEND, loopbackRedirectUri(51234));
    await expect(finishChatGptConnection(FRIEND, cousinCallback)).rejects.toMatchObject({ reason: "invalid_callback" });
    expect(exchangeMock).not.toHaveBeenCalled();
  });

  it("ends the attempt once a code is exchanged, and after it expires", async () => {
    const callback = startAndApprove(COUSIN);
    exchangeMock.mockRejectedValueOnce(new ChatGptOAuthError("invalid_grant"));
    await expect(finishChatGptConnection(COUSIN, callback)).rejects.toMatchObject({ reason: "invalid_grant" });
    await expect(finishChatGptConnection(COUSIN, callback)).rejects.toMatchObject({ reason: "no_pending" });

    vi.useFakeTimers({ toFake: ["Date"] });
    try {
      const late = startAndApprove(COUSIN);
      vi.setSystemTime(Date.now() + 11 * 60 * 1000);
      await expect(finishChatGptConnection(COUSIN, late)).rejects.toMatchObject({ reason: "no_pending" });
    } finally {
      vi.useRealTimers();
    }
  });

  it("ends the attempt when ChatGPT reports the person declined", async () => {
    const callback = startAndApprove(COUSIN, 51234, "&error=access_denied").replace("code=fixture-code&", "");
    await expect(finishChatGptConnection(COUSIN, callback)).rejects.toMatchObject({ reason: "denied" });
    await expect(finishChatGptConnection(COUSIN, callback)).rejects.toMatchObject({ reason: "no_pending" });
  });

  it("records a sign-in without plan usage as needing reconnection", async () => {
    exchangeMock.mockResolvedValueOnce({ registration: registration("cousin-chatgpt"), grant: null });
    await expect(finishChatGptConnection(COUSIN, startAndApprove(COUSIN))).resolves.toBe("plan_declined");
    expect(appConnectionStatus(COUSIN)).toBe("reauthorization_required");
    await expect(getChatGptAccessToken(COUSIN)).rejects.toMatchObject({ reason: "reauthorization_required" });
  });

  it("reconnects with the same ChatGPT client and rejects a different account", async () => {
    await connect(COUSIN, "cousin-chatgpt", "cousin-access");
    const { authorizeUrl } = startChatGptConnection(COUSIN, loopbackRedirectUri(51234));
    expect(new URL(authorizeUrl).searchParams.get("client_id")).toBe("oaiapp_cousin-chatgpt");
    const state = new URL(authorizeUrl).searchParams.get("state");
    exchangeMock.mockRejectedValueOnce(new ChatGptOAuthError("invalid_identity"));
    await expect(finishChatGptConnection(COUSIN, `?code=c&state=${state}`)).rejects.toMatchObject({ reason: "different_account" });
    // The existing connection is untouched.
    await expect(getChatGptAccessToken(COUSIN)).resolves.toBe("cousin-access");
  });

  it("disconnects only the signed-in user's own connection", async () => {
    await connect(COUSIN, "cousin-chatgpt", "cousin-access");
    await connect(FRIEND, "friend-chatgpt", "friend-access");
    disconnectChatGpt(COUSIN);
    expect(appConnectionStatus(COUSIN)).toBe("none");
    await expect(getChatGptAccessToken(COUSIN)).rejects.toMatchObject({ reason: "not_configured" });
    await expect(getChatGptAccessToken(FRIEND)).resolves.toBe("friend-access");
    // A later sign-in starts a fresh registration, so a different ChatGPT
    // account can be connected.
    const { authorizeUrl } = startChatGptConnection(COUSIN, loopbackRedirectUri(51234));
    expect(new URL(authorizeUrl).searchParams.get("client_id")).toBe("dynamic_agent_client");
  });
});

describe("renewing an in-app connection", () => {
  it("refreshes an expiring grant once, even for concurrent requests", async () => {
    exchangeMock.mockResolvedValueOnce({
      registration: registration("cousin-chatgpt"),
      grant: grant("old-access", Date.now() + 10_000),
    });
    await finishChatGptConnection(COUSIN, startAndApprove(COUSIN));
    refreshMock.mockImplementation(async () => grant("new-access"));
    const tokens = await Promise.all([getChatGptAccessToken(COUSIN), getChatGptAccessToken(COUSIN)]);
    expect(tokens).toEqual(["new-access", "new-access"]);
    expect(refreshMock).toHaveBeenCalledTimes(1);
    expect(refreshMock.mock.calls[0][0]).toMatchObject({ clientId: "oaiapp_cousin-chatgpt" });
    await expect(getChatGptAccessToken(COUSIN)).resolves.toBe("new-access");
  });

  it("asks to reconnect when OpenAI no longer accepts the refresh token", async () => {
    exchangeMock.mockResolvedValueOnce({
      registration: registration("cousin-chatgpt"),
      grant: grant("old-access", Date.now() - 1),
    });
    await finishChatGptConnection(COUSIN, startAndApprove(COUSIN));
    refreshMock.mockRejectedValueOnce(new ChatGptOAuthError("invalid_grant"));
    await expect(getChatGptAccessToken(COUSIN)).rejects.toMatchObject({ reason: "reauthorization_required" });
    expect(appConnectionStatus(COUSIN)).toBe("reauthorization_required");
  });

  it("renews once after an API rejection and then backs off", async () => {
    await connect(COUSIN, "cousin-chatgpt", "rejected-access");
    refreshMock.mockImplementationOnce(async () => grant("fresh-access"));
    await expect(getChatGptAccessToken(COUSIN, "rejected-access")).resolves.toBe("fresh-access");
    // The fresh token is also rejected: renewal is not retried within a minute.
    await expect(getChatGptAccessToken(COUSIN, "fresh-access")).rejects.toMatchObject({ reason: "unavailable" });
    await expect(getChatGptAccessToken(COUSIN)).rejects.toMatchObject({ reason: "unavailable" });
    expect(refreshMock).toHaveBeenCalledTimes(1);
    vi.useFakeTimers({ toFake: ["Date"] });
    try {
      vi.setSystemTime(Date.now() + 61_000);
      refreshMock.mockImplementationOnce(async () => grant("later-access"));
      await expect(getChatGptAccessToken(COUSIN)).resolves.toBe("later-access");
    } finally {
      vi.useRealTimers();
    }
  });

  it("does not resurrect a connection removed during a refresh", async () => {
    exchangeMock.mockResolvedValueOnce({
      registration: registration("cousin-chatgpt"),
      grant: grant("old-access", Date.now() - 1),
    });
    await finishChatGptConnection(COUSIN, startAndApprove(COUSIN));
    refreshMock.mockImplementationOnce(async () => {
      disconnectChatGpt(COUSIN);
      return grant("new-access");
    });
    await expect(getChatGptAccessToken(COUSIN)).rejects.toMatchObject({ reason: "not_configured" });
    expect(appConnectionStatus(COUSIN)).toBe("none");
  });
});

describe("callbackParams", () => {
  const redirect = "http://127.0.0.1:51234/auth/callback";
  it("accepts a full loopback address or a bare query string", () => {
    expect(callbackParams(`${redirect}?code=a&state=b`, redirect).get("code")).toBe("a");
    expect(callbackParams("http://localhost:51234/auth/callback?code=a", redirect).get("code")).toBe("a");
    expect(callbackParams("?code=a&state=b", redirect).get("state")).toBe("b");
    expect(callbackParams("code=a&state=b", redirect).get("state")).toBe("b");
  });
  it("rejects other hosts, ports and paths", () => {
    for (const value of [
      "https://evil.example/auth/callback?code=a",
      "http://127.0.0.1:1/auth/callback?code=a",
      "http://127.0.0.1:51234/other?code=a",
      "",
    ]) {
      expect(() => callbackParams(value, redirect)).toThrow();
    }
  });
});
