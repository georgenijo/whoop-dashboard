/**
 * The maker's mark for a model, read from its name, and the newest-first
 * folding of each maker's older versions, as the app does (`ModelLogo`,
 * `ModelFamilies` in apps/ios/Sources/ModelLogo.swift).
 */

export type ModelLogoKind = "claude" | "openai" | "antigravity" | "grok" | "cursor";

export type ModelProviderName = "Anthropic" | "Cursor" | "ChatGPT";

const CLAUDE_WORDS = ["claude", "opus", "sonnet", "haiku", "fable"];

/**
 * Claude, OpenAI, Antigravity (Google's mark, for Gemini models), Grok, or
 * Cursor's own (Auto, Composer). A model with no known maker gets none and
 * keeps its name as text.
 */
export function modelLogo({
  label,
  id,
  provider,
}: {
  label: string;
  id: string;
  provider: ModelProviderName;
}): ModelLogoKind | null {
  const name = `${label} ${id}`.toLowerCase();
  if (name.includes("gpt") || name.includes("openai") || name.includes("codex")) return "openai";
  if (name.includes("gemini")) return "antigravity";
  if (name.includes("grok")) return "grok";
  if (CLAUDE_WORDS.some((word) => name.includes(word))) return "claude";
  if (provider === "Cursor" && (name.includes("composer") || name.includes("auto"))) return "cursor";
  return null;
}

/**
 * A model's family is its name without the version: "Claude Opus 4.8" and
 * "Claude Opus 5.5" are one family, "Gemini 4 Neon" is "Gemini Neon".
 */
export function modelFamily(label: string): string {
  return label
    .split(" ")
    .filter((word) => word && !/\d/.test(word))
    .join(" ");
}

/**
 * Splits a catalog (listed newest first) into the first of each family and
 * the rest. The selected model always stays in view.
 */
export function splitModelFamilies<T extends { label: string; value: string }>(
  options: readonly T[],
  selected: string,
): { latest: T[]; older: T[] } {
  const seen = new Set<string>();
  const latest: T[] = [];
  const older: T[] = [];
  for (const option of options) {
    const family = modelFamily(option.label);
    const first = !seen.has(family);
    seen.add(family);
    if (first || option.value === selected) latest.push(option);
    else older.push(option);
  }
  return { latest, older };
}
