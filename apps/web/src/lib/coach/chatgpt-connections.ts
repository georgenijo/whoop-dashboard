import "server-only";
// Per-user ChatGPT plan connections made from inside Coach (web Settings or
// the iPhone app), so each person signed in to Coach spends their own ChatGPT
// plan.
//
// OpenAI's plan-usage sign-in only redirects to a loopback address on the
// device running the browser. The server therefore starts the OAuth attempt
// and keeps its PKCE verifier and nonce, and the client returns the callback:
//   - iPhone: the app listens on 127.0.0.1 while the sign-in sheet is open
//     and forwards the callback query automatically.
//   - Web: the browser lands on a 127.0.0.1 page that does not load, and the
//     person pastes that address into Settings.
// The server then exchanges the code and stores the registration and grant
// encrypted in user_settings, and renews the grant on demand.
//
// The operator's original server-file grant (chatgpt-auth.ts) still works;
// an in-app connection takes precedence over it for the same user.
import { randomUUID } from "node:crypto";
import { isAbsolute } from "node:path";
import { z } from "zod";
import {
  CURRENT_KEY_VERSION,
  assertKeyVersionSupported,
  decrypt,
  encrypt,
} from "@/lib/crypto/vault";
import { openRead, openWrite } from "@/lib/db/connection";
import { forModule } from "@/lib/logger";
import { readProtectedJson } from "./chatgpt-credentials";
import {
  beginAuthorization,
  ChatGptOAuthError,
  exchangeAuthorizationCode,
  grantSchema,
  hasPlanScope,
  hostId,
  readAuthorizationCallback,
  refreshChatGptGrant,
  registrationSchema,
  type ChatGptGrant,
} from "./chatgpt-oauth";

const log = forModule("coach.chatgpt.connections");

const PENDING_TTL_MS = 10 * 60 * 1000;
const RECOVERY_BACKOFF_MS = 60_000;
const HOST_ID_SETTING = "chatgpt_host_id";
export const LOOPBACK_CALLBACK_PATH = "/auth/callback";

export class ChatGptConnectionError extends Error {
  constructor(
    readonly reason:
      | "not_configured"
      | "reauthorization_required"
      | "unavailable"
      | "no_pending"
      | "invalid_callback"
      | "different_account",
  ) {
    super(reason);
    this.name = "ChatGptConnectionError";
  }
}

const connectionSchema = z.strictObject({
  registration: registrationSchema,
  grant: grantSchema.nullable(),
  connectedAt: z.number().int().positive(),
  grantRejected: z.literal(true).optional(),
  recoveryAttemptedAt: z.number().int().positive().optional(),
});
type Connection = z.infer<typeof connectionSchema>;

const pendingSchema = z.strictObject({
  url: z.string().url(),
  state: z.string().min(1),
  nonce: z.string().min(1),
  verifier: z.string().min(1),
  redirectUri: z.string().url(),
  registration: registrationSchema.optional(),
  expectedClientId: z.string().optional(),
  expiresAt: z.number().int().positive(),
});
type Pending = z.infer<typeof pendingSchema>;

type Row = {
  chatgpt_connection: string | null;
  chatgpt_connection_version: number | null;
  chatgpt_pending: string | null;
};

function readRow(userId: number): Row | null {
  // No database means no in-app connection; the operator's server-file grant
  // can still serve them.
  const db = openRead();
  if (!db) return null;
  const row = db
    .prepare(
      "SELECT chatgpt_connection, chatgpt_connection_version, chatgpt_pending FROM user_settings WHERE user_id = ?",
    )
    .get(userId) as Row | undefined;
  return row ?? null;
}

function decryptJson<S extends z.ZodType>(cipher: string, version: number | null, schema: S): z.output<S> | null {
  try {
    assertKeyVersionSupported(version ?? CURRENT_KEY_VERSION);
    const parsed = schema.safeParse(JSON.parse(decrypt(cipher)));
    return parsed.success ? parsed.data : null;
  } catch (error) {
    log.warn({ err: error instanceof Error ? error.name : "unknown" }, "ChatGPT connection could not be decrypted");
    return null;
  }
}

