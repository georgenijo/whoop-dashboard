import { after } from "next/server";
import { requireAuth } from "@/lib/auth";
import { addSyncLog, getLastSuccessfulSyncAt } from "@/lib/db";
import { getPrimaryDevice } from "@/lib/db/daily-source";
import { getIntegrationStatus } from "@/lib/db/integrations";
import { getLastSuccessfulGarminSyncAt } from "@/lib/db/logs";
import { runGarminSync } from "@/lib/garmin/sync";
import { runWhoopSync, SYNC_COOLDOWN_MS } from "@/lib/sync";
import { PARTIAL_ERROR_FALLBACK } from "@/lib/sync-meta";

export const dynamic = "force-dynamic";

const SYNC_TIMEOUT_MS = 120_000;

/**
 * Sync now for an account with no Whoop connection. Running the Whoop sync
 * for it can only fail on the missing token, show a failure the user can't
 * fix, and log an error for a device the account doesn't use.
 *
 * Garmin is the one source the server pulls, so when it is connected it runs
 * here, inline, and its result is the answer. Apple Health is pushed by the
 * phone itself (on launch and through HealthKit background delivery), so
 * with nothing to pull the answer is an up-to-date skip: every shipped iOS
 * build shows `skipped` as "already up to date", and `message` says why.
 */
async function syncWithoutWhoop(userId: number): Promise<Response> {
  // Same per-user cadence as the Whoop path, against this account's own
  // Garmin pulls (Sync now, Coach and the keepalive tick all log them).
  const lastOk = getLastSuccessfulGarminSyncAt(userId);
  if (lastOk && Date.now() - lastOk.getTime() < SYNC_COOLDOWN_MS) {
    return Response.json({
      ok: true,
      skipped: true,
      reason: "recent_sync",
      lastSyncAt: lastOk.toISOString(),
    });
  }

  // Never throws; writes its own sync_logs row (source "garmin") when it
  // runs, and none when Garmin isn't connected.
  const garmin = await runGarminSync({ userId });
  if (garmin.skipped === "not_connected") {
    return Response.json({
      ok: true,
      skipped: true,
      reason: "nothing_to_pull",
      lastSyncAt: new Date().toISOString(),
      message:
        getPrimaryDevice(userId) === "apple_health"
          ? "Apple Health syncs from your iPhone."
          : "Connect Whoop or Garmin to sync here.",
    });
  }
  if (garmin.skipped === "needs_reauth") {
    return Response.json(
      { ok: false, reason: "garmin_needs_reauth", error: "Garmin needs to be reconnected" },
      { status: 409 },
    );
  }
  if (!garmin.success) {
    return Response.json(
      {
        ok: false,
        error: `garmin: ${garmin.error ?? "sync failed"}`.slice(0, 800),
        durationMs: garmin.duration_ms,
      },
      { status: 500 },
    );
  }
  return Response.json({
    ok: true,
    durationMs: garmin.duration_ms,
    recovery: 0,
    sleep: 0,
    workouts: garmin.fetched,
  });
}

export async function POST(req: Request) {
  const { user } = await requireAuth(req);

  // Keyed on the connection row, not the main device: a Whoop account whose
  // grant has lapsed keeps its row (flagged needs_reauth) and takes the Whoop
  // path below, so it is still told to reconnect.
  if (!getIntegrationStatus(user.id, "whoop").exists) {
    return syncWithoutWhoop(user.id);
  }

  const startedAt = new Date().toISOString();
  const t0 = Date.now();

  // No sync_logs row on skip — keeps history clean.
  // Best-effort gate, not a lock — ok for manual button cadence.
  // Per-user (issue #494): another tenant's recent sync must not suppress
  // this one, and its timestamp must not be disclosed here.
  const lastOk = getLastSuccessfulSyncAt(user.id);
  if (lastOk && Date.now() - lastOk.getTime() < SYNC_COOLDOWN_MS) {
    return Response.json({
      ok: true,
      skipped: true,
      reason: "recent_sync",
      lastSyncAt: lastOk.toISOString(),
    });
  }

  // 120s timeout matches the previous Python subprocess SIGTERM ceiling.
  const timeoutCtrl = new AbortController();
  const timer = setTimeout(() => timeoutCtrl.abort(), SYNC_TIMEOUT_MS);

  // Honor the request's own AbortSignal (if any) alongside our timeout.
  const composite = new AbortController();
  const onUpstreamAbort = () => composite.abort(timeoutCtrl.signal.reason);
  const onRequestAbort = () => composite.abort(req.signal.reason);
  if (timeoutCtrl.signal.aborted) onUpstreamAbort();
  else timeoutCtrl.signal.addEventListener("abort", onUpstreamAbort, { once: true });
  if (req.signal.aborted) onRequestAbort();
  else req.signal.addEventListener("abort", onRequestAbort, { once: true });

  let result;
  try {
    result = await runWhoopSync({ userId: user.id, signal: composite.signal });
  } finally {
    clearTimeout(timer);
  }

  const durationMs = Date.now() - t0;

  // Runs after the response is sent (so it can never delay or fail the Whoop
  // result) and after the Whoop rows are committed (so the overlap match sees
  // this run's workouts). runGarminSync never throws.
  {
    const userId = user.id;
    after(async () => {
      await runGarminSync({ userId });
    });
  }

  if (result.success) {
    addSyncLog({
      user_id: user.id,
      started_at: startedAt,
      duration_ms: durationMs,
      status: "ok",
      // Match Python sync_logs semantics — total records returned by the API.
      // Per-endpoint inserted counts are in `details.rows_inserted`.
      recovery_count: result.fetched_counts.recovery,
      sleep_count: result.fetched_counts.sleep,
      workouts_count: result.fetched_counts.workouts,
      error_message: result.partial
        ? (result.error ?? PARTIAL_ERROR_FALLBACK).slice(0, 800)
        : null,
      source: "manual",
      details: JSON.stringify({
        ...result.details,
        rows_inserted: result.rows_inserted,
        fetched_counts: result.fetched_counts,
        latest_recovery_date: result.latest_recovery_date,
        latest_sleep_date: result.latest_sleep_date,
        latest_strain_date: result.latest_strain_date,
      }),
      partial: result.partial === true,
    });
    return Response.json({
      ok: true,
      durationMs,
      recovery: result.fetched_counts.recovery,
      sleep: result.fetched_counts.sleep,
      workouts: result.fetched_counts.workouts,
    });
  }

  const errorMsg = (result.error ?? "sync failed").slice(0, 800);
  addSyncLog({
    user_id: user.id,
    started_at: startedAt,
    duration_ms: durationMs,
    status: "error",
    recovery_count: result.fetched_counts.recovery,
    sleep_count: result.fetched_counts.sleep,
    workouts_count: result.fetched_counts.workouts,
    error_message: errorMsg,
    source: "manual",
    details: JSON.stringify({
      ...result.details,
      rows_inserted: result.rows_inserted,
      fetched_counts: result.fetched_counts,
    }),
    partial: false,
  });
  return Response.json({ ok: false, error: errorMsg, durationMs }, { status: 500 });
}
