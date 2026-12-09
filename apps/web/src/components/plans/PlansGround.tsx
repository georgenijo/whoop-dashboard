"use client";

import { useCallback, useState } from "react";
import Landform, { type LandformFill } from "@/components/coach-ds/Landform";
import { insetFor } from "@/components/today/TodayGround";
import type { LandformReadings } from "@/lib/coach-ds/landform-readings";
import { Sigma, type Sample } from "@/lib/coach-ds/landform-shape";
import styles from "./plans.module.css";

/**
 * A short series standing under a Plans page, drawn exactly (every reading is
 * on the ridge). `half` stands under the left page of two; `full` spans the
 * page. Its text edges are the page's own.
 */
export default function PlansGround({
  samples,
  days,
  readings,
  average = null,
  averageLabel = null,
  startLabel,
  endLabel,
  fill,
  ariaLabel,
  variant = "half",
}: {
  samples: Sample[];
  days: number;
  readings?: LandformReadings;
  average?: number | null;
  averageLabel?: string | null;
  startLabel: string;
  endLabel: string;
  fill: LandformFill;
  ariaLabel: string;
  variant?: "half" | "full";
}) {
  const [rootWidth, setRootWidth] = useState(0);
  const observe = useCallback((el: HTMLDivElement | null) => {
    const root = el?.parentElement;
    if (!root || typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver((entries) => setRootWidth(Math.round(entries[0]?.contentRect.width ?? 0)));
    observer.observe(root);
    return () => observer.disconnect();
  }, []);

  const inset = insetFor(rootWidth);
  return (
    <div ref={observe} className={variant === "full" ? styles.groundFull : styles.ground}>
      <Landform
        samples={samples}
        days={days}
        average={average}
        averageLabel={averageLabel}
        startLabel={startLabel}
        endLabel={endLabel}
        fill={fill}
        sigma={Sigma.exact}
        readings={readings}
        size={rootWidth >= 900 ? "wide" : "narrow"}
        edges={(w) => ({ leading: inset, trailing: w - inset })}
        ariaLabel={ariaLabel}
      />
    </div>
  );
}
