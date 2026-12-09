import type { CursorModelParamsByModel } from "./cursor-model-params";
import { modelPrefForSelection, parseCoachEffort, parseModelPref } from "./provider";

/**
 * The model a client showed when it sent a Coach message: `expected_model` on
 * POST /api/chat. A turn runs on the user's saved model, so a client that
 * changed it a moment before sending (the save still landing) could get a
 * reply from a model it no longer shows. With this field the server refuses
 * the turn instead (409 `model_changed`), before running or saving anything.
 *
 * Values are as GET /api/settings reports them, which is what the client
 * confirmed: `model_pref` normalized, `coach_effort` with its default, and
 * the chosen Cursor model's saved parameters (`[]` when none are saved).
 */
export type ExpectedModel = {
  model_pref: string;
  coach_effort?: string;
  cursor_params?: Array<{ id: string; value: string }>;
};

/** `undefined`: absent (older clients, the web app). `null`: malformed. */
export function parseExpectedModel(raw: unknown): ExpectedModel | null | undefined {
  if (raw === undefined || raw === null || raw === "") return undefined;
  let value: unknown = raw;
  if (typeof raw === "string") {
    // Multipart requests carry it as a JSON string.
    try {
      value = JSON.parse(raw);
    } catch {
      return null;
    }
  }
  if (typeof value !== "object" || value === null || Array.isArray(value)) return null;
  const candidate = value as Record<string, unknown>;
  if (typeof candidate.model_pref !== "string" || !candidate.model_pref) return null;
  if (candidate.coach_effort !== undefined && typeof candidate.coach_effort !== "string") return null;
  let cursorParams: ExpectedModel["cursor_params"];
  if (candidate.cursor_params !== undefined && candidate.cursor_params !== null) {
    if (!Array.isArray(candidate.cursor_params)) return null;
    cursorParams = [];
    for (const param of candidate.cursor_params) {
      if (
        typeof param !== "object" || param === null ||
        typeof (param as { id?: unknown }).id !== "string" ||
        typeof (param as { value?: unknown }).value !== "string"
      ) {
        return null;
      }
      cursorParams.push({ id: (param as { id: string }).id, value: (param as { value: string }).value });
    }
  }
  return {
    model_pref: candidate.model_pref,
    ...(candidate.coach_effort !== undefined ? { coach_effort: candidate.coach_effort as string } : {}),
    ...(cursorParams !== undefined ? { cursor_params: cursorParams } : {}),
  };
}

type SavedModelSettings = {
  model_pref?: string | null;
  coach_effort?: string | null;
  cursor_model_params?: CursorModelParamsByModel | null;
} | null | undefined;

function sameParams(
  a: ReadonlyArray<{ id: string; value: string }>,
  b: ReadonlyArray<{ id: string; value: string }>,
): boolean {
  if (a.length !== b.length) return false;
  const byId = new Map(a.map((param) => [param.id, param.value]));
  return b.every((param) => byId.get(param.id) === param.value);
}

/**
 * Whether the saved settings would run the turn on the model the client
 * expected. Only what changes the reply counts: reasoning effort for an
 * Anthropic model, parameters for a Cursor one.
 */
export function savedModelMatches(expected: ExpectedModel, settings: SavedModelSettings): boolean {
  const selection = parseModelPref(settings?.model_pref);
  if (modelPrefForSelection(selection) !== expected.model_pref) return false;
  if (selection.provider === "anthropic") {
    return expected.coach_effort === undefined ||
      parseCoachEffort(settings?.coach_effort) === expected.coach_effort;
  }
  if (selection.provider === "chatgpt") return true;
  const saved = settings?.cursor_model_params?.[selection.model] ?? [];
  return expected.cursor_params === undefined || sameParams(saved, expected.cursor_params);
}
