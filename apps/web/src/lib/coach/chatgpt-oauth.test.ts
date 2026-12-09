import { createHash, randomUUID } from "node:crypto";
import { generateKeyPair, SignJWT } from "jose";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import {
  beginAuthorization, CHATGPT_ISSUER, exchangeAuthorizationCode, readAuthorizationCallback,
} from "./chatgpt-oauth";

const redirect = "http://127.0.0.1:45451/auth/callback";
const host = `urn:uuid:${randomUUID()}`;
const registration = { issuer: CHATGPT_ISSUER, subject: "verified-chatgpt-subject", clientId: "oaiapp_test" } as const;
const callback = { code: "fixture-code", clientId: registration.clientId };
let keys: Awaited<ReturnType<typeof generateKeyPair>>;
let untrustedKeys: Awaited<ReturnType<typeof generateKeyPair>>;

beforeAll(async () => {
  [keys, untrustedKeys] = await Promise.all([generateKeyPair("RS256"), generateKeyPair("RS256")]);
});
afterEach(() => vi.unstubAllGlobals());

async function tokenFor(nonce: string, changes: Record<string, unknown> = {}, signingKey = keys.privateKey) {
  return new SignJWT({
    iss: CHATGPT_ISSUER, aud: registration.clientId, sub: registration.subject, nonce,
    iat: Math.floor(Date.now() / 1000), exp: Math.floor(Date.now() / 1000) + 3600, ...changes,
  }).setProtectedHeader({ alg: "RS256" }).sign(signingKey);
}

function mockToken(idToken: string, scope = "openid offline_access resource.invoke chatgpt.tokens.use.direct") {
  const fetcher = vi.fn(async () => Response.json({
    id_token: idToken, access_token: "fixture-access", refresh_token: "fixture-refresh",
    token_type: "Bearer", expires_in: 3600, scope,
  }));
  vi.stubGlobal("fetch", fetcher);
  return fetcher;
}

