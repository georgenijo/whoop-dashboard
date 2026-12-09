import "server-only";
import {
  isSafeCursorParameterToken,
  type CursorModelOption,
  type CursorModelParameterDefinition,
  type CursorModelParameterSelection,
  type CursorModelVariant,
} from "./cursor-model-params";
import { cursorTransport } from "./cursor-transport";
import { cursorModelsFromAcp } from "./cursor-acp-models";
import { CursorAgentError } from "./cursor-errors";
import { recordKeyAccepted } from "./key-acceptance";
import type { CursorAcpRuntime } from "./cursor-acp-runtime";

export type { CursorModelOption } from "./cursor-model-params";

type CursorApiModel = {
  id?: unknown;
  displayName?: unknown;
  description?: unknown;
  parameters?: unknown;
  variants?: unknown;
};

export type CursorModelCatalogFailure = "invalid_key" | "unavailable";

export class CursorModelCatalogError extends Error {
  constructor(
    public readonly reason: CursorModelCatalogFailure,
    message: string,
  ) {
    super(message);
    this.name = "CursorModelCatalogError";
  }
}

function toOption(model: CursorApiModel): CursorModelOption | null {
  if (typeof model.id !== "string" || typeof model.displayName !== "string") {
    return null;
  }
  const id = model.id.trim();
  const displayName = model.displayName.trim();
  if (!id || id.startsWith("-") || !displayName) return null;
  return {
    id,
    display_name: displayName,
    description:
      typeof model.description === "string"
        ? model.description.trim() || null
        : null,
    parameters: toParameters(model.parameters),
    variants: toVariants(model.variants),
  };
}

function toParameterSelections(
  value: unknown,
): CursorModelParameterSelection[] {
  if (!Array.isArray(value)) return [];
  const selections: CursorModelParameterSelection[] = [];
  const seen = new Set<string>();
  for (const item of value) {
    if (!item || typeof item !== "object" || Array.isArray(item)) continue;
    const { id, value: rawValue } = item as { id?: unknown; value?: unknown };
    if (
      typeof id !== "string" ||
      typeof rawValue !== "string" ||
      !isSafeCursorParameterToken(id) ||
      !isSafeCursorParameterToken(rawValue) ||
      seen.has(id)
    ) {
      continue;
    }
    seen.add(id);
    selections.push({ id, value: rawValue });
  }
  return selections;
}

function toParameters(value: unknown): CursorModelParameterDefinition[] {
  if (!Array.isArray(value)) return [];
  const definitions: CursorModelParameterDefinition[] = [];
  const seen = new Set<string>();
  for (const item of value) {
    if (!item || typeof item !== "object" || Array.isArray(item)) continue;
    const { id, displayName, values } = item as {
      id?: unknown;
      displayName?: unknown;
      values?: unknown;
    };
    if (
      typeof id !== "string" ||
      !isSafeCursorParameterToken(id) ||
      seen.has(id) ||
      !Array.isArray(values)
    ) {
      continue;
    }
    const parameterValues = values.flatMap((rawValue) => {
      if (
        !rawValue ||
        typeof rawValue !== "object" ||
        Array.isArray(rawValue)
      ) {
        return [];
      }
      const { value: parameterValue, displayName: valueDisplayName } =
        rawValue as {
          value?: unknown;
          displayName?: unknown;
        };
      if (
        typeof parameterValue !== "string" ||
        !isSafeCursorParameterToken(parameterValue)
      ) {
        return [];
      }
      return [
        {
          value: parameterValue,
          display_name:
            typeof valueDisplayName === "string"
              ? valueDisplayName.trim() || null
              : null,
        },
      ];
    });
    if (parameterValues.length === 0) continue;
    seen.add(id);
    definitions.push({
      id,
      display_name:
        typeof displayName === "string" ? displayName.trim() || null : null,
      values: parameterValues,
    });
  }
  return definitions;
}

