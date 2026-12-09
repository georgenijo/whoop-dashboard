import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import { createRemoteJWKSet, jwtVerify, type JWTVerifyGetKey } from "jose";
import { z } from "zod";

export const CHATGPT_ISSUER = "https://auth.openai.com";
const RESOURCE = "https://api.openai.com/v1";
const DIRECT_SCOPE = "chatgpt.tokens.use.direct";
const REQUESTED_SCOPE = `openid profile email offline_access resource.invoke ${DIRECT_SCOPE}`;
const DYNAMIC_CLIENT = "dynamic_agent_client";
const jwks = createRemoteJWKSet(new URL(`${CHATGPT_ISSUER}/.well-known/jwks.json`));

const token = z.string().min(1).regex(/^[!-~]+$/);
const clientId = z.string().regex(/^[A-Za-z0-9._~-]+$/).refine((value) => value !== DYNAMIC_CLIENT);
export const hostId = z.string().regex(/^urn:uuid:[a-f0-9-]+$/).refine((value) => z.uuid().safeParse(value.slice(9)).success);

export const registrationSchema = z.object({
  issuer: z.literal(CHATGPT_ISSUER),
  subject: z.string().min(1),
  clientId,
});
export type ChatGptRegistration = z.infer<typeof registrationSchema>;

export const grantSchema = z.object({
  idToken: token,
  accessToken: token,
  refreshToken: token,
  expiresAt: z.number().int().positive(),
  scopes: z.array(z.string()),
});
export type ChatGptGrant = z.infer<typeof grantSchema>;

export function hasPlanScope(scopes: readonly string[]): boolean {
  return scopes.includes(DIRECT_SCOPE);
}

export class ChatGptOAuthError extends Error {
  constructor(readonly reason: "denied" | "invalid_callback" | "invalid_identity" | "invalid_grant" | "unavailable") {
    super({
      denied: "ChatGPT authorization was declined.",
      invalid_callback: "ChatGPT returned an invalid authorization callback.",
      invalid_identity: "The ChatGPT account could not be verified for this registration.",
      invalid_grant: "This ChatGPT authorization is no longer usable. Start a new browser authorization.",
      unavailable: "ChatGPT authorization is temporarily unavailable.",
    }[reason]);
    this.name = "ChatGptOAuthError";
  }
}

export function beginAuthorization(
  redirectUri: string,
  extAgentHostId: string,
  registration?: ChatGptRegistration,
  consent = false,
  retryClientId?: string,
) {
  const state = randomBytes(32).toString("base64url");
  const nonce = randomBytes(32).toString("base64url");
  const verifier = randomBytes(32).toString("base64url");
  const url = new URL(`${CHATGPT_ISSUER}/api/accounts/authorize`);
  const expectedClientId = registration?.clientId ?? retryClientId;
  url.search = new URLSearchParams({
    client_id: expectedClientId ?? DYNAMIC_CLIENT,
    ext_agent_host_id: extAgentHostId,
    response_type: "code",
    redirect_uri: redirectUri,
    scope: REQUESTED_SCOPE,
    resource: RESOURCE,
    state,
    nonce,
    code_challenge_method: "S256",
    code_challenge: createHash("sha256").update(verifier).digest("base64url"),
  }).toString();
  if (!expectedClientId) url.searchParams.set("agent_name_hint", "Whoop Dashboard");
  if (consent) url.searchParams.set("prompt", "consent");
  return { url, state, nonce, verifier, redirectUri, registration, expectedClientId };
}

type Authorization = ReturnType<typeof beginAuthorization>;

export function readAuthorizationCallback(params: URLSearchParams, attempt: Authorization) {
  for (const name of ["state", "error", "code", "client_id"]) {
    if (params.getAll(name).length > 1) throw new ChatGptOAuthError("invalid_callback");
  }
  const state = Buffer.from(params.get("state") ?? "");
  const expected = Buffer.from(attempt.state);
  if (state.length !== expected.length || !timingSafeEqual(state, expected)) {
    throw new ChatGptOAuthError("invalid_callback");
  }
  const error = params.get("error");
  if (error !== null) throw new ChatGptOAuthError(error === "access_denied" ? "denied" : "unavailable");

  const issued = clientId.safeParse(params.get("client_id") ?? attempt.expectedClientId);
  const code = token.safeParse(params.get("code"));
  if (!code.success || !issued.success || (attempt.expectedClientId && issued.data !== attempt.expectedClientId)) {
    throw new ChatGptOAuthError("invalid_callback");
  }
  return { code: code.data, clientId: issued.data };
}

