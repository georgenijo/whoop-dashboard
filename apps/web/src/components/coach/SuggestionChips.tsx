"use client";

import {
  coachSuggestions,
  type CoachSuggestionContext,
} from "@/lib/coach/suggestions";

/**
 * What to ask, as plain lines in ink under the opening: no icons, tints or
 * boxes. The caller hides them once the composer has something in it.
 */
export default function SuggestionChips({
  onSelect,
  disabled = false,
  context,
}: {
  onSelect: (text: string) => void;
  disabled?: boolean;
  /** What data the user has today; prompts adapt to it. */
  context?: CoachSuggestionContext;
}) {
  return (
    <div className="coach-starters">
      {coachSuggestions(context).map(({ text }) => (
        <button
          key={text}
          type="button"
          className="coach-starter"
          onClick={() => onSelect(text)}
          disabled={disabled}
        >
          {text}
        </button>
      ))}
    </div>
  );
}
