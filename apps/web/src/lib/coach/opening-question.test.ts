import { describe, expect, it } from "vitest";
import { OPENING_QUESTION_PATIENCE_MS, offerOpeningQuestion, takeOpeningQuestion } from "./opening-question";

describe("opening question", () => {
  it("is taken once", () => {
    offerOpeningQuestion("Review today.", 1_000);
    expect(takeOpeningQuestion(1_500)).toBe("Review today.");
    expect(takeOpeningQuestion(1_600)).toBeNull();
  });

  it("is dropped when Coach did not open in time, or when it is blank", () => {
    offerOpeningQuestion("Review today.", 1_000);
    expect(takeOpeningQuestion(1_000 + OPENING_QUESTION_PATIENCE_MS + 1)).toBeNull();
    offerOpeningQuestion("   ", 1_000);
    expect(takeOpeningQuestion(1_001)).toBeNull();
  });
});