function toVariants(value: unknown): CursorModelVariant[] {
  if (!Array.isArray(value)) return [];
  return value.flatMap((item) => {
    if (!item || typeof item !== "object" || Array.isArray(item)) return [];
    const { params, displayName, description, isDefault } = item as {
      params?: unknown;
      displayName?: unknown;
      description?: unknown;
      isDefault?: unknown;
    };
    if (typeof displayName !== "string" || !displayName.trim()) return [];
    return [
      {
        params: toParameterSelections(params),
        display_name: displayName.trim(),
        description:
          typeof description === "string" ? description.trim() || null : null,
        is_default: isDefault === true,
      },
    ];
  });
}

/**
 * Fetch the live account-scoped model catalog. This mirrors the official
 * Cursor SDK's `Cursor.models.list()` call (`GET /v1/models`) without taking
 * its Node 22-only runtime dependency; production currently runs Node 20.
 * Never cache this response across users or key origins.
 */
async function listCursorModelsForKeyLegacy(
  apiKey: string,
): Promise<CursorModelOption[]> {
  const startedAt = Date.now();
  let response: Response;
  try {
    const baseUrl =
      process.env.CURSOR_BACKEND_URL?.replace(/\/+$/, "") ||
      "https://api.cursor.com";
    response = await fetch(`${baseUrl}/v1/models`, {
      headers: {
        Accept: "application/json",
        Authorization: `Bearer ${apiKey}`,
      },
      signal: AbortSignal.timeout(10_000),
    });
  } catch {
    throw new CursorModelCatalogError(
      "unavailable",
      "Cursor model discovery is unavailable",
    );
  }

  if (response.status === 401 || response.status === 403) {
    throw new CursorModelCatalogError(
      "invalid_key",
      "Cursor rejected the API key",
    );
  }
  if (!response.ok) {
    throw new CursorModelCatalogError(
      "unavailable",
      "Cursor model discovery is unavailable",
    );
  }

  let models: CursorApiModel[];
  try {
    const body = (await response.json()) as { items?: unknown };
    if (!Array.isArray(body.items)) throw new Error("Invalid model catalog");
    models = body.items as CursorApiModel[];
  } catch {
    throw new CursorModelCatalogError(
      "unavailable",
      "Cursor model discovery is unavailable",
    );
  }

  const seen = new Set<string>();
  const options: CursorModelOption[] = [];
  for (const model of models) {
    const option = toOption(model);
    if (!option || seen.has(option.id)) continue;
    seen.add(option.id);
    options.push(option);
  }
  recordKeyAccepted("cursor", apiKey, startedAt);
  return options;
}

const ACP_CATALOG_TTL_MS = 10 * 60_000;
const MAX_ACP_CATALOG_ENTRIES = 64;
type AcpCatalogEntry = {
  expiresAt: number;
  models: Promise<CursorModelOption[]>;
};
const acpCatalogCache = new Map<string, AcpCatalogEntry>();
// One background refresh per catalog identity, so requests that arrive after
// the freshness window share one cursor-agent instead of each starting one.
const acpCatalogRefreshing = new Set<string>();

function rememberAcpCatalog(cacheKey: string, entry: AcpCatalogEntry): void {
  if (!acpCatalogCache.has(cacheKey)) {
    while (acpCatalogCache.size >= MAX_ACP_CATALOG_ENTRIES) {
      acpCatalogCache.delete(acpCatalogCache.keys().next().value!);
    }
  }
  acpCatalogCache.set(cacheKey, entry);
}