/** The stored connection and its ciphertext (used as a compare-and-swap token). */
function readConnection(userId: number): { connection: Connection; cipher: string } | null {
  const row = readRow(userId);
  if (!row?.chatgpt_connection) return null;
  const connection = decryptJson(row.chatgpt_connection, row.chatgpt_connection_version, connectionSchema);
  return connection ? { connection, cipher: row.chatgpt_connection } : null;
}

function readPending(userId: number): Pending | null {
  const row = readRow(userId);
  if (!row?.chatgpt_pending) return null;
  return decryptJson(row.chatgpt_pending, CURRENT_KEY_VERSION, pendingSchema);
}

function writeColumns(userId: number, columns: Partial<Row>): void {
  const db = openWrite();
  if (!db) throw new ChatGptConnectionError("unavailable");
  const names = Object.keys(columns) as (keyof Row)[];
  const now = new Date().toISOString();
  db.prepare(
    `INSERT INTO user_settings (user_id, ${names.join(", ")}, updated_at)
     VALUES (?, ${names.map(() => "?").join(", ")}, ?)
     ON CONFLICT(user_id) DO UPDATE SET ${names.map((n) => `${n} = excluded.${n}`).join(", ")},
       updated_at = excluded.updated_at`,
  ).run(userId, ...names.map((n) => columns[n] ?? null), now);
}

/**
 * Replace the connection only if it is still the one we read. A disconnect or
 * a new sign-in during a refresh must win over the stale refresh result.
 */
function swapConnection(userId: number, expectedCipher: string, next: Connection): boolean {
  const db = openWrite();
  if (!db) throw new ChatGptConnectionError("unavailable");
  const result = db
    .prepare(
      `UPDATE user_settings SET chatgpt_connection = ?, chatgpt_connection_version = ?, updated_at = ?
       WHERE user_id = ? AND chatgpt_connection = ?`,
    )
    .run(encrypt(JSON.stringify(next)), CURRENT_KEY_VERSION, new Date().toISOString(), userId, expectedCipher);
  return result.changes === 1;
}

// One refresh at a time per user in this process. OpenAI rotates refresh
// tokens, so two concurrent refreshes would invalidate each other.
const userLocks: Map<number, Promise<void>> =
  ((globalThis as { __coachChatGptLocks?: Map<number, Promise<void>> }).__coachChatGptLocks ??= new Map());

async function withUserLock<T>(userId: number, operation: () => Promise<T>): Promise<T> {
  const previous = userLocks.get(userId) ?? Promise.resolve();
  let release!: () => void;
  const current = new Promise<void>((resolve) => { release = resolve; });
  const tail = previous.then(() => current);
  userLocks.set(userId, tail);
  await previous;
  try {
    return await operation();
  } finally {
    release();
    if (userLocks.get(userId) === tail) userLocks.delete(userId);
  }
}

/**
 * The OpenAI host ID for this server. Reuses the operator's server-file host
 * ID when one exists, so every grant on this machine names the same host.
 */
export function serverHostId(): string {
  const file = process.env.COACH_CHATGPT_CREDENTIALS_FILE;
  if (file && isAbsolute(file)) {
    try {
      const existing = readProtectedJson(`${file}.host-id`, hostId);
      if (existing) return existing;
    } catch {
      // Fall through to the database-held host ID.
    }
  }
  const db = openWrite();
  if (!db) throw new ChatGptConnectionError("unavailable");
  db.prepare("INSERT OR IGNORE INTO app_settings (key, value) VALUES (?, ?)")
    .run(HOST_ID_SETTING, `urn:uuid:${randomUUID()}`);
  const row = db.prepare("SELECT value FROM app_settings WHERE key = ?").get(HOST_ID_SETTING) as
    | { value: string }
    | undefined;
  const parsed = hostId.safeParse(row?.value);
  if (!parsed.success) throw new ChatGptConnectionError("unavailable");
  return parsed.data;
}

/** Build the loopback redirect URI for a client-chosen port. */
export function loopbackRedirectUri(port: number): string {
  if (!Number.isInteger(port) || port < 1024 || port > 65535) {
    throw new ChatGptConnectionError("invalid_callback");
  }
  return `http://127.0.0.1:${port}${LOOPBACK_CALLBACK_PATH}`;
}

