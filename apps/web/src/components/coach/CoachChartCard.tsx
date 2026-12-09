"use client";

import { memo } from "react";
import Landform from "@/components/coach-ds/Landform";
import { Sigma } from "@/lib/coach-ds/landform-shape";
import type { LandformReadings } from "@/lib/coach-ds/landform-readings";
import type { ChartBlock } from "@/lib/coach/presentation";
import {
  chartAverage,
  chartEnds,
  chartFill,
  chartReadings,
  chartSamples,
  chartValueText,
  drawsLandform,
  primarySeries,
} from "@/lib/coach/chart-landform";

/** The plot is 112px tall; the ridge travels about 50px and the labels still sit on the fill. */
const PLOT_HEIGHT = 112;
const BAND = 101;
const FLOOR = 50;
/** Wider than this the pane has its 32px text edges, narrower its 24px ones. */
const WIDE_COLUMN = 640;

function edgesFor(width: number) {
  const inset = width >= WIDE_COLUMN ? 32 : 24;
  return { leading: inset, trailing: width - inset };
}

/**
 * A Coach chart as a landform: recovery in its state color, anything else on
 * neutral ground. A caption row sits above the plot (what the chart is on the
 * left, the dotted key and the average on the right). The plot bleeds past the
 * answer's text edges to the edges of the page. The ridge passes through every
 * reading (`Sigma.exact`), since a chart has few points. A chart with fewer
 * than three readings is a table instead.
 */
function CoachChartCard({ block, width }: { block: ChartBlock; /** Overrides the measured width (tests). */ width?: number }) {
  const series = primarySeries(block);
  const samples = chartSamples(series?.values ?? []);
  const readingsByUnit: LandformReadings | undefined = series ? chartReadings(block, series) : undefined;

  if (!drawsLandform(samples)) {
    return (
      <section className="coach-chart" aria-label={block.title}>
        <h3 className="coach-chart-caption">{block.title}</h3>
        <p className="sr-only">{block.fallback}</p>
        <table className="coach-chart-table">
          <caption className="sr-only">{block.title}</caption>
          <thead>
            <tr>
              <th scope="col">Period</th>
              {block.series.map((s) => (
                <th scope="col" key={s.id}>
                  {s.unit ? `${s.label} (${s.unit})` : s.label}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {block.labels.map((label, index) => (
              <tr key={`${label}:${index}`}>
                <th scope="row">{label}</th>
                {block.series.map((s) => (
                  <td key={s.id}>{chartValueText(s.values[index])}</td>
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </section>
    );
  }

  const average = chartAverage(block, series);
  const ends = chartEnds(block.labels);
  const count = Math.max(series?.values.length ?? 0, 2);
  return (
    <section className="coach-chart" aria-label={block.title}>
      <div className="coach-chart-head">
        <h3 className="coach-chart-caption">{block.title}</h3>
        {average ? (
          <span className="coach-chart-key">
            <span className="coach-chart-dots" aria-hidden="true" />
            {average.label}
          </span>
        ) : null}
      </div>
      <div className="coach-chart-bleed">
        <Landform
          samples={samples}
          days={count}
          average={average?.value ?? null}
          fill={chartFill(block.title, series)}
          sigma={Sigma.exact}
          startLabel={ends.start}
          endLabel={ends.end}
          readings={readingsByUnit}
          size="narrow"
          band={BAND}
          floor={FLOOR}
          height={PLOT_HEIGHT}
          edges={edgesFor}
          width={width}
          ariaLabel={`${block.title}. ${block.fallback}`}
        />
      </div>
    </section>
  );
}

// The chart is re-parsed from the message on every streamed token, so identity
// changes while content doesn't; comparing the block keeps it from redrawing.
export default memo(CoachChartCard, (prev, next) => JSON.stringify(prev.block) === JSON.stringify(next.block) && prev.width === next.width);
