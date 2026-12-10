import { getUserSettings, upsertUserSettings } from "@/lib/db";
import {
  MAX_SYSTEM_PROMPT_LENGTH,
  normalizeCustomInstructions,
} from "@/lib/coach/prompts";
import { isDistanceUnit, resolveDistanceUnit } from "@/lib/coach/distance-unit";
import { requireAuth } from "@/lib/auth";
import {
  CursorModelCatalogError,
  listCursorModelsForKey,
} from "@/lib/coach/cursor-models";
import { resolveCursorKey } from "@/lib/coach/cursor-key";
import { resolveApiKeyForUser } from "@/lib/coach/api-key";
import { sharedAnthropicKey, sharedCursorKey } from "@/lib/coach/shared-keys";
import { AnthropicModelCatalogError, listAnthropicModelsForKey } from "@/lib/coach/anthropic-models";
import { ChatGptAuthError } from "@/lib/coach/chatgpt-auth";
import { ChatGptRequestError, listChatGptModels } from "@/lib/coach/chatgpt-client";
import { classifyChatError } from "@/lib/coach/error-mapping";
import type { CursorModelParameterSelection } from "@/lib/coach/cursor-model-params";
import {
  anthropicProviderEnabled,
  cursorModelFromPref,
  cursorProviderEnabled,
  isCoachEffort,
  modelPrefForSelection,
  parseCoachEffort,
  parseModelPref,
} from "@/lib/coach/provider";

// This returns the user's RAW stored instructions ("" when they have none),
// not a value resolved against DEFAULT_SYSTEM_PROMPT: instructions are
// additive (#498), so pre-filling the textarea with the default would let a
// user edit and resave a copy of it, sending the ~9.4KB default a second
// time as uncached per-user text on every turn.
function settingsPayload(user: { id: number; email: string | null }) {
  const userId = user.id;
  const settings = getUserSettings(userId);
  const selection = parseModelPref(settings?.model_pref);
  const cursorAvailable = Boolean(
    settings?.cursor_key || sharedCursorKey(userId),
  );
  return {
    // The signed-in account's own email (null when Apple shared none), so a
    // client's Settings can say which account it is showing.
    account_email: user.email ?? null,
    system_prompt: normalizeCustomInstructions(settings?.system_prompt) ?? "",
    distance_unit: resolveDistanceUnit(settings?.distance_unit),
    // False until the user (or a client acting for them) saves a unit, so a
    // client can show its own default for an unset preference.
    distance_unit_set: isDistanceUnit(settings?.distance_unit),
    model_pref: modelPrefForSelection(selection),
    coach_effort: parseCoachEffort(settings?.coach_effort),
    cursor_model_params: settings?.cursor_model_params ?? {},
    cursor_available: cursorAvailable,
    anthropic_available: Boolean(settings?.anthropic_key || sharedAnthropicKey(userId)),
  };
}

type CursorModelParamsUpdate = {
  model_id: string;
  params: CursorModelParameterSelection[];
};

function parseCursorModelParamsUpdate(value: unknown): CursorModelParamsUpdate | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const { model_id: modelId, params } = value as {
    model_id?: unknown;
    params?: unknown;
  };
  if (
    typeof modelId !== "string" ||
    !modelId ||
    modelId.length > 200 ||
    /[\s\x00-\x1f\[\],=]/.test(modelId) ||
    !Array.isArray(params) ||
    params.length > 8
  ) {
    return null;
  }
  const seen = new Set<string>();
  const parsed: CursorModelParameterSelection[] = [];
  for (const param of params) {
    if (!param || typeof param !== "object" || Array.isArray(param)) return null;
    const { id, value: paramValue } = param as {
      id?: unknown;
      value?: unknown;
    };
    if (
      typeof id !== "string" ||
      typeof paramValue !== "string" ||
      !id ||
      !paramValue ||
      seen.has(id)
    ) {
      return null;
    }
    seen.add(id);
    parsed.push({ id, value: paramValue });
  }
  return { model_id: modelId, params: parsed };
}

function cursorCatalogErrorResponse(error: CursorModelCatalogError): Response {
  return error.reason === "invalid_key"
    ? Response.json(
        { error: "Cursor rejected the configured API key" },
        { status: 422 },
      )
    : Response.json(
        { error: "Cursor model catalog is unavailable" },
        { status: 502 },
      );
}

export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    return Response.json(settingsPayload(user));
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}

