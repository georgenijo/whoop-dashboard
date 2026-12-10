import "server-only";
import { GarminConnectError } from "./errors";
import { CONNECT_API_BASE, exchangeOAuth2, getOAuthConsumer } from "./sso";
import { loadConnectTokens, markNeedsReconnect, saveConnectTokens, type GarminConnectTokens } from "./tokens";

// Authenticated calls to connectapi.garmin.com (the host the Garmin Connect
// apps use). The OAuth2 bearer lasts hours; when it is stale or Garmin answers
// 401 we mint a new one from the stored OAuth1 grant (no password). If that is
// refused the connection is marked `needs_reauth` and the user is asked to
// reconnect.
//
// UNOFFICIAL and not verified live: see sso.ts. Endpoint paths are constants
// so a change on Garmin's side is a one-line fix.

export const API_USER_AGENT = "GCM-iOS-5.7.2.1";
const TIMEOUT_MS = 25_000;
const EXPIRY_SKEW_MS = 2 * 60_000;

export const PATHS = {
  workout: "/workout-service/workout",
  schedule: "/workout-service/schedule",
  primaryDevice: "/web-gateway/device-info/primary-training-device",
  devices: "/device-service/deviceregistration/devices",
  deviceMessages: "/device-service/devicemessage/messages",
} as const;

type Ctx = { fetchImpl: typeof fetch; now: () => number };

function ctxOf(fetchImpl?: typeof fetch, now?: () => number): Ctx {
  return { fetchImpl: fetchImpl ?? fetch, now: now ?? Date.now };
}

/** A bearer that is valid now, refreshing through OAuth1 when needed. */
async function bearer(userId: number, c: Ctx, forceRefresh = false): Promise<string> {
  const tokens = loadConnectTokens(userId);
  const exp = Date.parse(tokens.oauth2.expires_at);
  if (!forceRefresh && Number.isFinite(exp) && exp - EXPIRY_SKEW_MS > c.now()) {
    return tokens.oauth2.access_token;
  }
  try {
    const consumer = await getOAuthConsumer(c.fetchImpl);
    const oauth2 = await exchangeOAuth2(tokens.oauth1, consumer, c.fetchImpl, c.now);
    const next: GarminConnectTokens = { oauth1: tokens.oauth1, oauth2 };
    saveConnectTokens(userId, next);
    return oauth2.access_token;
  } catch (err) {
    if (err instanceof GarminConnectError && err.code === "needs_reconnect") markNeedsReconnect(userId);
    throw err;
  }
}

function statusError(res: Response, what: string): GarminConnectError {
  if (res.status === 401 || res.status === 403) {
    return new GarminConnectError("needs_reconnect", `Garmin refused the saved connection while ${what}.`, {
      status: res.status,
    });
  }
  if (res.status === 429) {
    const retry = Number(res.headers.get("retry-after"));
    return new GarminConnectError("rate_limited", `Garmin is rate-limiting requests while ${what}. Try again later.`, {
      status: 429,
      retryAfterS: Number.isFinite(retry) && retry > 0 ? retry : 600,
    });
  }
  if (res.status >= 500) {
    return new GarminConnectError("unreachable", `Garmin is not answering right now (${what}).`, { status: res.status });
  }
  return new GarminConnectError("rejected", `Garmin rejected the request while ${what} (HTTP ${res.status}).`, {
    status: res.status,
  });
}

/**
 * JSON call. `okStatuses` lets a caller treat e.g. 404 on delete as success.
 * Returns the parsed body (or null for an empty one).
 */
