"use client";

import Landform, { type LandformFill } from "@/components/coach-ds/Landform";
import type { LandformReadings } from "@/lib/coach-ds/landform-readings";
import { Sigma, type Sample } from "@/lib/coach-ds/landform-shape";
import styles from "./page-kit.module.css";

/** Wider than this the pane has its 32px text edges, narrower its 24px ones. */
const WIDE_COLUMN = 640;

function edgesFor(width: number) {
  const inset = width >= WIDE_COLUMN ? 32 : 24;
  return { leading: inset, trailing: width - inset };
}

/**
 * A series inside a page's text column, as a landform. The ridge runs out to
 * both edges of the pane while its labels sit on the page's text edges. For
 * anything drawn in a utility page (a baseline, a log of renders, a window of
 * nights); the ridge passes through every reading unless a smoothing width is
 * given. A server page passes plain values; the edges are decided here.
 */
export default function TrendLandform({
  samples,
  days,
  readings,
  average = null,
  averageLabel = null,
  startLabel,
  endLabel,
  fill = "ground",
  sigma = Sigma.exact,
  height = 112,
  ariaLabel,
  testId,
  width,
}: {
  samples: Sample[];
  days: number;
  readings?: LandformReadings;
  average?: number | null;
  averageLabel?: string | null;
  startLabel?: string;
  endLabel?: string;
  fill?: LandformFill;
  sigma?: number;
  height?: number;
  ariaLabel: string;
  testId?: string;
  /** Overrides the measured width (tests). */
  width?: number;
}) {
  return (
    <div className={styles.bleed} data-testid={testId}>
      <Landform
        samples={samples}
        days={days}
        average={average}
        averageLabel={averageLabel}
        startLabel={startLabel}
        endLabel={endLabel}
        fill={fill}
        sigma={sigma}
        readings={readings}
        size="narrow"
        band={Math.round(height * 0.9)}
        floor={50}
        height={height}
        edges={edgesFor}
        width={width}
        ariaLabel={ariaLabel}
      />
    </div>
  );
}