export async function POST(req: Request) {
  try {
    const { user } = await requireAuth(req);

    const body = (await req.json()) as {
      system_prompt?: string;
      model_pref?: string;
      coach_effort?: unknown;
      cursor_model_params?: unknown;
      distance_unit?: unknown;
    };

    // Every supplied field is validated first; writes are queued and only run
    // once the whole request is known good, so a 400 never leaves a partial
    // update behind.
    const writes: Array<() => void> = [];

    if (body.distance_unit !== undefined) {
      if (!isDistanceUnit(body.distance_unit)) {
        return Response.json(
          { error: 'distance_unit must be "km" or "mi"' },
          { status: 400 },
        );
      }
      const nextUnit = body.distance_unit;
      writes.push(() =>
        upsertUserSettings({ user_id: user.id, distance_unit: nextUnit }),
      );
    }

    if (typeof body.system_prompt === "string") {
      // Trim first so a whitespace-only value clears to NULL below instead
      // of pinning a garbage override, and so the length cap isn't tripped
      // by incidental leading/trailing whitespace.
      const trimmedSystemPrompt = body.system_prompt.trim();
      if (trimmedSystemPrompt.length > MAX_SYSTEM_PROMPT_LENGTH) {
        return Response.json(
          {
            error: `system_prompt must be ${MAX_SYSTEM_PROMPT_LENGTH} characters or fewer`,
          },
          { status: 400 },
        );
      }
      // Empty string clears the per-user override to NULL — no custom
      // instructions block is added — rather than pinning an empty prompt.
      writes.push(() =>
        upsertUserSettings({
          user_id: user.id,
          system_prompt: trimmedSystemPrompt.length > 0 ? trimmedSystemPrompt : null,
        }),
      );
    }

    if (typeof body.model_pref === "string") {
      const selection = parseModelPref(body.model_pref);
      if (modelPrefForSelection(selection) !== body.model_pref) {
        return Response.json({ error: "invalid model_pref" }, { status: 400 });
      }
      if (selection.provider === "anthropic") {
        if (!anthropicProviderEnabled(user.id)) {
          return Response.json({ error: "Anthropic provider is not available for this user" }, { status: 400 });
        }
        try {
          const { key } = resolveApiKeyForUser(user.id);
          const models = await listAnthropicModelsForKey(key);
          if (!models.some((model) => model.id === selection.model)) {
            return Response.json({ error: "Anthropic model is not available for this account" }, { status: 400 });
          }
        } catch (error) {
          if (error instanceof AnthropicModelCatalogError) {
            return Response.json({ error: error.reason === "invalid_key"
              ? "Anthropic rejected the configured API key" : "Anthropic model catalog is unavailable" },
            { status: error.reason === "invalid_key" ? 422 : 502 });
          }
          throw error;
        }
        const anthropicPref = body.model_pref;
        writes.push(() =>
          upsertUserSettings({ user_id: user.id, model_pref: anthropicPref }),
        );
      } else if (selection.provider === "chatgpt") {
        try {
          const models = await listChatGptModels(user.id);
          if (!models.some((model) => model.id === selection.model)) {
            return Response.json({ error: "ChatGPT model is not available for this account" }, { status: 400 });
          }
        } catch (error) {
          if (!(error instanceof ChatGptAuthError || error instanceof ChatGptRequestError)) throw error;
          const classified = classifyChatError(error);
          return Response.json({ error: classified.message }, { status: classified.status });
        }
        const chatGptPref = body.model_pref;
        writes.push(() => upsertUserSettings({ user_id: user.id, model_pref: chatGptPref }));
      } else {
        const cursorModel = cursorModelFromPref(body.model_pref);
        if (!cursorModel) {
          return Response.json(
            { error: "invalid model_pref" },
            { status: 400 },
          );
        }
        if (!cursorProviderEnabled(user.id)) {
          return Response.json(
            { error: "Cursor provider is not available for this user" },
            { status: 400 },
          );
        }

        try {
          const { key } = resolveCursorKey(user.id);
          const models = await listCursorModelsForKey(key, user.id);
          if (!models.some((model) => model.id === cursorModel)) {
            return Response.json(
              { error: "Cursor model is not available for this account" },
              { status: 400 },
            );
          }
        } catch (error) {
          if (error instanceof CursorModelCatalogError) {
            return cursorCatalogErrorResponse(error);
          }
          throw error;
        }

        writes.push(() =>
          upsertUserSettings({
            user_id: user.id,
            model_pref: `cursor:${cursorModel}`,
          }),
        );
      }
    }

    if (body.coach_effort !== undefined) {
      if (!isCoachEffort(body.coach_effort)) {
        return Response.json(
          { error: "invalid coach_effort" },
          { status: 400 },
        );
      }
      const effort = body.coach_effort;
      writes.push(() =>
        upsertUserSettings({ user_id: user.id, coach_effort: effort }),
      );
    }

    if (body.cursor_model_params !== undefined) {
      const update = parseCursorModelParamsUpdate(body.cursor_model_params);
      if (!update) {
        return Response.json(
          { error: "invalid cursor_model_params" },
          { status: 400 },
        );
      }
      if (!cursorProviderEnabled(user.id)) {
        return Response.json(
          { error: "Cursor provider is not available for this user" },
          { status: 400 },
        );
      }

      try {
        const { key } = resolveCursorKey(user.id);
        const models = await listCursorModelsForKey(key, user.id);
        const model = models.find((candidate) => candidate.id === update.model_id);
        if (!model) {
          return Response.json(
            { error: "Cursor model is not available for this account" },
            { status: 400 },
          );
        }
        const valid = update.params.every((param) => {
          const definition = model.parameters.find(
            (candidate) => candidate.id === param.id,
          );
          return definition?.values.some((value) => value.value === param.value);
        });
        if (!valid) {
          return Response.json(
            { error: "Cursor model parameter is not available" },
            { status: 400 },
          );
        }
      } catch (error) {
        if (error instanceof CursorModelCatalogError) {
          return cursorCatalogErrorResponse(error);
        }
        throw error;
      }

      writes.push(() => {
        const settings = getUserSettings(user.id);
        upsertUserSettings({
          user_id: user.id,
          cursor_model_params: {
            ...(settings?.cursor_model_params ?? {}),
            [update.model_id]: update.params,
          },
        });
      });
    }

    for (const write of writes) write();

    return Response.json(settingsPayload(user));
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
