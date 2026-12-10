import "server-only";
import { GarminConnectError } from "./errors";
import { oauth1Header, type OAuth1Consumer, type OAuth1Token } from "./oauth1";
import { saveConnectTokens, type GarminConnectTokens } from "./tokens";

// Garmin Connect sign-in, the way the Garmin Connect mobile app does it and
// the open-source clients garth / python-garminconnect / garminconnect-js
// reproduce it:
//
//   1. sso.garmin.com/sso/signin: GET for the CSRF token, POST email+password.
//      Garmin answers with a page titled "Success" holding a service ticket,
//      or a page about MFA when the account has two-step verification.
//   2. (MFA) POST the one-time code to /sso/verifyMFA/loginEnterMfaCode.
//   3. connectapi.garmin.com/oauth-service/oauth/preauthorized?ticket=...
//      (OAuth1, signed with the app's consumer key) -> an OAuth1 token+secret.
//   4. .../oauth/exchange/user/2.0 (OAuth1 signed) -> the OAuth2 bearer.
//      The same call, repeated, refreshes the OAuth2 token for about a year
//      without the password.
//
// UNOFFICIAL: this is Garmin Connect's private web API. It can change or be
// blocked without notice and is against Garmin's terms; it is a stopgap until
// the official Training API replaces it (docs/decisions/DECISIONS.md).
//
// THE PASSWORD: used for exactly one POST body in `startLogin` and dropped. It
// is never stored, logged, returned or put in an error message. Only the OAuth
// tokens are kept (tokens.ts). A failed login is never retried automatically.

export const SSO_BASE = "https://sso.garmin.com/sso";
const SSO_EMBED = `${SSO_BASE}/embed`;
export const CONNECT_API_BASE = "https://connectapi.garmin.com";
const OAUTH_CONSUMER_URL = "https://thegarth.s3.amazonaws.com/oauth_consumer.json";
/** The app identity Garmin's mobile OAuth endpoints expect. */
export const OAUTH_USER_AGENT = "com.garmin.android.apps.connectmobile";

const SIGNIN_PARAMS: Record<string, string> = {
  id: "gauth-widget",
  embedWidget: "true",
  gauthHost: SSO_EMBED,
  service: SSO_EMBED,
  source: SSO_EMBED,
  redirectAfterAccountLoginUrl: SSO_EMBED,
  redirectAfterAccountCreationUrl: SSO_EMBED,
};
const EMBED_PARAMS: Record<string, string> = {
  id: "gauth-widget",
  embedWidget: "true",
  gauthHost: SSO_BASE,
};

const HTTP_TIMEOUT_MS = 20_000;
const MAX_REDIRECTS = 6;
/** How long a user has to type the one-time code. */
export const MFA_PENDING_TTL_MS = 5 * 60_000;
const MFA_MAX_ATTEMPTS = 3;

// ---------------------------------------------------------------------------
// Cookie jar: the sign-in flow is a short browser-like session on one host.
// ---------------------------------------------------------------------------

export class CookieJar {
  private readonly cookies = new Map<string, string>();

  ingest(res: Response): void {
    const headers = res.headers as Headers & { getSetCookie?: () => string[] };
    const lines = headers.getSetCookie?.() ?? [];
    for (const line of lines) {
      const [pair] = line.split(";");
      const eq = pair.indexOf("=");
      if (eq <= 0) continue;
      const name = pair.slice(0, eq).trim();
      const value = pair.slice(eq + 1).trim();
      if (value === "" || /expires=thu, 01 jan 1970/i.test(line)) this.cookies.delete(name);
      else this.cookies.set(name, value);
    }
  }

  header(): string | undefined {
    if (this.cookies.size === 0) return undefined;
    return [...this.cookies].map(([k, v]) => `${k}=${v}`).join("; ");
  }

  snapshot(): [string, string][] {
    return [...this.cookies];
  }

  static from(entries: [string, string][]): CookieJar {
    const jar = new CookieJar();
    for (const [k, v] of entries) jar.cookies.set(k, v);
    return jar;
  }
}

