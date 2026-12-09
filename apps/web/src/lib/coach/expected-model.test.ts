// @vitest-environment node
import { describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));
import { parseExpectedModel, savedModelMatches } from "./expected-model";
import { ANTHROPIC_PREF, DEFAULT_COACH_EFFORT } from "./provider";

describe("parseExpectedModel", () => {
  it("is absent when the client didn't send it", () => {
    expect(parseExpectedModel(undefined)).toBeUndefined();
    expect(parseExpectedModel(null)).toBeUndefined();
    expect(parseExpectedModel("")).toBeUndefined();
  });

  it("reads an object or a multipart JSON string", () => {
    const value = { model_pref: "cursor:composer-2.5", cursor_params: [{ id: "thinking", value: "true" }] };
    expect(parseExpectedModel(value)).toEqual(value);
    expect(parseExpectedModel(JSON.stringify(value))).toEqual(value);
  });

  it("is malformed without a model, or with bad parameters", () => {
    expect(parseExpectedModel({ coach_effort: "high" })).toBeNull();
    expect(parseExpectedModel("{not json")).toBeNull();
    expect(parseExpectedModel({ model_pref: "cursor:x", cursor_params: [{ id: 1 }] })).toBeNull();
    expect(parseExpectedModel([])).toBeNull();
  });
});

describe("savedModelMatches", () => {
  it("compares with the saved settings as GET /api/settings reports them", () => {
    // Nothing saved: the default model and effort.
    expect(savedModelMatches({ model_pref: ANTHROPIC_PREF, coach_effort: DEFAULT_COACH_EFFORT }, null)).toBe(true);
    expect(savedModelMatches({ model_pref: "cursor:composer-2.5" }, null)).toBe(false);
  });

  it("counts effort for an Anthropic model and parameters for a Cursor one", () => {
    const anthropic = { model_pref: "anthropic:claude-sonnet-5-5", coach_effort: "high" };
    expect(savedModelMatches({ ...anthropic, coach_effort: "high" }, anthropic)).toBe(true);
    expect(savedModelMatches({ ...anthropic, coach_effort: "low" }, anthropic)).toBe(false);

    const cursor = {
      model_pref: "cursor:composer-2.5",
      coach_effort: "high",
      cursor_model_params: { "composer-2.5": [{ id: "a", value: "1" }, { id: "b", value: "2" }] },
    };
    // Effort doesn't change a Cursor reply; parameter order doesn't matter.
    expect(savedModelMatches({ model_pref: "cursor:composer-2.5", coach_effort: "low",
      cursor_params: [{ id: "b", value: "2" }, { id: "a", value: "1" }] }, cursor)).toBe(true);
    expect(savedModelMatches({ model_pref: "cursor:composer-2.5",
      cursor_params: [{ id: "a", value: "1" }] }, cursor)).toBe(false);
    // None saved for the model: the client confirmed `[]`.
    expect(savedModelMatches({ model_pref: "cursor:gpt-5.5", cursor_params: [] },
      { model_pref: "cursor:gpt-5.5" })).toBe(true);
  });
});
