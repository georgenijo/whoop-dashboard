import "server-only";
import {
  deleteIntegration,
  getIntegration,
  getIntegrationStatus,
  setIntegrationNeedsReauth,
  upsertIntegration,
} from "@/lib/db/integrations";
import { GarminConnectError } from "./errors";

// Per-user Garmin Connect tokens, stored encrypted in `integrations` with the
// same vault as every other provider key. The Garmin PASSWORD is never part of
// this: it is used once to sign in (see sso.ts) and dropped.
//
// Column use (the vault encrypts `access_token` and `refresh_token`):
//   access_token  - the OAuth2 bearer used on connectapi.garmin.com
//   refresh_token - JSON { oauth1_token, oauth1_secret, mfa_token?, oauth2_refresh? }
//                   The OAuth1 pair is what mints a new OAuth2 token, so it is
//                   the long-lived secret (about a year); OAuth2 lasts hours.
//   expires_at    - the OAuth2 expiry
//   raw           - always NULL (it is stored unencrypted)

export const GARMIN_CONNECT_PROVIDER = "garmin_connect";

export type GarminConnectTokens = {
  oauth1: { token: string; secret: string; mfa_token?: string };
  oauth2: { access_token: string; refresh_token?: string; expires_at: string };
};

type RefreshBlob = {
  oauth1_token: string;
  oauth1_secret: string;
  mfa_token?: string;
  oauth2_refresh?: string;
};

export function saveConnectTokens(userId: number, tokens: GarminConnectTokens): void {
  const blob: RefreshBlob = {
    oauth1_token: tokens.oauth1.token,
    oauth1_secret: tokens.oauth1.secret,
    ...(tokens.oauth1.mfa_token ? { mfa_token: tokens.oauth1.mfa_token } : {}),
    ...(tokens.oauth2.refresh_token ? { oauth2_refresh: tokens.oauth2.refresh_token } : {}),
  };
  upsertIntegration({
    user_id: userId,
    provider: GARMIN_CONNECT_PROVIDER,
    access_token: tokens.oauth2.access_token,
    refresh_token: JSON.stringify(blob),
    expires_at: tokens.oauth2.expires_at,
    scope: "workouts",
    token_type: "garmin_connect_oauth",
    raw: null,
  });
}

export type ConnectState = "connected" | "needs_reconnect" | "disconnected";

export function getConnectState(userId: number): ConnectState {
  const s = getIntegrationStatus(userId, GARMIN_CONNECT_PROVIDER);
  if (!s.exists) return "disconnected";
  return s.needs_reauth ? "needs_reconnect" : "connected";
}

/** Tokens of a connected user. Throws `not_connected` / `needs_reconnect`. */
export function loadConnectTokens(userId: number): GarminConnectTokens {
  const row = getIntegration(userId, GARMIN_CONNECT_PROVIDER);
  if (!row) {
    throw new GarminConnectError(
      "not_connected",
      "Garmin Connect is not connected. Connect it in Settings.",
    );
  }
  if (row.needs_reauth) {
    throw new GarminConnectError(
      "needs_reconnect",
      "Garmin Connect needs to be reconnected in Settings.",
    );
  }
  let blob: RefreshBlob;
  try {
    blob = JSON.parse(row.refresh_token) as RefreshBlob;
  } catch {
    blob = { oauth1_token: "", oauth1_secret: "" };
  }
  if (!blob.oauth1_token || !blob.oauth1_secret) {
    // An unreadable blob can only be fixed by signing in again.
    setIntegrationNeedsReauth(userId, GARMIN_CONNECT_PROVIDER, true);
    throw new GarminConnectError(
      "needs_reconnect",
      "Garmin Connect needs to be reconnected in Settings.",
    );
  }
  return {
    oauth1: {
      token: blob.oauth1_token,
      secret: blob.oauth1_secret,
      ...(blob.mfa_token ? { mfa_token: blob.mfa_token } : {}),
    },
    oauth2: {
      access_token: row.access_token,
      ...(blob.oauth2_refresh ? { refresh_token: blob.oauth2_refresh } : {}),
      expires_at: row.expires_at,
    },
  };
}

/** The credential-health state: the stored tokens are known dead. */
export function markNeedsReconnect(userId: number): void {
  setIntegrationNeedsReauth(userId, GARMIN_CONNECT_PROVIDER, true);
}

export function removeConnectTokens(userId: number): number {
  return deleteIntegration(userId, GARMIN_CONNECT_PROVIDER);
}
