import { describe, expect, it } from "vitest";
import {
  CURSOR_WALL_DEFAULT_MS,
  CURSOR_WALL_HIGH_EFFORT_MS,
  cursorWallMs,
} from "./cursor-wall";

describe("cursorWallMs", () => {
  it("keeps the default wall without an effort parameter", () => {
    expect(cursorWallMs()).toBe(CURSOR_WALL_DEFAULT_MS);
    expect(cursorWallMs([])).toBe(CURSOR_WALL_DEFAULT_MS);
    expect(cursorWallMs([{ id: "fast", value: "true" }])).toBe(
      CURSOR_WALL_DEFAULT_MS,
    );
  });

  it.each(["low", "medium", "none", ""])(
    "keeps the default wall for %j effort",
    (value) => {
      expect(cursorWallMs([{ id: "reasoning", value }])).toBe(
        CURSOR_WALL_DEFAULT_MS,
      );
    },
  );

  it.each(["high", "HIGH", " xhigh ", "extra-high", "max"])(
    "gives %j effort the long wall",
    (value) => {
      expect(cursorWallMs([{ id: "reasoning", value }])).toBe(
        CURSOR_WALL_HIGH_EFFORT_MS,
      );
    },
  );

  it("recognises the effort parameter under any reasoning id", () => {
    // Gemini and Grok on Cursor name it `reasoning_effort`; production turns
    // at "high" were reaped at the 120 s default while still answering.
    for (const id of ["effort", "thought_level", "thinking", "reasoning_effort", "Reasoning-Effort", "thinking_level"]) {
      expect(cursorWallMs([{ id, value: "high" }])).toBe(
        CURSOR_WALL_HIGH_EFFORT_MS,
      );
    }
  });

  it("is longer for high effort and still finite", () => {
    expect(CURSOR_WALL_HIGH_EFFORT_MS).toBeGreaterThan(CURSOR_WALL_DEFAULT_MS);
    expect(CURSOR_WALL_HIGH_EFFORT_MS).toBeLessThanOrEqual(600_000);
  });
});