type HttpInit = {
  method?: "GET" | "POST";
  headers?: Record<string, string>;
  body?: string;
};

/** fetch with our own redirect loop, so cookies set on a redirect are kept. */
async function ssoRequest(
  jar: CookieJar,
  url: string,
  init: HttpInit,
  fetchImpl: typeof fetch,
): Promise<{ status: number; text: string; headers: Headers }> {
  let current = url;
  let method = init.method ?? "GET";
  let body = init.body;
  for (let hop = 0; hop <= MAX_REDIRECTS; hop += 1) {
    let res: Response;
    try {
      res = await fetchImpl(current, {
        method,
        headers: {
          "User-Agent": OAUTH_USER_AGENT,
          Accept: "text/html,application/json,*/*",
          ...(init.headers ?? {}),
          ...(jar.header() ? { Cookie: jar.header() as string } : {}),
        },
        body,
        redirect: "manual",
        cache: "no-store",
        signal: AbortSignal.timeout(HTTP_TIMEOUT_MS),
      });
    } catch {
      throw new GarminConnectError("unreachable", "Couldn't reach Garmin. Try again in a moment.");
    }
    jar.ingest(res);
    const location = res.headers.get("location");
    if (res.status >= 300 && res.status < 400 && location) {
      const next = new URL(location, current);
      // The jar holds the SSO session and the password goes in the POST body:
      // never follow a redirect off Garmin's sign-in host.
      if (next.protocol !== "https:" || next.host !== "sso.garmin.com") {
        throw new GarminConnectError("blocked", "Garmin's sign-in sent us somewhere unexpected. Try again later.");
      }
      current = next.toString();
      if (res.status === 303 || ((res.status === 301 || res.status === 302) && method === "POST")) {
        method = "GET";
        body = undefined;
      }
      continue;
    }
    return { status: res.status, text: await res.text(), headers: res.headers };
  }
  throw new GarminConnectError("invalid_response", "Garmin sign-in redirected too many times.");
}

function failForStatus(status: number, headers: Headers): never {
  if (status === 429) {
    const retry = Number(headers.get("retry-after"));
    throw new GarminConnectError(
      "rate_limited",
      "Garmin is rate-limiting sign-ins. Wait about 15 minutes before trying again.",
      { status, retryAfterS: Number.isFinite(retry) && retry > 0 ? retry : 15 * 60 },
    );
  }
  if (status === 403) {
    throw new GarminConnectError(
      "blocked",
      "Garmin refused this sign-in request. Try again later, or sign in to Garmin Connect in a browser first.",
      { status },
    );
  }
  if (status >= 500) {
    throw new GarminConnectError("unreachable", "Garmin is not answering right now. Try again later.", { status });
  }
  throw new GarminConnectError("invalid_response", `Garmin sign-in answered an unexpected status (HTTP ${status}).`, {
    status,
  });
}

// ---------------------------------------------------------------------------
// The app's OAuth consumer. It is Garmin Connect's own public app identity
// (not a secret of ours or of the user); garth publishes it as a JSON file.
// An environment override lets a deploy pin it without any network fetch.
// ---------------------------------------------------------------------------

let consumerCache: OAuth1Consumer | null = null;

export function clearConsumerCache(): void {
  consumerCache = null;
}

