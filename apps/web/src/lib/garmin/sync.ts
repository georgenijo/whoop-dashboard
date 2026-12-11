import "server-only";
import { getUserSettings } from "@/lib/db";
import { openWrite } from "@/lib/db/connection";
import {
  deleteIntegration,
  getIntegration,
  setIntegrationNeedsReauth,
  upsertIntegration,
} from "@/lib/db/integrations";
import { addSyncLog } from "@/lib/db/logs";
import { forModule } from "@/lib/logger";
import {
  parseDate,
  reconcileHealthKitDuplicate,
  recomputeDailySummary,
} from "@/lib/whoop/upsert";
import {
  downloadActivityFile,
  exchangePersonalKey,
  fetchVo2MaxWindow,
  GarminApiError,
  listActivities,
  VO2_MAX_WINDOW_DAYS,
  type GarminToken,
} from "./client";
import { syncGarminDaily, clearGarminDailyState } from "./daily-sync";
import { refreshGarminDailySummaries } from "./daily-store";
import { parseFitActivity } from "./fit";
import { normalizeGarminActivity } from "./match";
import {
  latestVo2MaxDate,
  placeGarminActivity,
  upsertGarminActivityRow,
  upsertVo2Max,
} from "./store";
import {
  countActivitiesNeedingStreams,
  getStoredActivityFile,
  listActivitiesNeedingStreams,
  saveActivityFile,
  saveParsedStreams,
  saveStreamsFailure,
} from "./streams-store";
import { unpackActivityFile } from "./zip";

const log = forModule("garmin-sync");

export const GARMIN_PROVIDER = "garmin";
/** Original files fetched/derived per sync run. The rest wait for later runs,
 *  so the 30-minute keepalive tick (and a 90-day first backfill) stays fast. */
export const GARMIN_MAX_FILES_PER_RUN = 10;
/** Wall-clock budget for the file phase of one run. */
const FILE_PHASE_BUDGET_MS = 90_000;
/** First run (nothing stored yet) pulls this far back. */
export const GARMIN_BACKFILL_DAYS = 90;
/** Later runs re-read this window; activities are edited/renamed after upload. */
export const GARMIN_INCREMENTAL_DAYS = 14;

// 24h bearer tokens, memory-only, per user. Never persisted or logged.
const tokenCache = new Map<number, GarminToken>();
const TOKEN_EXPIRY_BUFFER_MS = 5 * 60_000;

/** VO2 max: the first sync of a user with nothing stored pulls this far back
 *  (13 whole 28-day windows, about a year). */
export const GARMIN_VO2_BACKFILL_DAYS = 364;
/** Later syncs re-read this window (the estimate is revised after new runs). */
export const GARMIN_VO2_INCREMENTAL_DAYS = 28;
/** A user with no VO2 max at all (no qualifying runs, or no Garmin support)
 *  would otherwise re-run the ~13-request backfill on every 30-minute tick;
 *  retry the long backfill at most this often per process. */
const VO2_BACKFILL_RETRY_MS = 24 * 3_600_000;
const vo2BackfillAttempt = new Map<number, number>();

/** Test hook. */
export function clearGarminTokenCache(): void {
  tokenCache.clear();
  vo2BackfillAttempt.clear();
  clearGarminDailyState();
}

async function getBearer(
  userId: number,
  apiKey: string,
  fetchImpl: typeof fetch,
): Promise<string> {
  const cached = tokenCache.get(userId);
  if (cached) {
    const exp = cached.expiresAt ? Date.parse(cached.expiresAt) : NaN;
    if (Number.isFinite(exp) && exp - TOKEN_EXPIRY_BUFFER_MS > Date.now()) {
      return cached.accessToken;
    }
  }
  const fresh = await exchangePersonalKey(apiKey, fetchImpl);
  tokenCache.set(userId, fresh);
  return fresh.accessToken;
}

/**
 * Validate and store a pasted personal API key for `userId`. Throws
 * `GarminApiError` (without echoing the key) when Garmin rejects it. The key is
 * kept encrypted in `integrations` (same vault as Whoop). The provider exposes
 * no key expiry, so `expires_at` records when the token we just verified
 * expires; connection state is driven by `needs_reauth`, not this value.
 */
export async function saveGarminKey(
  userId: number,
  apiKey: string,
  fetchImpl: typeof fetch = fetch,
): Promise<void> {
  const token = await exchangePersonalKey(apiKey.trim(), fetchImpl);
  upsertIntegration({
    user_id: userId,
    provider: GARMIN_PROVIDER,
    access_token: apiKey.trim(),
    // The column is NOT NULL and Garmin has no refresh token; the key itself is
    // the long-lived secret and lives in access_token.
    refresh_token: "none",
    expires_at: token.expiresAt ?? new Date(Date.now() + 24 * 3_600_000).toISOString(),
    scope: "activities",
    token_type: "personal_api_key",
  });
  tokenCache.set(userId, token);
}

