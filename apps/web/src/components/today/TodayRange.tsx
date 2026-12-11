"use client";

import { createContext, useContext, useMemo, useState, type FocusEvent, type ReactNode } from "react";
import MarginRow, { type MarginRowProps } from "@/components/coach-ds/MarginRow";
import { arrangeGround, type GroundSeries } from "@/lib/coach-ds/today-copy";

type Range = {
  series: readonly GroundSeries[];
  /** The series of the row a pointer or the keyboard is on. */
  asked: string | null;
  ask: (id: string | null) => void;
};

const RangeContext = createContext<Range>({ series: [], asked: null, ask: () => {} });

/**
 * What Today's rows and its ground share: the series the ground can draw, and
 * which row is asking for its own to stand in front. The page itself stays a
 * server component; only this, the rows and the ground run in the browser.
 */
export function TodayRange({ series, children }: { series: readonly GroundSeries[]; children: ReactNode }) {
  const [asked, ask] = useState<string | null>(null);
  const value = useMemo(() => ({ series, asked, ask }), [series, asked]);
  return <RangeContext.Provider value={value}>{children}</RangeContext.Provider>;
}

/** The ground as it stands now: the series in front and the two behind it. */
export function useRange() {
  const { series, asked } = useContext(RangeContext);
  return arrangeGround(series, asked);
}

/** Whether the keyboard, not a tap or click, put the focus here. */
function focusIsVisible(target: Element): boolean {
  try {
    return target.matches(":focus-visible");
  } catch {
    return false;
  }
}

/**
 * The rows whose series the ground can bring forward. Leaving them with the
 * pointer, or tabbing out of them, puts recovery back in front.
 */
export function RangeRows({ className, children }: { className?: string; children: ReactNode }) {
  const { ask } = useContext(RangeContext);
  return (
    <div
      className={className}
      onPointerLeave={(e) => e.pointerType === "mouse" && ask(null)}
      onBlur={(e: FocusEvent<HTMLDivElement>) => {
        if (!e.currentTarget.contains(e.relatedTarget)) ask(null);
      }}
    >
      {children}
    </div>
  );
}

/**
 * A Today row that owns a series. While a mouse is on it, or the keyboard is
 * in it, its series stands in front on the ground. A touch does not ask: on a
 * phone the row is a link and the ground stays as it is. The row is marked
 * whenever its series is the one in front, so the ground never shows a hill
 * the page does not name.
 */
export function RangeRow({ series, ...row }: { series: string } & MarginRowProps) {
  const { ask } = useContext(RangeContext);
  const front = useRange()?.front.id;
  return (
    <div
      data-series={series}
      onPointerEnter={(e) => e.pointerType === "mouse" && ask(series)}
      onFocus={(e) => focusIsVisible(e.target) && ask(series)}
    >
      <MarginRow {...row} marked={front === series} />
    </div>
  );
}