export async function getOAuthConsumer(fetchImpl: typeof fetch = fetch): Promise<OAuth1Consumer> {
  if (consumerCache) return consumerCache;
  const envKey = process.env.GARMIN_CONNECT_CONSUMER_KEY;
  const envSecret = process.env.GARMIN_CONNECT_CONSUMER_SECRET;
  if (envKey && envSecret) {
    consumerCache = { key: envKey, secret: envSecret };
    return consumerCache;
  }
  let res: Response;
  try {
    res = await fetchImpl(OAUTH_CONSUMER_URL, {
      cache: "no-store",
      signal: AbortSignal.timeout(HTTP_TIMEOUT_MS),
    });
  } catch {
    throw new GarminConnectError("unreachable", "Couldn't load Garmin's app identity. Try again in a moment.");
  }
  if (!res.ok) {
    throw new GarminConnectError("unreachable", "Couldn't load Garmin's app identity. Try again in a moment.", {
      status: res.status,
    });
  }
  const body = (await res.json().catch(() => null)) as {
    consumer_key?: unknown;
    consumer_secret?: unknown;
  } | null;
  if (!body || typeof body.consumer_key !== "string" || typeof body.consumer_secret !== "string") {
    throw new GarminConnectError("invalid_response", "Garmin's app identity was not in the expected shape.");
  }
  consumerCache = { key: body.consumer_key, secret: body.consumer_secret };
  return consumerCache;
}

// ---------------------------------------------------------------------------
// OAuth1 preauthorized token and OAuth2 exchange / refresh
// ---------------------------------------------------------------------------

export type OAuth1Grant = OAuth1Token & { mfa_token?: string };

async function oauthCall(
  url: string,
  method: "GET" | "POST",
  consumer: OAuth1Consumer,
  token: OAuth1Token | null,
  form: Record<string, string> | null,
  fetchImpl: typeof fetch,
): Promise<{ status: number; text: string; headers: Headers }> {
  let res: Response;
  try {
    res = await fetchImpl(url, {
      method,
      headers: {
        "User-Agent": OAUTH_USER_AGENT,
        Authorization: oauth1Header({ method, url, consumer, token, bodyParams: form ?? undefined }),
        ...(form ? { "Content-Type": "application/x-www-form-urlencoded" } : {}),
      },
      body: form ? new URLSearchParams(form).toString() : undefined,
      cache: "no-store",
      signal: AbortSignal.timeout(HTTP_TIMEOUT_MS),
    });
  } catch {
    throw new GarminConnectError("unreachable", "Couldn't reach Garmin. Try again in a moment.");
  }
  return { status: res.status, text: await res.text(), headers: res.headers };
}

export async function getOAuth1Grant(
  ticket: string,
  consumer: OAuth1Consumer,
  fetchImpl: typeof fetch,
): Promise<OAuth1Grant> {
  const url =
    `${CONNECT_API_BASE}/oauth-service/oauth/preauthorized?` +
    new URLSearchParams({
      ticket,
      "login-url": SSO_EMBED,
      "accepts-mfa-tokens": "true",
    }).toString();
  const res = await oauthCall(url, "GET", consumer, null, null, fetchImpl);
  if (res.status === 429 || res.status === 403 || res.status >= 500) failForStatus(res.status, res.headers);
  if (res.status < 200 || res.status >= 300) {
    throw new GarminConnectError("invalid_credentials", "Garmin did not accept that sign-in. Check your email and password.", {
      status: res.status,
    });
  }
  const q = new URLSearchParams(res.text);
  const token = q.get("oauth_token");
  const secret = q.get("oauth_token_secret");
  if (!token || !secret) {
    throw new GarminConnectError("invalid_response", "Garmin's sign-in answer had no token.");
  }
  const mfa = q.get("mfa_token");
  return { token, secret, ...(mfa ? { mfa_token: mfa } : {}) };
}

export type OAuth2Grant = { access_token: string; refresh_token?: string; expires_at: string };

/**
 * Exchange (or refresh: it is the same call) an OAuth1 grant for an OAuth2
 * bearer. A 401/403 means Garmin revoked the OAuth1 grant: `needs_reconnect`.
 */