export function removeGarminKey(userId: number): number {
  tokenCache.delete(userId);
  return deleteIntegration(userId, GARMIN_PROVIDER);
}

export type GarminSyncResult = {
  success: boolean;
  /** Set when nothing was attempted. */
  skipped?: "not_connected" | "needs_reauth";
  error?: string;
  fetched: number;
  linked: number;
  created: number;
  refreshed: number;
  /** HealthKit duplicates folded into a Whoop row as a result of this run. */
  hk_merged: number;
  /** Original files derived into streams this run (downloaded or re-derived). */
  files_synced: number;
  /** Files that failed this run (transient errors retry next run). */
  files_failed: number;
  /** Activities still waiting for their file after this run. */
  files_pending: number;
  /** VO2 max day-rows written this run (new or refreshed). */
  vo2_synced: number;
  /** Garmin daily-wellness days (sleep, HRV, resting HR) written this run. */
  daily_synced: number;
  backfill: boolean;
  duration_ms: number;
};

function emptyResult(extra: Partial<GarminSyncResult> = {}): GarminSyncResult {
  return {
    success: false,
    fetched: 0,
    linked: 0,
    created: 0,
    refreshed: 0,
    hk_merged: 0,
    files_synced: 0,
    files_failed: 0,
    files_pending: 0,
    vo2_synced: 0,
    daily_synced: 0,
    backfill: false,
    duration_ms: 0,
    ...extra,
  };
}

export type FileSyncOutcome = { synced: number; failed: number; pending: number };

/**
 * Fetch and derive the original file of up to `limit` activities that lack
 * streams (new ones, and existing ones from before this feature — that is the
 * backfill), newest first. Never throws: a file failure is counted, a missing
 * file (404) or an undecodable one leaves a tombstone so it is not retried every
 * tick, and a rejected credential or rate limit ends the phase quietly.
 */
export async function syncActivityFiles(opts: {
  userId: number;
  accessToken: string;
  fetchImpl: typeof fetch;
  limit?: number;
  budgetMs?: number;
}): Promise<FileSyncOutcome> {
  const { userId, accessToken, fetchImpl } = opts;
  const limit = opts.limit ?? GARMIN_MAX_FILES_PER_RUN;
  const deadline = Date.now() + (opts.budgetMs ?? FILE_PHASE_BUDGET_MS);
  const out: FileSyncOutcome = { synced: 0, failed: 0, pending: 0 };

  const withDb = <T>(fn: (db: NonNullable<ReturnType<typeof openWrite>>) => T): T => {
    const db = openWrite();
    if (!db) throw new Error("DB unavailable");
    try {
      return fn(db);
    } finally {
      db.close();
    }
  };

  try {
    const ids = withDb((db) => listActivitiesNeedingStreams(db, userId, limit));
    for (const activityId of ids) {
      if (Date.now() >= deadline) break;
      // Only a decode failure is permanent; a network/DB error is transient.
      let decoding = false;
      try {
        let bytes = withDb((db) => getStoredActivityFile(db, userId, activityId))?.bytes;
        if (!bytes) {
          bytes = await downloadActivityFile(accessToken, activityId, fetchImpl);
          decoding = true;
          const unpacked = unpackActivityFile(bytes);
          decoding = false;
          const toSave = bytes;
          withDb((db) => saveActivityFile(db, userId, activityId, unpacked.format, toSave));
        }
        decoding = true;
        const parsed = parseFitActivity(unpackActivityFile(bytes).fit);
        decoding = false;
        withDb((db) => saveParsedStreams(db, userId, activityId, parsed));
        out.synced += 1;
      } catch (err) {
        const status = err instanceof GarminApiError ? err.status : null;
        if (status === 401 || status === 403 || status === 429) break; // credential/rate limit: stop, retry next run
        out.failed += 1;
        // Messages carry no payload bytes and no coordinates.
        const message = (err instanceof Error ? err.message : String(err)).slice(0, 200);
        try {
          if (status === 404 || status === 204 || status === 410) {
            withDb((db) => saveStreamsFailure(db, userId, activityId, "no_file", message));
          } else if (decoding) {
            // Downloaded but unusable (corrupt zip / FIT): the original is kept
            // when it unpacked; only the tombstone stops the retry loop.
            withDb((db) => saveStreamsFailure(db, userId, activityId, "parse_error", message));
          }
        } catch {
          // Tombstone is best-effort; the next run simply retries.
        }
        log.warn({ user_id: userId, activity_id: activityId, err: message }, "garmin file failed");
      }
    }
    out.pending = withDb((db) => countActivitiesNeedingStreams(db, userId));
  } catch (err) {
    log.error(
      { user_id: userId, err: (err instanceof Error ? err.message : String(err)).slice(0, 200) },
      "garmin file phase failed",
    );
  }
  return out;
}

