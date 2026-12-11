"use client";

import { useRef, type KeyboardEvent, type ReactNode } from "react";

export type ChoiceOption<T extends string> = {
  value: T;
  label: string;
  /** Drawn after the label, such as a provider's warning mark. */
  trailing?: ReactNode;
  /** Said after the label, for what `trailing` shows: "Cursor, Key rejected". */
  note?: string;
};

/**
 * A few fixed choices as one segmented control, the app's `ChoiceControl`:
 * a quiet track, the chosen segment in semibold ink on a thumb. Arrow keys
 * move between segments; Enter or Space chooses. Nothing is chosen while
 * `selected` is null (the value is still loading, or a default is in use).
 * Styles: `src/styles/segmented.css`.
 */
export default function ChoiceControl<T extends string>({
  name,
  options,
  selected,
  onSelect,
  busy = false,
  className,
}: {
  name: string;
  options: ChoiceOption<T>[];
  selected: T | null;
  onSelect: (value: T) => void;
  busy?: boolean;
  className?: string;
}) {
  const refs = useRef<(HTMLButtonElement | null)[]>([]);
  const focusIndex = Math.max(0, options.findIndex((option) => option.value === selected));

  function onKeyDown(event: KeyboardEvent<HTMLButtonElement>, index: number) {
    const step = event.key === "ArrowRight" || event.key === "ArrowDown" ? 1
      : event.key === "ArrowLeft" || event.key === "ArrowUp" ? -1 : 0;
    if (!step) return;
    event.preventDefault();
    refs.current[(index + step + options.length) % options.length]?.focus();
  }

  return (
    <div className={`coach-segmented${className ? ` ${className}` : ""}`} role="radiogroup" aria-label={name}>
      {options.map((option, index) => {
        const checked = option.value === selected;
        return (
          <button
            key={option.value}
            ref={(node) => { refs.current[index] = node; }}
            type="button"
            role="radio"
            aria-checked={checked}
            aria-disabled={busy || undefined}
            aria-label={option.note ? `${option.label}, ${option.note}` : undefined}
            tabIndex={index === focusIndex ? 0 : -1}
            className="coach-segment"
            onClick={() => { if (!busy && !checked) onSelect(option.value); }}
            onKeyDown={(event) => onKeyDown(event, index)}
          >
            <span className="coach-segment-label" data-label={option.label}>{option.label}</span>
            {option.trailing}
          </button>
        );
      })}
    </div>
  );
}
