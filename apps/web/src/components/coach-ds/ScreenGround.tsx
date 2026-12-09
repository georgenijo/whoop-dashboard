"use client";

import { useCallback, useState } from "react";
import { xOfUnit, type Layout } from "@/lib/coach-ds/landform-shape";
import Landform, { type LandformProps } from "./Landform";
import styles from "./screen.module.css";

/** The page's container width where it becomes two pages (see `screen.module.css`). */
const TWO_PAGES = 900;
const THREE_QUARTER_INSET = 600;

/** The text inset of a pane of this width: 24 on a phone, 32 between, 48 on two pages. */
export function insetFor(rootWidth: number): number {
  return rootWidth >= TWO_PAGES ? 48 : rootWidth >= THREE_QUARTER_INSET ? 32 : 24;
}

export type MonthMark = { letter: string; weekPosition: number };

/**
 * A landform fixed to the bottom of a `Screen`. On two pages it stands under
 * the left page and stops at the fold (the page's middle); on one page it spans
 * the width. The page's own text edges are the landform's, so its labels sit
 * under the hero. An optional month ruler sets letters along the foot of a
 * weekly ground.
 */
export default function ScreenGround({
  months,
  ...landform
}: Omit<LandformProps, "edges" | "size" | "width"> & { months?: MonthMark[] }) {
  const [rootWidth, setRootWidth] = useState(0);
  const [width, setWidth] = useState(0);
  // The screen is this element's parent: its width decides one page or two.
  const observe = useCallback((el: HTMLDivElement | null) => {
    const root = el?.parentElement;
    if (!el || !root || typeof ResizeObserver === "undefined") return;
    const rootObserver = new ResizeObserver((entries) => setRootWidth(Math.round(entries[0]?.contentRect.width ?? 0)));
    const selfObserver = new ResizeObserver((entries) => setWidth(Math.round(entries[0]?.contentRect.width ?? 0)));
    rootObserver.observe(root);
    selfObserver.observe(el);
    return () => {
      rootObserver.disconnect();
      selfObserver.disconnect();
    };
  }, []);

  const inset = insetFor(rootWidth);
  const wide = rootWidth >= TWO_PAGES;

  // Where the months fall: the same x the landform gives a unit of its window.
  let ruler = null;
  if (months && months.length > 0 && width > 0) {
    const layout: Layout = { width, height: 0, startX: -24, nowX: width - inset - 7, band: 0, floor: 0 };
    ruler = (
      <div className={styles.ruler} aria-hidden="true">
        {months.map((m, i) => (
          <span key={`${m.letter}${i}`} style={{ left: xOfUnit(m.weekPosition, landform.days, layout) }}>
            {m.letter}
          </span>
        ))}
      </div>
    );
  }

  return (
    <div ref={observe} className={styles.ground}>
      <Landform {...landform} size={wide ? "wide" : "narrow"} edges={(w) => ({ leading: inset, trailing: w - inset })} />
      {ruler}
    </div>
  );
}
