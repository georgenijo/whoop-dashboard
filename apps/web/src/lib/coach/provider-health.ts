/**
 * Whether a provider can answer right now, from its model catalog and the
 * latest turn that used it, in the app's words (`CoachProviderHealth` in
 * apps/ios/Sources/CoachModelSelection.swift). The model menu says it.
 */
import type { ModelProviderName } from "./model-logo";

export type ProviderHealth =
  | "ready"
  /** The plan or credits ran out on the latest turn. */
  | "outOfUsage"
  /** The provider rejected the key (catalog check or the latest turn). */
  | "keyRejected"
  | "reauthorizationRequired"
  | "notConfigured"
  /** The catalog couldn't be reached; the key may still be fine. */
  | "unavailable";

export type CatalogStatus = "loading" | "ready" | "not_configured" | "invalid_key" | "unavailable";

export type ChatGPTCatalogStatus =
  | "loading"
  | "ready"
  | "not_configured"
  | "reauthorization_required"
  | "unavailable"
  | "unknown";

/** Why the latest turn on a provider failed, when the person must act. */
export type ProviderTurnFailure = { reason: "quota" | "invalid_key"; at?: string } | null;

/** Null while the catalog is still being fetched. */
export function providerHealth(status: CatalogStatus, failure: ProviderTurnFailure): ProviderHealth | null {
  if (status === "loading") return null;
  if (status === "invalid_key" || (status === "ready" && failure?.reason === "invalid_key")) return "keyRejected";
  if (status === "not_configured") return "notConfigured";
  // Usage is known only from a turn; the catalog still lists models.
  if (failure?.reason === "quota") return "outOfUsage";
  if (status === "unavailable") return "unavailable";
  return "ready";
}

export function chatGPTHealth(status: ChatGPTCatalogStatus): ProviderHealth | null {
  switch (status) {
    case "loading": return null;
    case "ready": return "ready";
    case "not_configured": return "notConfigured";
    case "reauthorization_required": return "reauthorizationRequired";
    case "unavailable":
    case "unknown": return "unavailable";
  }
}

/** Two or three words: "Working", "Key rejected". */
export const HEALTH_TITLE: Record<ProviderHealth, string> = {
  ready: "Working",
  outOfUsage: "Out of usage",
  keyRejected: "Key rejected",
  reauthorizationRequired: "Reconnect",
  notConfigured: "Not set up",
  unavailable: "Can’t reach",
};

/** One sentence on what it means and what fixes it. */
export function healthDetail(health: ProviderHealth, provider: ModelProviderName): string {
  switch (health) {
    case "ready":
      return provider === "ChatGPT" ? "Uses your ChatGPT plan" : `${provider} models are available.`;
    case "outOfUsage":
      return provider === "Cursor"
        ? "Your Cursor plan is out of usage. Pick another model, or add a key with usage left."
        : "Anthropic credits ran out. Top up the account, or add another key.";
    case "keyRejected":
      return `${provider} rejected the key. Update it to use ${provider} models.`;
    case "reauthorizationRequired":
      return `Reconnect ${provider} in Settings to use your plan in Coach.`;
    case "notConfigured":
      if (provider === "ChatGPT") return "ChatGPT isn’t connected.";
      return `Add ${provider === "Anthropic" ? "an" : "a"} ${provider} API key to use its models.`;
    case "unavailable":
      return provider === "ChatGPT"
        ? "ChatGPT models are temporarily unavailable."
        : `Couldn’t reach ${provider} to list models. Your key may still work.`;
  }
}

/** The fix, as a link's words; null when there is nothing to do but wait. */
export function healthAction(health: ProviderHealth, provider: ModelProviderName): string | null {
  if (provider === "ChatGPT") {
    switch (health) {
      case "notConfigured": return "Connect ChatGPT";
      case "reauthorizationRequired":
      case "keyRejected": return "Reconnect ChatGPT";
      default: return null;
    }
  }
  switch (health) {
    case "keyRejected": return "Update key";
    case "notConfigured": return "Add key";
    case "outOfUsage": return "Change key";
    default: return null;
  }
}

/** A problem worth a badge on the composer's model mark. */
export function healthIsProblem(health: ProviderHealth | null): boolean {
  return health === "outOfUsage" || health === "keyRejected" ||
    health === "notConfigured" || health === "reauthorizationRequired";
}

/** Read a catalog response's `recent_failure`, ignoring anything unexpected. */
export function parseTurnFailure(value: unknown): ProviderTurnFailure {
  if (!value || typeof value !== "object") return null;
  const reason = (value as { reason?: unknown }).reason;
  if (reason !== "quota" && reason !== "invalid_key") return null;
  const at = (value as { at?: unknown }).at;
  return typeof at === "string" ? { reason, at } : { reason };
}
