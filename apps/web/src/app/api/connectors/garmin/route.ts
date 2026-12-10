import { NextResponse } from "next/server";
import { requireAuth } from "@/lib/auth";
import { getSyncLogs } from "@/lib/db";
import { getIntegration } from "@/lib/db/integrations";
import { GarminApiError } from "@/lib/garmin/client";
import { GARMIN_PROVIDER, removeGarminKey, runGarminSync, saveGarminKey } from "@/lib/garmin/sync";
import { isGarminEnabled } from "@/lib/garmin-flag";

export const dynamic = "force-dynamic";

export type GarminConnectorStatus = "connected" | "needs_reconnect" | "disconnected";

type ConnectorResponse = {
  provider: "garmin";
  status: GarminConnectorStatus;
  last_sync_at: string | null;
  last_sync_error: string | null;
};

// A personal API key is a short opaque string. Bound the length and reject
// whitespace so a stray paste can't be forwarded to Garmin as a header value.
const MAX_KEY_LENGTH = 512;

function notFound() {
  return new NextResponse(null, { status: 404 });
}

function statusFor(userId: number): ConnectorResponse {
  const integration = getIntegration(userId, GARMIN_PROVIDER);
  const status: GarminConnectorStatus = !integration
    ? "disconnected"
    : integration.needs_reauth
      ? "needs_reconnect"
      : "connected";
  const garminLogs = integration
    ? getSyncLogs(userId, 200).filter((l) => l.source === GARMIN_PROVIDER)
    : [];
  const latest = garminLogs[0];
  const lastOk = garminLogs.find((l) => l.status === "ok");
  return {
    provider: "garmin",
    status,
    last_sync_at: lastOk?.started_at ?? null,
    last_sync_error: latest && latest.status === "error" ? latest.error_message : null,
  };
}

/** GET /api/connectors/garmin — Settings card status. 404 when GARMIN is off,
 *  before auth. Never returns the key. */
export async function GET(req: Request) {
  if (!isGarminEnabled()) return notFound();
  const auth = await requireAuth(req);
  return NextResponse.json(statusFor(auth.user.id));
}

/**
 * POST /api/connectors/garmin — body `{ "api_key": "…" }` validates the key
 * with a token exchange, stores it encrypted, then runs the first sync (the
 * ~90-day backfill). Body `{ "sync": true }` re-runs a sync for an already
 * connected user. The key is never logged or echoed.
 */
export async function POST(req: Request) {
  if (!isGarminEnabled()) return notFound();
  const auth = await requireAuth(req);
  const userId = auth.user.id;

  let body: { api_key?: unknown; sync?: unknown };
  try {
    body = (await req.json()) as typeof body;
  } catch {
    return NextResponse.json({ error: "invalid_json" }, { status: 400 });
  }

  if (typeof body.api_key === "string") {
    const key = body.api_key.trim();
    if (!key || key.length > MAX_KEY_LENGTH || /\s/.test(key)) {
      return NextResponse.json({ error: "invalid_key" }, { status: 400 });
    }
    try {
      await saveGarminKey(userId, key);
    } catch (err) {
      if (err instanceof GarminApiError && err.credentialRejected) {
        return NextResponse.json({ error: "key_rejected" }, { status: 400 });
      }
      return NextResponse.json({ error: "garmin_unreachable" }, { status: 502 });
    }
  } else if (body.sync !== true) {
    return NextResponse.json({ error: "api_key_or_sync_required" }, { status: 400 });
  }

  const sync = await runGarminSync({ userId });
  return NextResponse.json({
    ...statusFor(userId),
    sync: {
      success: sync.success,
      skipped: sync.skipped ?? null,
      fetched: sync.fetched,
      linked: sync.linked,
      created: sync.created,
      hk_merged: sync.hk_merged,
      daily_synced: sync.daily_synced,
      backfill: sync.backfill,
      error: sync.error ?? null,
    },
  });
}

/** DELETE /api/connectors/garmin — forget the key. Already-merged activities
 *  and their Garmin-corrected sport/distance stay; nothing new is pulled. */
export async function DELETE(req: Request) {
  if (!isGarminEnabled()) return notFound();
  const auth = await requireAuth(req);
  const removed = removeGarminKey(auth.user.id);
  return NextResponse.json({ ok: true, removed });
}