export async function exchangeOAuth2(
  grant: OAuth1Grant,
  consumer: OAuth1Consumer,
  fetchImpl: typeof fetch = fetch,
  now: () => number = Date.now,
): Promise<OAuth2Grant> {
  const form = grant.mfa_token ? { mfa_token: grant.mfa_token } : null;
  const res = await oauthCall(
    `${CONNECT_API_BASE}/oauth-service/oauth/exchange/user/2.0`,
    "POST",
    consumer,
    { token: grant.token, secret: grant.secret },
    form ?? {},
    fetchImpl,
  );
  if (res.status === 401 || res.status === 403) {
    throw new GarminConnectError(
      "needs_reconnect",
      "Garmin no longer accepts the saved connection. Reconnect Garmin Connect in Settings.",
      { status: res.status },
    );
  }
  if (res.status === 429 || res.status >= 500) failForStatus(res.status, res.headers);
  if (res.status < 200 || res.status >= 300) {
    throw new GarminConnectError("invalid_response", `Garmin token exchange failed (HTTP ${res.status}).`, {
      status: res.status,
    });
  }
  let body: { access_token?: unknown; refresh_token?: unknown; expires_in?: unknown };
  try {
    body = JSON.parse(res.text) as typeof body;
  } catch {
    throw new GarminConnectError("invalid_response", "Garmin's token answer was not JSON.");
  }
  if (typeof body.access_token !== "string" || !body.access_token) {
    throw new GarminConnectError("invalid_response", "Garmin's token answer had no access token.");
  }
  const expiresIn = typeof body.expires_in === "number" && body.expires_in > 0 ? body.expires_in : 3600;
  return {
    access_token: body.access_token,
    ...(typeof body.refresh_token === "string" ? { refresh_token: body.refresh_token } : {}),
    expires_at: new Date(now() + expiresIn * 1000).toISOString(),
  };
}

async function finishLogin(
  userId: number,
  ticket: string,
  fetchImpl: typeof fetch,
  now: () => number,
): Promise<void> {
  const consumer = await getOAuthConsumer(fetchImpl);
  const oauth1 = await getOAuth1Grant(ticket, consumer, fetchImpl);
  const oauth2 = await exchangeOAuth2(oauth1, consumer, fetchImpl, now);
  const tokens: GarminConnectTokens = { oauth1, oauth2 };
  saveConnectTokens(userId, tokens);
}

// ---------------------------------------------------------------------------
// Lockout-friendly guard. We never retry a login on our own; this also stops a
// user (or a script) hammering Garmin with a wrong password, which locks the
// account. In-memory per process, like the existing Garmin token cache.
// ---------------------------------------------------------------------------

const MIN_GAP_MS = 5_000;
const FAILURE_LIMIT = 3;
const FAILURE_WINDOW_MS = 15 * 60_000;
const RATE_LIMIT_HOLD_MS = 15 * 60_000;

type GuardState = { lastAttempt: number; failures: number[]; blockedUntil: number };
const guards = new Map<number, GuardState>();

export function resetLoginGuard(): void {
  guards.clear();
}

function guardFor(userId: number): GuardState {
  let g = guards.get(userId);
  if (!g) {
    g = { lastAttempt: 0, failures: [], blockedUntil: 0 };
    guards.set(userId, g);
  }
  return g;
}

function assertMayAttempt(userId: number, now: number): void {
  const g = guardFor(userId);
  g.failures = g.failures.filter((t) => now - t < FAILURE_WINDOW_MS);
  if (g.blockedUntil > now || g.failures.length >= FAILURE_LIMIT) {
    const until = Math.max(g.blockedUntil, (g.failures[0] ?? now) + FAILURE_WINDOW_MS);
    throw new GarminConnectError(
      "rate_limited",
      "Too many sign-in attempts. Wait a few minutes before trying again, so Garmin does not lock your account.",
      { retryAfterS: Math.max(1, Math.ceil((until - now) / 1000)) },
    );
  }
  if (now - g.lastAttempt < MIN_GAP_MS) {
    throw new GarminConnectError("rate_limited", "Please wait a few seconds before trying again.", {
      retryAfterS: Math.ceil((MIN_GAP_MS - (now - g.lastAttempt)) / 1000),
    });
  }
  g.lastAttempt = now;
}

