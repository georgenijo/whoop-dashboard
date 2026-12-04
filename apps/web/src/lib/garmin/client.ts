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
const ACTIVITY_FILE_PATH = "/download-service/files/activity";
const VO2_MAX_PATH = "/metrics-service/metrics/maxmet/daily";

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

/** Upper bound on a downloaded original file (zip). A day-long activity is a
 *  few MB zipped; anything bigger is not something we want to store. */
const MAX_DOWNLOAD_BYTES = 30 * 1024 * 1024;

/**
 * Download an activity's original file (a zip holding `<id>_ACTIVITY.fit`).
 * Throws `GarminApiError` with the HTTP status on a non-2xx answer (404 = the
 * activity has no file, e.g. a manual entry) and on an empty or oversized body.
 */
export async function downloadActivityFile(
  accessToken: string,
  activityId: string,
  fetchImpl: typeof fetch = fetch,
): Promise<Buffer> {
  // The id lands in the URL path: accept digits only.
  if (!/^\d{1,20}$/.test(activityId)) {
    throw new GarminApiError("Garmin activity id is not numeric");
  }
  const res = await fetchImpl(
    `${GARMIN_API_BASE}${ACTIVITY_FILE_PATH}/${activityId}`,
    {
      headers: { Authorization: `Bearer ${accessToken}`, Accept: "*/*" },
      cache: "no-store",
      signal: AbortSignal.timeout(60_000),
    },
  );
  if (!res.ok) {
    throw new GarminApiError(`Garmin activity file failed (HTTP ${res.status})`, res.status);
  }
  const declared = Number(res.headers.get("content-length"));
  if (Number.isFinite(declared) && declared > MAX_DOWNLOAD_BYTES) {
    throw new GarminApiError("Garmin activity file is too large");
  }
  const body = Buffer.from(await res.arrayBuffer());
  if (body.length === 0) throw new GarminApiError("Garmin activity file was empty", 204);
  if (body.length > MAX_DOWNLOAD_BYTES) throw new GarminApiError("Garmin activity file is too large");
  return body;
}

/** One day's VO2 max estimate for one sport. */
export type GarminVo2MaxPoint = {
  /** YYYY-MM-DD (Garmin's calendar day for the estimate). */
  calendar_date: string;
  /** Lowercase Garmin sport, e.g. "running" or "cycling". */
  sport: string;
  /** ml/kg/min with one more decimal than the rounded value, when given. */
  value_precise: number | null;
  /** Garmin's rounded value. */
  value: number | null;
};

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

function vo2Entry(v: unknown, fallbackSport: string): GarminVo2MaxPoint | null {
  if (!v || typeof v !== "object") return null;
  const o = v as Record<string, unknown>;
  const date = o.calendarDate;
  if (typeof date !== "string" || !DATE_RE.test(date)) return null;
  const num = (x: unknown) => (typeof x === "number" && Number.isFinite(x) && x > 0 ? x : null);
  const precise = num(o.vo2MaxPreciseValue);
  const rounded = num(o.vo2MaxValue);
  if (precise == null && rounded == null) return null;
  const sport = typeof o.sport === "string" && o.sport.trim() ? o.sport.trim().toLowerCase() : fallbackSport;
  return { calendar_date: date, sport, value_precise: precise, value: rounded };
}

/** Parse the maxmet/daily response: `[{ generic: {...}|null, cycling: {...}|null }]`.
 *  Unknown shapes and entries without a date or value are skipped. */
export function parseVo2MaxResponse(body: unknown): GarminVo2MaxPoint[] {
  if (!Array.isArray(body)) return [];
  const out: GarminVo2MaxPoint[] = [];
  for (const item of body) {
    if (!item || typeof item !== "object") continue;
    const o = item as Record<string, unknown>;
    const g = vo2Entry(o.generic, "running");
    if (g) out.push(g);
    const c = vo2Entry(o.cycling, "cycling");
    if (c) out.push(c);
  }
  return out;
}

/** Longest window one maxmet request may span. The endpoint is range-limited;
 *  28 days is conservative, and callers chunk longer ranges. */
export const VO2_MAX_WINDOW_DAYS = 28;

/** Daily VO2 max estimates for `[from, to]` (inclusive YYYY-MM-DD, at most
 *  VO2_MAX_WINDOW_DAYS apart). Throws `GarminApiError` with the HTTP status on
 *  a non-2xx answer. */
export async function fetchVo2MaxWindow(
  accessToken: string,
  from: string,
  to: string,
  fetchImpl: typeof fetch = fetch,
): Promise<GarminVo2MaxPoint[]> {
  // Both dates land in the URL path: accept only the exact shape.
  if (!DATE_RE.test(from) || !DATE_RE.test(to)) {
    throw new GarminApiError("Garmin VO2 max dates must be YYYY-MM-DD");
  }
  const res = await fetchImpl(`${GARMIN_API_BASE}${VO2_MAX_PATH}/${from}/${to}`, {
    headers: { Authorization: `Bearer ${accessToken}`, Accept: "application/json" },
    cache: "no-store",
    signal: AbortSignal.timeout(30_000),
  });
  if (!res.ok) {
    throw new GarminApiError(`Garmin VO2 max failed (HTTP ${res.status})`, res.status);
  }
  return parseVo2MaxResponse((await res.json()) as unknown);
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
