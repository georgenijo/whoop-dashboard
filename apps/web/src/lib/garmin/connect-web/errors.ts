// Errors of the Garmin Connect adapter. Messages are safe to show to the user
// and to the Coach: they never carry a password, a token or a response body.

export type GarminConnectErrorCode =
  /** No Garmin Connect connection stored for this user. */
  | "not_connected"
  /** Garmin rejected the stored tokens (revoked, password changed): reconnect. */
  | "needs_reconnect"
  | "invalid_credentials"
  | "account_locked"
  /** Garmin (or its edge) answered 429, or our own lockout guard is holding. */
  | "rate_limited"
  /** The sign-in page refused a non-browser client (403 / captcha). */
  | "blocked"
  | "mfa_invalid"
  | "mfa_expired"
  /** Network failure, timeout or a 5xx from Garmin. */
  | "unreachable"
  /** Garmin answered 4xx to a workout/device request (our payload or its API changed). */
  | "rejected"
  /** The account has no Garmin device to send to. */
  | "no_device"
  /** Garmin answered 2xx with something we cannot read. */
  | "invalid_response";

export class GarminConnectError extends Error {
  readonly code: GarminConnectErrorCode;
  readonly status: number | null;
  /** Seconds the caller should wait before trying again, when known. */
  readonly retryAfterS: number | null;

  constructor(
    code: GarminConnectErrorCode,
    message: string,
    opts: { status?: number | null; retryAfterS?: number | null } = {},
  ) {
    super(message);
    this.name = "GarminConnectError";
    this.code = code;
    this.status = opts.status ?? null;
    this.retryAfterS = opts.retryAfterS ?? null;
  }
}
