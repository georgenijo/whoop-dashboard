"use client";

import { useCallback, useState } from "react";
import Landform, { type LandformFill } from "@/components/coach-ds/Landform";
import type { LandformReadings } from "@/lib/coach-ds/landform-readings";
import type { Sample } from "@/lib/coach-ds/landform-shape";
import styles from "./today.module.css";

/** The page's container width where it becomes two pages (see `today.module.css`). */
const TWO_PAGES = 900;
const THREE_QUARTER_INSET = 600;

/** The text inset of a pane of this width: 24 on a phone, 32 between, 48 on two pages. */
export function insetFor(rootWidth: number): number {
  return rootWidth >= TWO_PAGES ? 48 : rootWidth >= THREE_QUARTER_INSET ? 32 : 24;
}

/**
 * The 30-day recovery landform, fixed to the bottom of the Today page. On two
 * pages it stands under the left page and stops at the fold (the page's
 * middle); on one page it spans the width. The page's own text edges are the
 * landform's, so its labels sit under the hero.
 */
export default function TodayGround({
  samples,
  readings,
  average,
  averageLabel,
  startLabel,
  endLabel,
  fill,
}: {
  samples: Sample[];
  readings: LandformReadings;
  average: number | null;
  averageLabel: string | null;
  startLabel: string;
  endLabel: string;
  fill: LandformFill;
}) {
  const [rootWidth, setRootWidth] = useState(0);
  // The page is this element's parent: its width decides one page or two.
  const observe = useCallback((el: HTMLDivElement | null) => {
    const root = el?.parentElement;
    if (!root || typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver((entries) => setRootWidth(Math.round(entries[0]?.contentRect.width ?? 0)));
    observer.observe(root);
    return () => observer.disconnect();
  }, []);

  const inset = insetFor(rootWidth);
  return (
    <div ref={observe} className={styles.ground}>
      <Landform
        samples={samples}
        days={30}
        average={average}
        averageLabel={averageLabel}
        startLabel={startLabel}
        endLabel={endLabel}
        fill={fill}
        readings={readings}
        size={rootWidth >= TWO_PAGES ? "wide" : "narrow"}
        edges={(w) => ({ leading: inset, trailing: w - inset })}
        ariaLabel={`Recovery over the last 30 days. ${[averageLabel, `from ${startLabel}`, `to ${endLabel}`].filter(Boolean).join(", ")}`}
      />
    </div>
  );
}
