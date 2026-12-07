import {
  isCursorReasoningParameter,
  type CursorModelParameterSelection,
} from "./cursor-model-params";

// Hard reaper for a Cursor turn (cursor-agent subprocess tree on the CLI path,
// the ACP session on the ACP path), NOT a quality-of-answer policy. A wedged
// process must still die, so every turn has a wall; the wall just has to scale
// with how long a legitimate turn at the chosen reasoning effort can run.
//
// One source of truth for both transports (`cursor-loop.ts` and
// `cursor-acp-runtime.ts`).
//
// The old fixed 120s wall was coupled to the iOS `timeoutInterval = 130`, but
// that value is URLSession's idle timeout between bytes (the client uses
// `URLSession.shared`, whose resource timeout is 7 days) and the chat route
// sends a heartbeat frame after 8s of silence, so the client never imposed a
// total limit. See the 2026-12-07 entry in docs/decisions/DECISIONS.md.
export const CURSOR_WALL_DEFAULT_MS = 120_000;
export const CURSOR_WALL_HIGH_EFFORT_MS = 300_000;

// Efforts at which a legitimate turn (many tool calls, long thinking) can run
// past two minutes. Anything else, including models with no effort parameter,
// keeps the default wall.
const HIGH_EFFORT_VALUES = new Set([
  "high",
  "xhigh",
  "extra-high",
  "extra_high",
  "max",
]);

export function cursorWallMs(
  modelParameters: readonly CursorModelParameterSelection[] = [],
): number {
  const effort = modelParameters
    .find((parameter) =>
      isCursorReasoningParameter({ id: parameter.id, display_name: null }),
    )
    ?.value.trim()
    .toLowerCase();
  return effort && HIGH_EFFORT_VALUES.has(effort)
    ? CURSOR_WALL_HIGH_EFFORT_MS
    : CURSOR_WALL_DEFAULT_MS;
}