/**
 * Pull Garmin's daily VO2 max estimates into `garmin_vo2max`. The endpoint is
 * range-limited, so the window is cut into <= VO2_MAX_WINDOW_DAYS chunks,
 * newest first (recent data lands even if an older chunk fails). The first run
 * for a user with nothing stored backfills a year; later runs re-read the recent
 * window. Never throws: a rejected credential or rate limit ends the phase
 * quietly, any other failure is logged by status and retried next tick.
 */
export async function syncVo2Max(opts: {
  userId: number;
  accessToken: string;
  fetchImpl: typeof fetch;
  now?: Date;
}): Promise<{ synced: number; backfill: boolean }> {
  const { userId, accessToken, fetchImpl } = opts;
  const now = opts.now ?? new Date();
  const today = isoDateDaysAgo(0, now);
  let synced = 0;
  let backfill = false;
  try {
    const db = openWrite();
    if (!db) throw new Error("DB unavailable");
    let hasData: boolean;
    try {
      hasData = latestVo2MaxDate(db, userId) != null;
    } finally {
      db.close();
    }
    const lastAttempt = vo2BackfillAttempt.get(userId) ?? 0;
    backfill = !hasData && now.getTime() - lastAttempt >= VO2_BACKFILL_RETRY_MS;
    if (backfill) vo2BackfillAttempt.set(userId, now.getTime());
    const from = isoDateDaysAgo(
      (backfill ? GARMIN_VO2_BACKFILL_DAYS : GARMIN_VO2_INCREMENTAL_DAYS) - 1,
      now,
    );

    for (let end = today; end >= from; end = shiftIsoDate(end, -VO2_MAX_WINDOW_DAYS)) {
      const windowStart = shiftIsoDate(end, -(VO2_MAX_WINDOW_DAYS - 1));
      const start = windowStart < from ? from : windowStart;
      const points = await fetchVo2MaxWindow(accessToken, start, end, fetchImpl);
      if (points.length > 0) {
        const wdb = openWrite();
        if (!wdb) throw new Error("DB unavailable");
        try {
          synced += upsertVo2Max(wdb, userId, points);
        } finally {
          wdb.close();
        }
      }
    }
  } catch (err) {
    const status = err instanceof GarminApiError ? err.status : null;
    if (status !== 401 && status !== 403 && status !== 429) {
      log.warn(
        { user_id: userId, status, err: (err instanceof Error ? err.message : String(err)).slice(0, 200) },
        "garmin vo2max failed",
      );
    }
  }
  return { synced, backfill };
}

function isoDateDaysAgo(days: number, now = new Date()): string {
  return new Date(now.getTime() - days * 86_400_000).toISOString().slice(0, 10);
}

/** `YYYY-MM-DD` shifted by whole days (UTC calendar arithmetic, no DST). */
function shiftIsoDate(date: string, days: number): string {
  return new Date(Date.parse(`${date}T00:00:00Z`) + days * 86_400_000).toISOString().slice(0, 10);
}

/**
 * Pull Garmin activities and merge them into the dashboard:
 *   - overlap a Whoop/HealthKit workout  -> Garmin's sport + distance win,
 *     Whoop keeps strain / kJ / zones; the run metrics live in
 *     `garmin_activities`;
 *   - no overlap                         -> a Garmin-only workout row.
 * Never throws: failures return `success: false` (and write an error
 * `sync_logs` row) so a caller can run it after the Whoop sync without risk.
 */