const tokenResponseSchema = z.object({
  access_token: token,
  refresh_token: token.optional(),
  id_token: token.optional(),
  token_type: z.string().refine((value) => value.toLowerCase() === "bearer"),
  expires_in: z.number().int().positive().max(86_400),
  scope: z.string().optional(),
});
const unusableGrantErrors = new Set([
  "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
  "refresh_token_invalidated", "refresh_token_reused",
]);

async function requestToken(params: Record<string, string>) {
  try {
    const response = await fetch(`${CHATGPT_ISSUER}/api/accounts/oauth/token`, {
      method: "POST",
      body: new URLSearchParams({ ...params, resource: RESOURCE }),
      cache: "no-store",
      redirect: "error",
      signal: AbortSignal.timeout(10_000),
    });
    if (response.status >= 500 || response.status === 429) throw new ChatGptOAuthError("unavailable");
    const body: unknown = await response.json();
    if (response.status !== 200) {
      const oauth = z.object({ error: z.string() }).safeParse(body);
      if ([400, 401].includes(response.status) && oauth.success && unusableGrantErrors.has(oauth.data.error)) {
        throw new ChatGptOAuthError("invalid_grant");
      }
      throw new ChatGptOAuthError("unavailable");
    }
    const result = tokenResponseSchema.safeParse(body);
    if (!result.success) throw new ChatGptOAuthError("unavailable");
    return result.data;
  } catch (error) {
    if (error instanceof ChatGptOAuthError) throw error;
    throw new ChatGptOAuthError("unavailable");
  }
}

export async function exchangeAuthorizationCode(
  attempt: Authorization,
  callback: ReturnType<typeof readAuthorizationCallback>,
  getKey: JWTVerifyGetKey = jwks,
): Promise<{ registration: ChatGptRegistration; grant: ChatGptGrant | null }> {
  const result = await requestToken({
    grant_type: "authorization_code",
    client_id: callback.clientId,
    code: callback.code,
    redirect_uri: attempt.redirectUri,
    code_verifier: attempt.verifier,
  });
  const receivedAt = Date.now();
  if (!result.id_token) throw new ChatGptOAuthError("invalid_identity");

  let registration: ChatGptRegistration;
  try {
    const { payload } = await jwtVerify(result.id_token, getKey, {
      algorithms: ["RS256"],
      issuer: CHATGPT_ISSUER,
      audience: callback.clientId,
      requiredClaims: ["sub", "exp", "iat", "nonce"],
      clockTolerance: 5,
    });
    if (typeof payload.sub !== "string" || !payload.sub || payload.nonce !== attempt.nonce ||
      (payload.azp !== undefined && payload.azp !== callback.clientId) ||
      (Array.isArray(payload.aud) && payload.aud.length > 1 && payload.azp !== callback.clientId) ||
      (attempt.registration && payload.sub !== attempt.registration.subject)) {
      throw new ChatGptOAuthError("invalid_identity");
    }
    registration = { issuer: CHATGPT_ISSUER, subject: payload.sub, clientId: callback.clientId };
  } catch {
    throw new ChatGptOAuthError("invalid_identity");
  }

  const scopes = result.scope?.split(/\s+/).filter(Boolean) ?? [];
  if (!hasPlanScope(scopes)) return { registration, grant: null };
  if (!result.refresh_token) throw new ChatGptOAuthError("unavailable");
  return { registration, grant: {
    idToken: result.id_token,
    accessToken: result.access_token,
    refreshToken: result.refresh_token,
    expiresAt: receivedAt + result.expires_in * 1000,
    scopes,
  } };
}

export async function refreshChatGptGrant(registration: ChatGptRegistration, grant: ChatGptGrant): Promise<ChatGptGrant> {
  const result = await requestToken({
    grant_type: "refresh_token",
    client_id: registration.clientId,
    refresh_token: grant.refreshToken,
  });
  if (!result.refresh_token) throw new ChatGptOAuthError("unavailable");
  return {
    idToken: grant.idToken,
    accessToken: result.access_token,
    refreshToken: result.refresh_token,
    expiresAt: Date.now() + result.expires_in * 1000,
    scopes: result.scope?.split(/\s+/).filter(Boolean) ?? grant.scopes,
  };
}