/**
 * Start a ChatGPT sign-in for this user. Reuses their existing ChatGPT client
 * registration so a reconnect keeps the same account; disconnecting first
 * allows a different ChatGPT account.
 */
export function startChatGptConnection(
  userId: number,
  redirectUri: string,
  consent = false,
): { authorizeUrl: string; redirectUri: string; expiresAt: number } {
  const registration = readConnection(userId)?.connection.registration;
  const attempt = beginAuthorization(redirectUri, serverHostId(), registration, consent);
  const pending: Pending = {
    url: attempt.url.href,
    state: attempt.state,
    nonce: attempt.nonce,
    verifier: attempt.verifier,
    redirectUri: attempt.redirectUri,
    ...(attempt.registration ? { registration: attempt.registration } : {}),
    ...(attempt.expectedClientId ? { expectedClientId: attempt.expectedClientId } : {}),
    expiresAt: Date.now() + PENDING_TTL_MS,
  };
  writeColumns(userId, { chatgpt_pending: encrypt(JSON.stringify(pending)) });
  return { authorizeUrl: attempt.url.href, redirectUri, expiresAt: pending.expiresAt };
}

/** Parse what the client returned: a full callback URL or a bare query string. */
export function callbackParams(input: string, redirectUri: string): URLSearchParams {
  const value = input.trim();
  if (!value || value.length > 8192) throw new ChatGptConnectionError("invalid_callback");
  if (/^https?:\/\//i.test(value)) {
    let url: URL;
    try {
      url = new URL(value);
    } catch {
      throw new ChatGptConnectionError("invalid_callback");
    }
    const expected = new URL(redirectUri);
    const loopbackHost = url.hostname === "127.0.0.1" || url.hostname === "localhost";
    if (!loopbackHost || url.port !== expected.port || url.pathname !== expected.pathname) {
      throw new ChatGptConnectionError("invalid_callback");
    }
    return url.searchParams;
  }
  return new URLSearchParams(value.startsWith("?") ? value.slice(1) : value);
}

export type FinishResult = "connected" | "plan_declined";

/**
 * Finish the pending sign-in with the callback the client captured. A wrong
 * paste keeps the attempt open; any exchange outcome ends it, because an
 * authorization code is single-use.
 */
export async function finishChatGptConnection(userId: number, callback: string): Promise<FinishResult> {
  const pending = readPending(userId);
  if (!pending || pending.expiresAt <= Date.now()) {
    if (pending) writeColumns(userId, { chatgpt_pending: null });
    throw new ChatGptConnectionError("no_pending");
  }
  const params = callbackParams(callback, pending.redirectUri);
  const attempt = {
    ...pending,
    url: new URL(pending.url),
    registration: pending.registration,
    expectedClientId: pending.expectedClientId,
  };
  let parsed: ReturnType<typeof readAuthorizationCallback>;
  try {
    parsed = readAuthorizationCallback(params, attempt);
  } catch (error) {
    // A mismatched state is most likely an old or mistyped paste; keep the
    // attempt so the person can paste the right address.
    if (error instanceof ChatGptOAuthError && error.reason === "invalid_callback") {
      throw new ChatGptConnectionError("invalid_callback");
    }
    writeColumns(userId, { chatgpt_pending: null });
    throw error;
  }
  writeColumns(userId, { chatgpt_pending: null });
  let exchanged: Awaited<ReturnType<typeof exchangeAuthorizationCode>>;
  try {
    exchanged = await exchangeAuthorizationCode(attempt, parsed);
  } catch (error) {
    // A reconnect must approve the same ChatGPT account it was registered to.
    if (attempt.registration && error instanceof ChatGptOAuthError && error.reason === "invalid_identity") {
      throw new ChatGptConnectionError("different_account");
    }
    throw error;
  }
  const { registration, grant } = exchanged;
  const connection: Connection = { registration, grant, connectedAt: Date.now() };
  writeColumns(userId, {
    chatgpt_connection: encrypt(JSON.stringify(connection)),
    chatgpt_connection_version: CURRENT_KEY_VERSION,
  });
  log.info({ user_id: userId, plan_scope: Boolean(grant) }, "ChatGPT connected from Coach");
  return grant ? "connected" : "plan_declined";
}

