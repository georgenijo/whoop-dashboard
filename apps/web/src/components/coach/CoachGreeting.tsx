"use client";

import { useEffect, useState } from "react";
import { greetingLine, hourIn } from "@/lib/coach/greeting";

/**
 * Coach's mark: a "C" drawn as an ellipse cut open on the right, the iOS
 * app's `CoachMarkShape` (0.84 wide for its height, a stroke 12.2% of the
 * height, an opening 38% of it).
 */
export function CoachMark({ size = 40 }: { size?: number }) {
  return (
    <svg
      className="coach-mark"
      width={size}
      height={size}
      viewBox="0 0 40 40"
      aria-hidden="true"
      focusable="false"
    >
      <path
        fill="currentColor"
        d="M35.54 12.4A16.8 20 0 1 0 35.54 27.6L30.3 27.6A11.92 15.12 0 1 1 30.3 12.4Z"
      />
    </svg>
  );
}

/**
 * A new conversation's blank page: the mark and one time-of-day line,
 * nothing to tap. The line is read in the account's time zone, so the server
 * and the browser write the same one, and again when the tab comes back, so a
 * chat left open since morning does not still say so in the evening.
 */
export default function CoachGreeting({
  timeZone,
  name,
}: {
  timeZone?: string;
  name?: string | null;
}) {
  const [line, setLine] = useState(() => greetingLine(hourIn(new Date(), timeZone), name));

  useEffect(() => {
    const refresh = () => {
      if (document.visibilityState === "visible") {
        setLine(greetingLine(hourIn(new Date(), timeZone), name));
      }
    };
    document.addEventListener("visibilitychange", refresh);
    return () => document.removeEventListener("visibilitychange", refresh);
  }, [name, timeZone]);

  return (
    <div className="coach-greeting">
      <CoachMark />
      <h2 className="coach-greeting-line">{line}</h2>
    </div>
  );
}
