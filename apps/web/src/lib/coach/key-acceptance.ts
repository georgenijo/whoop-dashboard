import { createHash } from "node:crypto";
import type { ProviderTurnFailure } from "@/lib/db";

type Provider = "anthropic" | "cursor";

// When a live call last proved each credential works, keyed by a hash of the
// key (never the key). In-process only: after a restart the first catalog
// probe records it again.
const acceptedAt = new Map<string, number>();
const MAX_ENTRIES = 128;

function identity(provider: Provider, key: string): string {
  return `${provider}:${createHash("sha256").update(key).digest("hex")}`;
}

/**
 * Record that `provider` accepted `key` on a call that started at `startedAt`.
 * Pass the start time, not the finish: the call proves the key worked from
 * that moment on.
 */
export function recordKeyAccepted(provider: Provider, key: string, startedAt: number): void {
  const id = identity(provider, key);
  if (!acceptedAt.has(id)) {
    while (acceptedAt.size >= MAX_ENTRIES) acceptedAt.delete(acceptedAt.keys().next().value!);
  }
  acceptedAt.set(id, Math.max(acceptedAt.get(id) ?? 0, startedAt));
}

/**
 * The latest turn failure, unless it said the key was rejected and the same
 * key has since been accepted. A rejected key used to stay flagged until the
 * next turn on that provider, which could be days. Quota failures stand: the
 * catalog still loads when an account is out of credits or usage.
 */
export function currentTurnFailure(
  failure: ProviderTurnFailure | null,
  provider: Provider,
  key: string,
): ProviderTurnFailure | null {
  if (failure?.reason !== "invalid_key") return failure;
  const accepted = acceptedAt.get(identity(provider, key));
  const failedAt = Date.parse(failure.at);
  return accepted !== undefined && Number.isFinite(failedAt) && accepted > failedAt ? null : failure;
}

/** Tests only. */
export function resetKeyAcceptance(): void {
  acceptedAt.clear();
}