export async function runGarminSync(opts: {
  userId: number;
  fetchImpl?: typeof fetch;
  now?: Date;
}): Promise<GarminSyncResult> {
  const t0 = Date.now();
  const startedAt = new Date(t0).toISOString();
  const fetchImpl = opts.fetchImpl ?? fetch;
  const { userId } = opts;

  try {
    const integration = getIntegration(userId, GARMIN_PROVIDER);
    if (!integration) return emptyResult({ skipped: "not_connected" });
    if (integration.needs_reauth) return emptyResult({ skipped: "needs_reauth" });

    const db0 = openWrite();
    if (!db0) throw new Error("DB unavailable");
    let stored = 0;
    try {
      stored = (
        db0
          .prepare("SELECT COUNT(*) AS c FROM garmin_activities WHERE user_id = ?")
          .get(userId) as { c: number }
      ).c;
    } finally {
      db0.close();
    }
    const backfill = stored === 0;

    let accessToken: string;
    try {
      accessToken = await getBearer(userId, integration.access_token, fetchImpl);
    } catch (err) {
      if (err instanceof GarminApiError && err.credentialRejected) {
        setIntegrationNeedsReauth(userId, GARMIN_PROVIDER, true);
      }
      throw err;
    }

    const activities = await listActivities(
      accessToken,
      {
        startDate: isoDateDaysAgo(
          backfill ? GARMIN_BACKFILL_DAYS : GARMIN_INCREMENTAL_DAYS,
          opts.now,
        ),
      },
      fetchImpl,
    );

    const tz = getUserSettings(userId)?.tz ?? "UTC";
    const result = emptyResult({ fetched: activities.length, backfill });
    const touchedDates = new Set<string>();

    const db = openWrite();
    if (!db) throw new Error("DB unavailable");
    try {
      db.transaction(() => {
        for (const raw of activities) {
          const act = normalizeGarminActivity(raw);
          if (!act) continue;
          upsertGarminActivityRow(db, userId, act, raw);
          const placed = placeGarminActivity(db, userId, act, tz, parseDate);
          result[placed.action] += 1;
          for (const d of placed.dates) touchedDates.add(d);

          // A real (Whoop) row now carries this activity: fold a HealthKit
          // duplicate of the same session into it, so the run counts once.
          if (!placed.workoutId.startsWith("garmin:")) {
            const w = db
              .prepare(
                `SELECT sport, json_extract(raw, '$.start') AS start_utc
                 FROM workouts WHERE id = ? AND user_id = ?`,
              )
              .get(placed.workoutId, userId) as
              | { sport: string | null; start_utc: string | null }
              | undefined;
            if (w?.start_utc) {
              const merged = reconcileHealthKitDuplicate(
                db,
                placed.workoutId,
                w.start_utc,
                w.sport,
                userId,
              );
              result.hk_merged += merged.length;
              for (const d of merged) touchedDates.add(d);
            }
          }
        }
      })();
    } finally {
      db.close();
    }

    // Created / removed rows change a day's workout count.
    for (const date of touchedDates) recomputeDailySummary(date, userId);

    // Daily wellness (sleep, overnight HRV, resting HR, Body Battery) into the
    // garmin_* daily tables, for everyone with a Garmin key so that choosing
    // Garmin as the main device shows history at once. After the activities so
    // each day's workout count and strain include this run's. Never fails the sync.
    const daily = await syncGarminDaily({ userId, accessToken, fetchImpl, now: opts.now });
    result.daily_synced = daily.days;
    // A workout on a day older than the daily window still changes that day's
    // strain and the scores after it.
    const scores = openWrite();
    if (scores) {
      try {
        refreshGarminDailySummaries(scores, touchedDates, userId);
      } finally {
        scores.close();
      }
    }

    // VO2 max history. Cheap (one request when nothing is new), and like the
    // file phase it can never fail the sync.
    const vo2 = await syncVo2Max({ userId, accessToken, fetchImpl, now: opts.now });
    result.vo2_synced = vo2.synced;

    // Original files (HR / pace / route / laps). Bounded per run; a failure here
    // never fails the sync — the activities above are already stored.
    const files = await syncActivityFiles({ userId, accessToken, fetchImpl });
    result.files_synced = files.synced;
    result.files_failed = files.failed;
    result.files_pending = files.pending;

    result.success = true;
    result.duration_ms = Date.now() - t0;
    addSyncLog({
      user_id: userId,
      started_at: startedAt,
      duration_ms: result.duration_ms,
      status: "ok",
      // NULL recovery/sleep counts keep this row out of the Whoop sync
      // cooldown and staleness checks (both require all three counts).
      recovery_count: null,
      sleep_count: null,
      workouts_count: result.fetched,
      error_message: null,
      source: "garmin",
      details: JSON.stringify({
        provider: "garmin",
        backfill,
        fetched: result.fetched,
        linked: result.linked,
        created: result.created,
        refreshed: result.refreshed,
        hk_merged: result.hk_merged,
        files_synced: result.files_synced,
        files_failed: result.files_failed,
        files_pending: result.files_pending,
        vo2_synced: result.vo2_synced,
        daily_synced: result.daily_synced,
      }),
      partial: false,
    });
    return result;
  } catch (err) {
    const message = (err instanceof Error ? err.message : String(err)).slice(0, 400);
    log.error({ user_id: userId, err: message }, "garmin sync failed");
    const duration_ms = Date.now() - t0;
    try {
      addSyncLog({
        user_id: userId,
        started_at: startedAt,
        duration_ms,
        status: "error",
        recovery_count: null,
        sleep_count: null,
        workouts_count: null,
        error_message: message,
        source: "garmin",
        details: JSON.stringify({ provider: "garmin" }),
        partial: false,
      });
    } catch {
      // Logging must not turn a handled failure into a throw.
    }
    return emptyResult({ error: message, duration_ms });
  }
}
