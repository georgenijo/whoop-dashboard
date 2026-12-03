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
import { isGarminEnabled } from "@/lib/garmin-flag";
import { forModule } from "@/lib/logger";
import {
  parseDate,
  reconcileHealthKitDuplicate,
  recomputeDailySummary,
} from "@/lib/whoop/upsert";
import {
  exchangePersonalKey,
  GarminApiError,
  listActivities,
  type GarminToken,
} from "./client";
import { normalizeGarminActivity } from "./match";
import { placeGarminActivity, upsertGarminActivityRow } from "./store";

const log = forModule("garmin-sync");

export const GARMIN_PROVIDER = "garmin";
/** First run (nothing stored yet) pulls this far back. */
export const GARMIN_BACKFILL_DAYS = 90;
/** Later runs re-read this window; activities are edited/renamed after upload. */
export const GARMIN_INCREMENTAL_DAYS = 14;

// 24h bearer tokens, memory-only, per user. Never persisted or logged.
const tokenCache = new Map<number, GarminToken>();
const TOKEN_EXPIRY_BUFFER_MS = 5 * 60_000;

/** Test hook. */
export function clearGarminTokenCache(): void {
  tokenCache.clear();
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
  skipped?: "disabled" | "not_connected" | "needs_reauth";
  error?: string;
  fetched: number;
  linked: number;
  created: number;
  refreshed: number;
  /** HealthKit duplicates folded into a Whoop row as a result of this run. */
  hk_merged: number;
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
    backfill: false,
    duration_ms: 0,
    ...extra,
  };
}

function isoDateDaysAgo(days: number, now = new Date()): string {
  return new Date(now.getTime() - days * 86_400_000).toISOString().slice(0, 10);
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
  if (!isGarminEnabled()) return emptyResult({ skipped: "disabled" });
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