/** Remove this user's in-app ChatGPT connection and any pending sign-in. */
export function disconnectChatGpt(userId: number): void {
  const db = openWrite();
  if (!db) throw new ChatGptConnectionError("unavailable");
  db.prepare(
    `UPDATE user_settings SET chatgpt_connection = NULL, chatgpt_connection_version = NULL,
       chatgpt_pending = NULL, updated_at = ? WHERE user_id = ?`,
  ).run(new Date().toISOString(), userId);
}

export type AppConnectionStatus = "connected" | "reauthorization_required" | "none";

export function appConnectionStatus(userId: number): AppConnectionStatus {
  const stored = readConnection(userId);
  if (!stored) return "none";
  const { grant, grantRejected } = stored.connection;
  if (!grant || !hasPlanScope(grant.scopes)) return "reauthorization_required";
  return grantRejected ? "reauthorization_required" : "connected";
}

function needsRefresh(grant: ChatGptGrant): boolean {
  return grant.expiresAt <= Date.now() + 60_000;
}

/**
 * Access token from this user's in-app connection, or null when they have
 * none (the caller then tries the operator's server-file grant). Mirrors the
 * renewal and recovery rules of the server-file path.
 */
export async function appChatGptAccessToken(userId: number, rejectedAccessToken?: string): Promise<string | null> {
  const stored = readConnection(userId);
  if (!stored) return null;
  const { grant, grantRejected } = stored.connection;
  if (!grant || !hasPlanScope(grant.scopes)) throw new ChatGptConnectionError("reauthorization_required");
  if (!grantRejected && !needsRefresh(grant) && grant.accessToken !== rejectedAccessToken) return grant.accessToken;

  return withUserLock(userId, async () => {
    const current = readConnection(userId);
    if (!current) throw new ChatGptConnectionError("not_configured");
    let { connection } = current;
    let cipher = current.cipher;
    const currentGrant = connection.grant;
    if (!currentGrant || !hasPlanScope(currentGrant.scopes)) {
      throw new ChatGptConnectionError("reauthorization_required");
    }
    const recovering = connection.grantRejected === true || currentGrant.accessToken === rejectedAccessToken;
    if (!recovering && !needsRefresh(currentGrant)) return currentGrant.accessToken;
    if (recovering) {
      const now = Date.now();
      const retryAllowed = connection.recoveryAttemptedAt === undefined ||
        now - connection.recoveryAttemptedAt >= RECOVERY_BACKOFF_MS;
      if (retryAllowed || !connection.grantRejected) {
        const marked: Connection = {
          ...connection,
          grantRejected: true,
          recoveryAttemptedAt: retryAllowed ? now : connection.recoveryAttemptedAt,
        };
        if (!swapConnection(userId, cipher, marked)) throw new ChatGptConnectionError("unavailable");
        const reread = readConnection(userId);
        if (!reread) throw new ChatGptConnectionError("not_configured");
        connection = reread.connection;
        cipher = reread.cipher;
      }
      if (!retryAllowed) throw new ChatGptConnectionError("unavailable");
    }
    let replacement: ChatGptGrant;
    try {
      replacement = await refreshChatGptGrant(connection.registration, currentGrant);
    } catch (error) {
      if (error instanceof ChatGptOAuthError && error.reason === "invalid_grant") {
        swapConnection(userId, cipher, { ...connection, grant: null, grantRejected: undefined });
        throw new ChatGptConnectionError("reauthorization_required");
      }
      throw new ChatGptConnectionError("unavailable");
    }
    // Keep recoveryAttemptedAt: if the fresh token is rejected too, the
    // backoff still applies, as on the server-file path.
    const next: Connection = { ...connection, grant: replacement };
    delete next.grantRejected;
    if (!swapConnection(userId, cipher, next)) throw new ChatGptConnectionError("not_configured");
    if (!hasPlanScope(replacement.scopes)) throw new ChatGptConnectionError("reauthorization_required");
    return replacement.accessToken;
  });
}
