import "server-only";

// Garmin Personal API client. Two facts that differ from a typical OAuth API:
//   - The token endpoint answers a bare `Authorization: ApiKey <key>` POST with
//     the access token as PLAIN TEXT (`content-type: text/plain`), not JSON.
//   - The token is a JWT valid for 24 hours and there is no refresh token: you
//     exchange the personal key again for a new one.
// The key and tokens are never logged or returned; errors carry only a status.

export const GARMIN_API_BASE = "https://personal.connectapi.garmin.com";
const TOKEN_PATH = "/personalapitoken-service/personal-api/personal-api-key/token";
const ACTIVITY_SEARCH_PATH = "/activitylist-service/activities/search/activities";

export class GarminApiError extends Error {
  readonly status: number | null;
  /** True when Garmin rejected the credential itself (401/403) — the user must
   *  paste a new key, retrying won't help. */
  readonly credentialRejected: boolean;
  constructor(message: string, status: number | null = null) {
    super(message);
    this.name = "GarminApiError";
    this.status = status;
    this.credentialRejected = status === 401 || status === 403;
  }
}

export type GarminToken = {
  accessToken: string;
  /** ISO expiry from the JWT `exp` claim, or null when it can't be read. */
  expiresAt: string | null;
};

/** `exp` (seconds since epoch) of a JWT as an ISO string, or null. Never throws
 *  and never validates the signature — it only reads the expiry for display and
 *  cache decisions. */
export function jwtExpiryIso(jwt: string): string | null {
  const parts = jwt.split(".");
  if (parts.length < 2) return null;
  try {
    const payload = JSON.parse(
      Buffer.from(parts[1].replace(/-/g, "+").replace(/_/g, "/"), "base64").toString("utf8"),
    ) as { exp?: unknown };
    if (typeof payload.exp !== "number" || !Number.isFinite(payload.exp)) return null;
    return new Date(payload.exp * 1000).toISOString();
  } catch {
    return null;
  }
}

/** Parse the token endpoint's plain-text body. Tolerates surrounding whitespace
 *  and quotes; rejects an empty body or an HTML/JSON error page. */
export function parseTokenResponse(body: string): GarminToken {
  const token = body.trim().replace(/^"+|"+$/g, "");
  if (!token || /\s/.test(token) || token.startsWith("{") || token.startsWith("<")) {
    throw new GarminApiError("Garmin token response was not a bearer token");
  }
  return { accessToken: token, expiresAt: jwtExpiryIso(token) };
}

/** Exchange the personal API key for a 24h bearer token. */
export async function exchangePersonalKey(
  apiKey: string,
  fetchImpl: typeof fetch = fetch,
): Promise<GarminToken> {
  const res = await fetchImpl(`${GARMIN_API_BASE}${TOKEN_PATH}`, {
    method: "POST",
    headers: { Authorization: `ApiKey ${apiKey}` },
    cache: "no-store",
    signal: AbortSignal.timeout(15_000),
  });
  if (!res.ok) {
    throw new GarminApiError(`Garmin token exchange failed (HTTP ${res.status})`, res.status);
  }
  return parseTokenResponse(await res.text());
}

/** One item of the activity-search response — only the fields we read. */
export type GarminActivitySummary = {
  activityId: number | string;
  activityName?: string | null;
  startTimeGMT: string;
  duration?: number | null;
  distance?: number | null;
  averageHR?: number | null;
  maxHR?: number | null;
  averageSpeed?: number | null;
  averageRunningCadenceInStepsPerMinute?: number | null;
  elevationGain?: number | null;
  calories?: number | null;
  hrTimeInZone_1?: number | null;
  hrTimeInZone_2?: number | null;
  hrTimeInZone_3?: number | null;
  hrTimeInZone_4?: number | null;
  hrTimeInZone_5?: number | null;
  activityType?: { typeKey?: string | null } | null;
  [key: string]: unknown;
};

export type ListActivitiesOptions = {
  /** Inclusive earliest start, YYYY-MM-DD (Garmin applies it to local start). */
  startDate?: string;
  pageSize?: number;
  /** Hard ceiling on pages so a bad response can never loop forever. */
  maxPages?: number;
};

/** Page through activities newest-first. */
export async function listActivities(
  accessToken: string,
  opts: ListActivitiesOptions = {},
  fetchImpl: typeof fetch = fetch,
): Promise<GarminActivitySummary[]> {
  const pageSize = opts.pageSize ?? 99;
  const maxPages = opts.maxPages ?? 20;
  const out: GarminActivitySummary[] = [];
  for (let page = 0; page < maxPages; page += 1) {
    const params = new URLSearchParams({
      start: String(page * pageSize),
      limit: String(pageSize),
      sortOrder: "desc",
    });
    if (opts.startDate) params.set("startDate", opts.startDate);
    const res = await fetchImpl(`${GARMIN_API_BASE}${ACTIVITY_SEARCH_PATH}?${params}`, {
      headers: { Authorization: `Bearer ${accessToken}`, Accept: "application/json" },
      cache: "no-store",
      signal: AbortSignal.timeout(30_000),
    });
    if (!res.ok) {
      throw new GarminApiError(`Garmin activity list failed (HTTP ${res.status})`, res.status);
    }
    const body = (await res.json()) as unknown;
    if (!Array.isArray(body)) {
      throw new GarminApiError("Garmin activity list was not an array");
    }
    out.push(...(body as GarminActivitySummary[]));
    if (body.length < pageSize) break;
  }
  return out;
}