function noteOutcome(userId: number, err: unknown, now: number): void {
  const g = guardFor(userId);
  if (!err) {
    g.failures = [];
    g.blockedUntil = 0;
    return;
  }
  if (err instanceof GarminConnectError) {
    if (err.code === "invalid_credentials" || err.code === "account_locked") g.failures.push(now);
    if (err.code === "rate_limited" || err.code === "blocked") {
      g.blockedUntil = now + (err.retryAfterS ? err.retryAfterS * 1000 : RATE_LIMIT_HOLD_MS);
    }
  }
}

// ---------------------------------------------------------------------------
// Pending MFA state: the signed-in-but-not-verified SSO session, held in this
// process for a few minutes, keyed by the user who started it. No password.
// ---------------------------------------------------------------------------

type Pending = {
  cookies: [string, string][];
  csrf: string;
  createdAt: number;
  attempts: number;
};

// On globalThis so every route bundle in the process sees the same map.
const globalStore = globalThis as { __garminConnectPending?: Map<number, Pending> };
function pendingStore(): Map<number, Pending> {
  globalStore.__garminConnectPending ??= new Map();
  return globalStore.__garminConnectPending;
}

export function hasPendingMfa(userId: number, now: number = Date.now()): boolean {
  const p = pendingStore().get(userId);
  if (!p) return false;
  if (now - p.createdAt > MFA_PENDING_TTL_MS) {
    pendingStore().delete(userId);
    return false;
  }
  return true;
}

export function clearPendingMfa(userId: number): void {
  pendingStore().delete(userId);
}

// ---------------------------------------------------------------------------
// Public flow
// ---------------------------------------------------------------------------

export type LoginResult = { status: "connected" } | { status: "needs_mfa" };

