import { NextResponse } from "next/server";
import { GarminConnectError, type GarminConnectErrorCode } from "@/lib/garmin/connect-web";

// Shared JSON shapes for the Garmin Connect routes. Nothing here ever carries a
// password, token or Garmin response body.

const HTTP_STATUS: Record<GarminConnectErrorCode, number> = {
  not_connected: 409,
  needs_reconnect: 409,
  invalid_credentials: 400,
  account_locked: 403,
  rate_limited: 429,
  blocked: 502,
  mfa_invalid: 400,
  mfa_expired: 410,
  unreachable: 502,
  rejected: 502,
  no_device: 409,
  invalid_response: 502,
};

export function noStore(): HeadersInit {
  return { "Cache-Control": "no-store" };
}

export function connectErrorResponse(err: unknown): NextResponse {
  if (err instanceof GarminConnectError) {
    const headers: Record<string, string> = { "Cache-Control": "no-store" };
    if (err.retryAfterS) headers["Retry-After"] = String(err.retryAfterS);
    return NextResponse.json(
      {
        error: err.code,
        message: err.message,
        ...(err.retryAfterS ? { retry_after_s: err.retryAfterS } : {}),
      },
      { status: HTTP_STATUS[err.code], headers },
    );
  }
  return NextResponse.json(
    { error: "unexpected", message: "Something went wrong signing in to Garmin Connect." },
    { status: 500, headers: noStore() },
  );
}
