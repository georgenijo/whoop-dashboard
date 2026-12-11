"use client";

import { useCallback, useState } from "react";
import Landform, { type LandformFill } from "@/components/coach-ds/Landform";
import type { GroundSeries } from "@/lib/coach-ds/today-copy";
import { useRange } from "./TodayRange";
import styles from "./today.module.css";

/** The page's container width where it becomes two pages (see `today.module.css`). */
const TWO_PAGES = 900;
const THREE_QUARTER_INSET = 600;

/** The text inset of a pane of this width: 24 on a phone, 32 between, 48 on two pages. */
export function insetFor(rootWidth: number): number {
  return rootWidth >= TWO_PAGES ? 48 : rootWidth >= THREE_QUARTER_INSET ? 32 : 24;
}

/**
 * The last 30 days as a range, fixed to the bottom of the Today page.
 * Recovery stands in front in its state color, with sleep and strain behind
 * it in the neutrals. While a row is asked for (a mouse on it, or the keyboard
 * in it) that row's series stands in front in a neutral, with its own average,
 * and recovery stands behind it still in its state color: the state color is
 * recovery's alone.
 *
 * On two pages in a tall window it runs under both pages; in a short one it
 * stands under the left page and stops at the fold, so the rows keep their
 * room. On one page it spans the width. The page's text edges are the
 * ground's, so its labels sit under the hero.
 */
export default function TodayGround({
  startLabel,
  recoveryFill,
}: {
  startLabel: string;
  /** Recovery's state fill, for wherever recovery stands. */
  recoveryFill: LandformFill;
}) {
  const [rootWidth, setRootWidth] = useState(0);
  const [height, setHeight] = useState(0);
  // The page is this element's parent: its width decides one page or two. The
  // ground's own height is the stylesheet's (it follows the window).
  const observe = useCallback((el: HTMLDivElement | null) => {
    const root = el?.parentElement;
    if (!el || !root || typeof ResizeObserver === "undefined") return;
    const rootObserver = new ResizeObserver((entries) => setRootWidth(Math.round(entries[0]?.contentRect.width ?? 0)));
    const selfObserver = new ResizeObserver((entries) => setHeight(Math.round(entries[0]?.contentRect.height ?? 0)));
    rootObserver.observe(root);
    selfObserver.observe(el);
    return () => {
      rootObserver.disconnect();
      selfObserver.disconnect();
    };
  }, []);

  const range = useRange();
  if (!range) return <div ref={observe} className={styles.ground} />;
  const { front, behind } = range;

  const stateFill = recoveryFill === "ground" ? null : recoveryFill;
  const fillOf = (series: GroundSeries, neutral: LandformFill): LandformFill =>
    series.id === "recovery" && stateFill ? stateFill : neutral;
  const inset = insetFor(rootWidth);
  const wide = rootWidth >= TWO_PAGES;
  const others = behind.map((s) => s.name.toLowerCase());
  const summary = [
    `${front.name} over the last 30 days${others.length ? `, with ${others.join(" and ")} behind it` : ""}.`,
    [front.averageLabel, `from ${startLabel}`, `to ${front.endLabel}`].filter(Boolean).join(", "),
  ].join(" ");

  return (
    <div ref={observe} className={styles.ground} data-front={front.id}>
      <Landform
        seriesId={front.id}
        samples={front.samples}
        days={30}
        average={front.average}
        averageLabel={front.averageLabel}
        startLabel={startLabel}
        endLabel={front.endLabel}
        fill={fillOf(front, behind.length > 0 ? "near" : "ground")}
        partialLast={front.partialLast}
        readings={front.readings}
        ridges={behind.map((s, i) => ({
          id: s.id,
          name: s.name,
          samples: s.samples,
          fill: fillOf(s, i === 0 ? "ground" : "far"),
          partialLast: s.partialLast,
        }))}
        size={wide ? "wide" : "narrow"}
        height={height > 0 ? height : undefined}
        // A hill on its own keeps the ground's usual thickness, with room above it for its labels.
        band={behind.length === 0 && height > 0 ? Math.min(wide ? 218 : 155, height - 56) : undefined}
        edges={(w) => ({ leading: inset, trailing: w - inset })}
        ariaLabel={summary}
      />
    </div>
  );
}
