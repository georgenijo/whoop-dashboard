import { createHash } from "node:crypto";
import { BRIDGE_VERSION } from "./config.ts";

export type TokenCheck = "ok" | "unauthorized" | "unreachable";
export type FetchFn = typeof fetch;

const CACHE_TTL_MS = 60_000;

/**
 * Checks a lab session token against the lab server's MCP endpoint with a
 * stateless `initialize` call. Only an HTTP 401 means "token rejected"; any
 * other failure is "unreachable" so the bridge never makes the phone sign out
 * because the lab server is down.
 */
export class LabTokenValidator {
  private readonly url: string;
  private readonly fetchImpl: FetchFn;
  private readonly now: () => number;
  private readonly valid = new Map<string, number>();

  constructor(labServerUrl: string, fetchImpl: FetchFn = fetch, now: () => number = Date.now) {
    this.url = `${labServerUrl}/api/mcp`;
    this.fetchImpl = fetchImpl;
    this.now = now;
  }

  async check(token: string): Promise<TokenCheck> {
    const key = createHash("sha256").update(token).digest("hex");
    const expiresAt = this.valid.get(key);
    if (expiresAt !== undefined && expiresAt > this.now()) return "ok";
    this.valid.delete(key);

    let response: Response;
    try {
      response = await this.fetchImpl(this.url, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json, text/event-stream",
          Authorization: `Bearer ${token}`,
        },
        body: JSON.stringify({
          jsonrpc: "2.0",
          id: 1,
          method: "initialize",
          params: {
            protocolVersion: "2025-03-26",
            capabilities: {},
            clientInfo: { name: "coach-bridge", version: BRIDGE_VERSION },
          },
        }),
        signal: AbortSignal.timeout(10_000),
      });
    } catch {
      return "unreachable";
    }
    // Drain so the connection can be reused; the body is not needed.
    await response.body?.cancel().catch(() => undefined);
    if (response.status === 401) return "unauthorized";
    if (!response.ok) return "unreachable";

    if (this.valid.size > 200) {
      for (const [cached, until] of this.valid) if (until <= this.now()) this.valid.delete(cached);
    }
    this.valid.set(key, this.now() + CACHE_TTL_MS);
    return "ok";
  }
}
