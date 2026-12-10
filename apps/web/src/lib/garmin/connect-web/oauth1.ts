import "server-only";
import { createHmac, randomBytes } from "node:crypto";

// Minimal OAuth 1.0a (HMAC-SHA1) request signing, enough for Garmin's
// `oauth-service` endpoints. A dependency would add nothing here: the whole
// algorithm is RFC 5849 section 3.4, about forty lines.

export type OAuth1Consumer = { key: string; secret: string };
export type OAuth1Token = { token: string; secret: string };

/** RFC 3986 percent-encoding (stricter than encodeURIComponent). */
export function percentEncode(value: string): string {
  return encodeURIComponent(value).replace(
    /[!'()*]/g,
    (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`,
  );
}

export type SignOptions = {
  method: string;
  /** Full URL; query parameters are signed, the fragment is ignored. */
  url: string;
  /** Form-encoded body parameters; they take part in the signature. */
  bodyParams?: Record<string, string>;
  consumer: OAuth1Consumer;
  token?: OAuth1Token | null;
  /** Test hooks; random and current time otherwise. */
  nonce?: string;
  timestamp?: number;
};

/** The `Authorization` header value for one request. */
export function oauth1Header(opts: SignOptions): string {
  const u = new URL(opts.url);
  const oauth: Record<string, string> = {
    oauth_consumer_key: opts.consumer.key,
    oauth_nonce: opts.nonce ?? randomBytes(16).toString("hex"),
    oauth_signature_method: "HMAC-SHA1",
    oauth_timestamp: String(opts.timestamp ?? Math.floor(Date.now() / 1000)),
    oauth_version: "1.0",
  };
  if (opts.token) oauth.oauth_token = opts.token.token;

  const pairs: [string, string][] = [];
  for (const [k, v] of u.searchParams) pairs.push([percentEncode(k), percentEncode(v)]);
  for (const [k, v] of Object.entries(opts.bodyParams ?? {})) {
    pairs.push([percentEncode(k), percentEncode(v)]);
  }
  for (const [k, v] of Object.entries(oauth)) pairs.push([percentEncode(k), percentEncode(v)]);
  pairs.sort((a, b) => (a[0] === b[0] ? (a[1] < b[1] ? -1 : 1) : a[0] < b[0] ? -1 : 1));
  const paramString = pairs.map(([k, v]) => `${k}=${v}`).join("&");

  const baseUrl = `${u.protocol}//${u.host}${u.pathname}`;
  const base = [opts.method.toUpperCase(), percentEncode(baseUrl), percentEncode(paramString)].join("&");
  const signingKey = `${percentEncode(opts.consumer.secret)}&${percentEncode(opts.token?.secret ?? "")}`;
  const signature = createHmac("sha1", signingKey).update(base).digest("base64");

  const header = { ...oauth, oauth_signature: signature };
  return (
    "OAuth " +
    Object.entries(header)
      .map(([k, v]) => `${percentEncode(k)}="${percentEncode(v)}"`)
      .join(", ")
  );
}