function probeAcpCatalog(
  apiKey: string,
  userId: number,
  credentialFingerprint: string,
  promptFingerprint: string,
): Promise<CursorModelOption[]> {
  return (async () => {
    const { CursorAcpRuntime } = await import("./cursor-acp-runtime");
    let runtime: CursorAcpRuntime | null = null;
    const startedAt = Date.now();
    try {
      runtime = await CursorAcpRuntime.start({
        userId,
        key: apiKey,
        keyOrigin: "env",
        credentialFingerprint,
        promptFingerprint,
        withMcp: false,
      });
      const response = await runtime.listAvailableModels();
      if (!response || !Array.isArray(response.models)) {
        throw new Error("Cursor ACP returned an invalid model catalog");
      }
      const models = cursorModelsFromAcp(response);
      recordKeyAccepted("cursor", apiKey, startedAt);
      return models;
    } catch (error) {
      if (error instanceof CursorAgentError && error.reason === "auth") {
        throw new CursorModelCatalogError("invalid_key", error.message);
      }
      throw new CursorModelCatalogError(
        "unavailable",
        error instanceof Error
          ? error.message
          : "Cursor ACP model discovery failed",
      );
    } finally {
      await runtime?.dispose();
    }
  })();
}

/**
 * Starting cursor-agent to list models takes seconds, and the Coach model
 * picker asks on every open. Entries stay fresh for ten minutes; after that
 * the previous catalog is served at once while one background refresh runs.
 * Concurrent requests share the in-flight probe. A failed probe is never
 * retained, and a refresh that finds the key rejected drops the entry so the
 * next request reports it. `fresh` skips a stale entry (key validation).
 */
async function listCursorModelsForKeyAcp(
  apiKey: string,
  userId: number,
  fresh: boolean,
): Promise<CursorModelOption[]> {
  const { cursorCredentialFingerprint, cursorPromptFingerprint } =
    await import("./cursor-acp-registry");
  const credentialFingerprint = cursorCredentialFingerprint(apiKey);
  const cacheKey = [
    String(userId),
    credentialFingerprint,
    process.env.COACH_CURSOR_AGENT_BIN || "cursor-agent",
    process.env.CURSOR_BACKEND_URL ?? "",
  ].join(":");
  const probe = () =>
    probeAcpCatalog(
      apiKey,
      userId,
      credentialFingerprint,
      cursorPromptFingerprint("catalog-probe"),
    );

  const existing = acpCatalogCache.get(cacheKey);
  if (existing && existing.expiresAt > Date.now()) return existing.models;
  if (existing && !fresh) {
    if (!acpCatalogRefreshing.has(cacheKey)) {
      acpCatalogRefreshing.add(cacheKey);
      const refreshed = probe();
      refreshed
        .then(() => {
          if (acpCatalogCache.get(cacheKey) === existing) {
            rememberAcpCatalog(cacheKey, {
              expiresAt: Date.now() + ACP_CATALOG_TTL_MS,
              models: refreshed,
            });
          }
        })
        .catch((error) => {
          // Keep serving the previous catalog unless the key itself failed.
          if (
            error instanceof CursorModelCatalogError &&
            error.reason === "invalid_key" &&
            acpCatalogCache.get(cacheKey) === existing
          ) {
            acpCatalogCache.delete(cacheKey);
          }
        })
        .finally(() => acpCatalogRefreshing.delete(cacheKey));
    }
    return existing.models;
  }

  const models = probe();
  const entry: AcpCatalogEntry = {
    expiresAt: Date.now() + ACP_CATALOG_TTL_MS,
    models,
  };
  rememberAcpCatalog(cacheKey, entry);
  void models.catch(() => {
    if (acpCatalogCache.get(cacheKey) === entry) acpCatalogCache.delete(cacheKey);
  });
  return models;
}

/**
 * Plain HTTPS catalog lookup (`GET /v1/models`) regardless of the configured
 * Cursor transport. Used by the shared-key health probe (#525): it validates
 * the credential without spawning a cursor-agent process or spending a turn.
 */
export function listCursorModelsViaHttp(
  apiKey: string,
): Promise<CursorModelOption[]> {
  return listCursorModelsForKeyLegacy(apiKey);
}

export async function listCursorModelsForKey(
  apiKey: string,
  userId = 1,
  options: { fresh?: boolean } = {},
): Promise<CursorModelOption[]> {
  return cursorTransport() === "acp"
    ? listCursorModelsForKeyAcp(apiKey, userId, options.fresh === true)
    : listCursorModelsForKeyLegacy(apiKey);
}