const CSRF_RE = /name="_csrf"\s+value="(.+?)"/;
const TITLE_RE = /<title>(.+?)<\/title>/;
const TICKET_RE = /embed\?ticket=([^"]+)"/;

function qs(params: Record<string, string>): string {
  return new URLSearchParams(params).toString();
}

function form(params: Record<string, string>): string {
  return new URLSearchParams(params).toString();
}

/** Look at a sign-in response page and decide what Garmin said. */
function readSigninPage(
  text: string,
): { kind: "ticket"; ticket: string } | { kind: "mfa"; csrf: string } | { kind: "locked" } | { kind: "rejected" } {
  const title = TITLE_RE.exec(text)?.[1] ?? "";
  if (title === "Success") {
    const ticket = TICKET_RE.exec(text)?.[1];
    if (ticket) return { kind: "ticket", ticket };
    return { kind: "rejected" };
  }
  if (/MFA/i.test(title)) {
    const csrf = CSRF_RE.exec(text)?.[1];
    if (csrf) return { kind: "mfa", csrf };
    return { kind: "rejected" };
  }
  if (/locked/i.test(title) || /AccountLocked|account has been locked/i.test(text)) return { kind: "locked" };
  return { kind: "rejected" };
}

/**
 * Sign in with email and password. Returns `connected` (tokens stored) or
 * `needs_mfa` (call `submitMfaCode` next). Throws `GarminConnectError`. The
 * password is read here and nowhere else.
 */
export async function startLogin(opts: {
  userId: number;
  email: string;
  password: string;
  fetchImpl?: typeof fetch;
  now?: () => number;
}): Promise<LoginResult> {
  const fetchImpl = opts.fetchImpl ?? fetch;
  const now = opts.now ?? Date.now;
  assertMayAttempt(opts.userId, now());
  clearPendingMfa(opts.userId);
  try {
    const result = await runSignin(opts, fetchImpl, now);
    noteOutcome(opts.userId, null, now());
    return result;
  } catch (err) {
    noteOutcome(opts.userId, err, now());
    throw err;
  }
}

async function runSignin(
  opts: { userId: number; email: string; password: string },
  fetchImpl: typeof fetch,
  now: () => number,
): Promise<LoginResult> {
  const jar = new CookieJar();
  const signinUrl = `${SSO_BASE}/signin?${qs(SIGNIN_PARAMS)}`;

  // Seed the session cookies the way the embedded widget does.
  const embed = await ssoRequest(jar, `${SSO_EMBED}?${qs(EMBED_PARAMS)}`, {}, fetchImpl);
  if (embed.status >= 400) failForStatus(embed.status, embed.headers);

  const page = await ssoRequest(jar, signinUrl, { headers: { Referer: SSO_EMBED } }, fetchImpl);
  if (page.status >= 400) failForStatus(page.status, page.headers);
  const csrf = CSRF_RE.exec(page.text)?.[1];
  if (!csrf) {
    throw new GarminConnectError("blocked", "Garmin's sign-in page was not the expected one. Try again later.");
  }

  const posted = await ssoRequest(
    jar,
    signinUrl,
    {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded", Referer: signinUrl },
      body: form({ username: opts.email, password: opts.password, embed: "true", _csrf: csrf }),
    },
    fetchImpl,
  );
  if (posted.status >= 400) failForStatus(posted.status, posted.headers);

  const read = readSigninPage(posted.text);
  if (read.kind === "mfa") {
    pendingStore().set(opts.userId, {
      cookies: jar.snapshot(),
      csrf: read.csrf,
      createdAt: now(),
      attempts: 0,
    });
    return { status: "needs_mfa" };
  }
  if (read.kind === "locked") {
    throw new GarminConnectError(
      "account_locked",
      "Garmin says this account is locked. Unlock it at garmin.com, then try again.",
    );
  }
  if (read.kind === "rejected") {
    throw new GarminConnectError("invalid_credentials", "Garmin did not accept that email and password.");
  }
  await finishLogin(opts.userId, read.ticket, fetchImpl, now);
  return { status: "connected" };
}

/** Second step of a sign-in that asked for a one-time code. */
export async function submitMfaCode(opts: {
  userId: number;
  code: string;
  fetchImpl?: typeof fetch;
  now?: () => number;
}): Promise<LoginResult> {
  const fetchImpl = opts.fetchImpl ?? fetch;
  const now = opts.now ?? Date.now;
  const pending = pendingStore().get(opts.userId);
  if (!pending || now() - pending.createdAt > MFA_PENDING_TTL_MS) {
    clearPendingMfa(opts.userId);
    throw new GarminConnectError("mfa_expired", "That sign-in expired. Start again with your email and password.");
  }
  pending.attempts += 1;
  if (pending.attempts > MFA_MAX_ATTEMPTS) {
    clearPendingMfa(opts.userId);
    throw new GarminConnectError("mfa_expired", "Too many wrong codes. Start again with your email and password.");
  }

  const jar = CookieJar.from(pending.cookies);
  const verifyUrl = `${SSO_BASE}/verifyMFA/loginEnterMfaCode?${qs(SIGNIN_PARAMS)}`;
  const res = await ssoRequest(
    jar,
    verifyUrl,
    {
      method: "POST",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
        Referer: `${SSO_BASE}/signin?${qs(SIGNIN_PARAMS)}`,
      },
      body: form({
        "mfa-code": opts.code,
        embed: "true",
        _csrf: pending.csrf,
        fromPage: "setupEnterMfaCode",
      }),
    },
    fetchImpl,
  );
  if (res.status >= 400) failForStatus(res.status, res.headers);

  const read = readSigninPage(res.text);
  if (read.kind !== "ticket") {
    // Wrong or stale code. Keep the pending session for another try; the next
    // page carries a fresh CSRF token when Garmin sent one.
    const fresh = CSRF_RE.exec(res.text)?.[1];
    if (fresh) pending.csrf = fresh;
    pending.cookies = jar.snapshot();
    throw new GarminConnectError("mfa_invalid", "That code was not accepted. Check it and try again.");
  }
  clearPendingMfa(opts.userId);
  try {
    await finishLogin(opts.userId, read.ticket, fetchImpl, now);
  } catch (err) {
    noteOutcome(opts.userId, err, now());
    throw err;
  }
  noteOutcome(opts.userId, null, now());
  return { status: "connected" };
}
