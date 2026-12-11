import { describe, expect, it } from "vitest";
import { modelFamily, modelLogo, splitModelFamilies } from "./model-logo";

describe("modelLogo", () => {
  it.each([
    [{ label: "GPT-5.5 High", id: "gpt-5.5-high", provider: "Cursor" as const }, "openai"],
    [{ label: "Codex Max", id: "codex-max", provider: "Cursor" as const }, "openai"],
    [{ label: "GPT Plan Live", id: "gpt-plan-live", provider: "ChatGPT" as const }, "openai"],
    [{ label: "Gemini 4 Neon", id: "gemini-4-neon", provider: "Cursor" as const }, "antigravity"],
    [{ label: "Grok 5", id: "grok-5", provider: "Cursor" as const }, "grok"],
    [{ label: "Claude Sonnet 4.6", id: "claude-sonnet-4-6", provider: "Anthropic" as const }, "claude"],
    [{ label: "Opus 5", id: "opus-5", provider: "Cursor" as const }, "claude"],
    [{ label: "Fable 5.2", id: "fable-5-2", provider: "Cursor" as const }, "claude"],
    [{ label: "Composer 2", id: "composer-2", provider: "Cursor" as const }, "cursor"],
    [{ label: "Auto", id: "auto", provider: "Cursor" as const }, "cursor"],
  ])("reads the maker from %o", (option, kind) => {
    expect(modelLogo(option)).toBe(kind);
  });

  it("gives an unknown maker no mark, and Cursor's mark only to Cursor's own models", () => {
    expect(modelLogo({ label: "Muse Spark", id: "muse-spark", provider: "Cursor" })).toBeNull();
    expect(modelLogo({ label: "Auto", id: "auto", provider: "Anthropic" })).toBeNull();
  });
});

describe("model families", () => {
  it("is the name without its version words", () => {
    expect(modelFamily("Claude Opus 4.8")).toBe("Claude Opus");
    expect(modelFamily("Claude Opus 5.5")).toBe("Claude Opus");
    expect(modelFamily("Gemini 4 Neon")).toBe("Gemini Neon");
    expect(modelFamily("GPT-5.5 High")).toBe("High");
  });

  it("keeps the first (newest) of each family and the chosen model, folding the rest", () => {
    const options = ["Claude Opus 5.5", "Claude Opus 4.8", "Claude Opus 4.6", "Claude Sonnet 5.5"].map((label) => ({
      label,
      value: label.toLowerCase().replaceAll(" ", "-"),
    }));
    const { latest, older } = splitModelFamilies(options, "claude-opus-4.6");
    expect(latest.map((option) => option.label)).toEqual(["Claude Opus 5.5", "Claude Opus 4.6", "Claude Sonnet 5.5"]);
    expect(older.map((option) => option.label)).toEqual(["Claude Opus 4.8"]);
  });
});