describe("ChatGPT browser authorization", () => {
  it("uses dynamic registration, fresh PKCE/state/nonce, and exchanges the issued client ID", async () => {
    const attempt = beginAuthorization(redirect, host);
    const again = beginAuthorization(redirect, host);
    expect(attempt.state).not.toEqual(again.state);
    expect(attempt.nonce).not.toEqual(again.nonce);
    expect(attempt.verifier).not.toEqual(again.verifier);
    expect(Object.fromEntries(attempt.url.searchParams)).toMatchObject({
      client_id: "dynamic_agent_client", agent_name_hint: "Whoop Dashboard", ext_agent_host_id: host,
      redirect_uri: redirect, response_type: "code", resource: "https://api.openai.com/v1",
      scope: "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
      nonce: attempt.nonce, state: attempt.state, code_challenge_method: "S256",
      code_challenge: createHash("sha256").update(attempt.verifier).digest("base64url"),
    });
    expect(attempt.url.href).not.toContain(attempt.verifier);
    const result = readAuthorizationCallback(new URLSearchParams({
      state: attempt.state, code: callback.code, client_id: callback.clientId,
    }), attempt);
    const fetcher = mockToken(await tokenFor(attempt.nonce));
    await expect(exchangeAuthorizationCode(attempt, result, async () => keys.publicKey)).resolves.toMatchObject({
      registration,
      grant: { accessToken: "fixture-access", refreshToken: "fixture-refresh" },
    });
    expect(fetcher).toHaveBeenCalledWith(`${CHATGPT_ISSUER}/api/accounts/oauth/token`, expect.objectContaining({
      method: "POST", redirect: "error", body: new URLSearchParams({
        grant_type: "authorization_code", client_id: registration.clientId, code: result.code, redirect_uri: redirect,
        code_verifier: attempt.verifier, resource: "https://api.openai.com/v1",
      }),
    }));
  });

  it("binds reauthorization to the original client ID and validates callback state before OAuth errors", () => {
    const attempt = beginAuthorization(redirect, host, registration);
    expect(attempt.url.searchParams.get("client_id")).toBe(registration.clientId);
    expect(attempt.url.searchParams.has("agent_name_hint")).toBe(false);
    expect(attempt.url.searchParams.has("id_token_hint")).toBe(false);
    expect(readAuthorizationCallback(new URLSearchParams({ state: attempt.state, code: callback.code }), attempt)).toEqual(callback);
    expect(() => readAuthorizationCallback(new URLSearchParams({ state: attempt.state, code: "fixture", client_id: "oaiapp_other" }), attempt))
      .toThrow(expect.objectContaining({ reason: "invalid_callback" }));
    expect(() => readAuthorizationCallback(new URLSearchParams({ state: "wrong", error: "access_denied" }), attempt))
      .toThrow(expect.objectContaining({ reason: "invalid_callback" }));
    expect(() => readAuthorizationCallback(new URLSearchParams({ state: attempt.state, error: "access_denied" }), attempt))
      .toThrow(expect.objectContaining({ reason: "denied" }));
    expect(() => readAuthorizationCallback(new URLSearchParams(`state=${attempt.state}&state=${attempt.state}&code=fixture`), attempt))
      .toThrow(expect.objectContaining({ reason: "invalid_callback" }));
  });

  it.each(["", "dynamic_agent_client"])("requires an issued client ID during registration (%j)", (clientId) => {
    const attempt = beginAuthorization(redirect, host);
    expect(() => readAuthorizationCallback(new URLSearchParams({ state: attempt.state, code: "fixture", client_id: clientId }), attempt))
      .toThrow(expect.objectContaining({ reason: "invalid_callback" }));
  });

  it("reuses the issued client with fresh OAuth secrets after a rejected authorization code", async () => {
    const attempt = beginAuthorization(redirect, host);
    vi.stubGlobal("fetch", vi.fn(async () => Response.json({ error: "invalid_grant" }, { status: 400 })));
    await expect(exchangeAuthorizationCode(attempt, callback, async () => keys.publicKey))
      .rejects.toMatchObject({ reason: "invalid_grant" });
    const retry = beginAuthorization(redirect, host, undefined, false, callback.clientId);
    expect(retry.url.searchParams.get("client_id")).toBe(callback.clientId);
    expect(retry.url.searchParams.has("agent_name_hint")).toBe(false);
    expect(retry.state).not.toBe(attempt.state);
    expect(retry.verifier).not.toBe(attempt.verifier);
    expect(readAuthorizationCallback(new URLSearchParams({ state: retry.state, code: "fresh-code" }), retry))
      .toEqual({ clientId: callback.clientId, code: "fresh-code" });
  });

  it.each([
    { iss: "https://example.test" }, { aud: "oaiapp_other" }, { exp: 1 }, { nonce: "wrong" },
    { sub: "other-account" }, { azp: "oaiapp_other" }, { aud: [registration.clientId, "oaiapp_other"] },
  ])("rejects invalid ID token claims %j", async (changes) => {
    const attempt = beginAuthorization(redirect, host, registration);
    mockToken(await tokenFor(attempt.nonce, changes));
    await expect(exchangeAuthorizationCode(attempt, callback, async () => keys.publicKey))
      .rejects.toMatchObject({ reason: "invalid_identity" });
  });

  it("rejects an untrusted ID token signature and relies on the token response for granted plan scope", async () => {
    const attempt = beginAuthorization(redirect, host);
    mockToken(await tokenFor(attempt.nonce, {}, untrustedKeys.privateKey));
    await expect(exchangeAuthorizationCode(attempt, callback, async () => keys.publicKey))
      .rejects.toMatchObject({ reason: "invalid_identity" });
    const result = readAuthorizationCallback(new URLSearchParams({
      state: attempt.state, code: callback.code, client_id: callback.clientId, scope: "chatgpt.tokens.use.direct",
    }), attempt);
    mockToken(await tokenFor(attempt.nonce), "openid chatgpt.tokens.use.direct.other");
    await expect(exchangeAuthorizationCode(attempt, result, async () => keys.publicKey)).resolves.toEqual({ registration, grant: null });
  });
});
