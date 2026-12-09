"use client";

import Link from "next/link";
import styles from "./coach-ds.module.css";

export type LensOption<T extends string = string> = {
  value: T;
  label: string;
  /** Makes the option a link (a range in the URL). Without it the option is a button. */
  href?: string;
};

/**
 * Filter and range as one row of words under the title. The selected word is
 * semibold ink; the others are regular ink2. No container, no underline.
 * Replaces the range picker and segmented controls inside content. Options are
 * real links or buttons, and the selected one carries `aria-current`.
 */
export default function Lens<T extends string = string>({
  options,
  selected,
  onSelect,
  label,
  className,
}: {
  options: readonly LensOption<T>[];
  selected: T;
  onSelect?: (value: T) => void;
  /** Names the group for assistive tech ("Time range"). */
  label: string;
  className?: string;
}) {
  return (
    <div role="group" aria-label={label} className={[styles.lens, className ?? ""].filter(Boolean).join(" ")}>
      {options.map((option) => {
        const isSelected = option.value === selected;
        const cls = `${styles.lensOption} ${isSelected ? styles.lensSelected : ""}`;
        const current = isSelected ? ("true" as const) : undefined;
        if (option.href) {
          return (
            <Link key={option.value} href={option.href} className={cls} aria-current={current}>
              {option.label}
            </Link>
          );
        }
        return (
          <button
            key={option.value}
            type="button"
            className={cls}
            aria-current={current}
            onClick={() => onSelect?.(option.value)}
          >
            {option.label}
          </button>
        );
      })}
    </div>
  );
}