export async function connectApi(
  userId: number,
  path: string,
  init: { method: "GET" | "POST" | "DELETE"; json?: unknown; what: string; okStatuses?: number[] },
  opts: { fetchImpl?: typeof fetch; now?: () => number } = {},
): Promise<unknown> {
  const c = ctxOf(opts.fetchImpl, opts.now);
  let refreshed = false;
  for (;;) {
    const token = await bearer(userId, c, refreshed);
    let res: Response;
    try {
      res = await c.fetchImpl(`${CONNECT_API_BASE}${path}`, {
        method: init.method,
        headers: {
          Authorization: `Bearer ${token}`,
          "User-Agent": API_USER_AGENT,
          Accept: "application/json",
          NK: "NT",
          ...(init.json !== undefined ? { "Content-Type": "application/json" } : {}),
        },
        body: init.json !== undefined ? JSON.stringify(init.json) : undefined,
        cache: "no-store",
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
    } catch {
      throw new GarminConnectError("unreachable", `Couldn't reach Garmin while ${init.what}.`);
    }
    if (res.status === 401 && !refreshed) {
      refreshed = true;
      continue;
    }
    if (init.okStatuses?.includes(res.status)) return null;
    if (!res.ok) {
      const err = statusError(res, init.what);
      if (err.code === "needs_reconnect") markNeedsReconnect(userId);
      throw err;
    }
    const text = await res.text();
    if (!text) return null;
    try {
      return JSON.parse(text) as unknown;
    } catch {
      return null;
    }
  }
}

function idString(v: unknown): string | null {
  if (typeof v === "number" && Number.isFinite(v)) return String(Math.trunc(v));
  if (typeof v === "string" && /^\d{1,20}$/.test(v)) return v;
  return null;
}

/** Garmin ids go into URL paths: digits only. */
export function assertNumericId(id: string, what: string): string {
  if (!/^\d{1,20}$/.test(id)) throw new GarminConnectError("invalid_response", `Garmin ${what} id is not numeric.`);
  return id;
}

export async function apiCreateWorkout(
  userId: number,
  payload: Record<string, unknown>,
  opts: { fetchImpl?: typeof fetch; now?: () => number } = {},
): Promise<string> {
  const body = (await connectApi(userId, PATHS.workout, { method: "POST", json: payload, what: "creating the workout" }, opts)) as
    | { workoutId?: unknown }
    | null;
  const id = idString(body?.workoutId);
  if (!id) throw new GarminConnectError("invalid_response", "Garmin created the workout but sent no id.");
  return id;
}

export async function apiScheduleWorkout(
  userId: number,
  workoutId: string,
  date: string,
  opts: { fetchImpl?: typeof fetch; now?: () => number } = {},
): Promise<string> {
  const body = (await connectApi(
    userId,
    `${PATHS.schedule}/${assertNumericId(workoutId, "workout")}`,
    { method: "POST", json: { date }, what: "scheduling the workout" },
    opts,
  )) as { workoutScheduleId?: unknown } | null;
  const id = idString(body?.workoutScheduleId);
  if (!id) throw new GarminConnectError("invalid_response", "Garmin scheduled the workout but sent no schedule id.");
  return id;
}

export async function apiUnschedule(
  userId: number,
  scheduleId: string,
  opts: { fetchImpl?: typeof fetch; now?: () => number } = {},
): Promise<void> {
  await connectApi(
    userId,
    `${PATHS.schedule}/${assertNumericId(scheduleId, "schedule")}`,
    { method: "DELETE", what: "removing the calendar entry", okStatuses: [404, 410] },
    opts,
  );
}

export async function apiDeleteWorkout(
  userId: number,
  workoutId: string,
  opts: { fetchImpl?: typeof fetch; now?: () => number } = {},
): Promise<void> {
  await connectApi(
    userId,
    `${PATHS.workout}/${assertNumericId(workoutId, "workout")}`,
    { method: "DELETE", what: "deleting the workout", okStatuses: [404, 410] },
    opts,
  );
}

/** The user's primary training device id, from the primary-device endpoint, else the first registered device. */
export async function apiPrimaryDeviceId(
  userId: number,
  opts: { fetchImpl?: typeof fetch; now?: () => number } = {},
): Promise<string> {
  try {
    const primary = (await connectApi(userId, PATHS.primaryDevice, { method: "GET", what: "finding your watch" }, opts)) as {
      PrimaryTrainingDevice?: { deviceId?: unknown };
    } | null;
    const id = idString(primary?.PrimaryTrainingDevice?.deviceId);
    if (id) return id;
  } catch (err) {
    // A dead connection or rate limit is not a reason to guess another route.
    if (err instanceof GarminConnectError && ["needs_reconnect", "rate_limited", "not_connected"].includes(err.code)) throw err;
  }
  const devices = (await connectApi(userId, PATHS.devices, { method: "GET", what: "listing your devices" }, opts)) as unknown;
  if (Array.isArray(devices)) {
    for (const d of devices) {
      const id = idString((d as { deviceId?: unknown } | null)?.deviceId);
      if (id) return id;
    }
  }
  throw new GarminConnectError("no_device", "No Garmin watch is registered to this Garmin Connect account.");
}

/** "Send to Device": queue the workout file for the device's next sync. */
export async function apiSendToDevice(
  userId: number,
  workoutId: string,
  name: string,
  deviceId: string,
  opts: { fetchImpl?: typeof fetch; now?: () => number } = {},
): Promise<void> {
  const wid = assertNumericId(workoutId, "workout");
  await connectApi(
    userId,
    PATHS.deviceMessages,
    {
      method: "POST",
      what: "sending the workout to your watch",
      json: [
        {
          deviceId: Number(assertNumericId(deviceId, "device")),
          messageUrl: `workout-service/workout/FIT/${wid}`,
          messageType: "workouts",
          messageName: name,
          groupName: null,
          priority: 1,
          fileType: "FIT",
          metaDataId: Number(wid),
        },
      ],
    },
    opts,
  );
}
