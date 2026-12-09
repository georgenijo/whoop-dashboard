import {
  BAND_HIGH_PCT,
  BAND_LOW_PCT,
  BASELINE_WINDOWS,
  MIN_BASELINE_DAYS,
  TREND_LOOKBACK_DAYS,
  formatMetricValue,
  withUnit,
  type BandPosition,
  type BaselinesResult,
  type MetricBaseline,
} from "@/lib/analytics/baselines";
import { shiftDate } from "@/lib/range";
import Lens from "@/components/coach-ds/Lens";
import MarginRow from "@/components/coach-ds/MarginRow";
import { Empty, Intro, Note, Page } from "@/components/page-kit/Section";
import TrendLandform from "@/components/page-kit/TrendLandform";
import { dailyReadings } from "@/lib/coach-ds/landform-readings";
import styles from "./baselines.module.css";

function shortDate(date: string): string {
  return new Date(`${date}T00:00:00Z`).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    timeZone: "UTC",
  });
}

function dayLabel(date: string, today: string): string {
  if (date === today) return "Today";
  if (date === shiftDate(today, -1)) return "Yesterday";
  return shortDate(date);
}

const fmt = (m: MetricBaseline, v: number, signed = false) =>
  withUnit(formatMetricValue(v, m.decimals, signed), m.unit);

const POSITION_TEXT: Record<BandPosition, string> = {
  below: "Below your normal",
  within: "Within your normal",
  above: "Above your normal",
};

function dayIndex(date: string, start: string): number {
  return Math.round((Date.parse(`${date}T00:00:00Z`) - Date.parse(`${start}T00:00:00Z`)) / 86_400_000);
}

/** The headline value as a margin figure: "38" and "ms", or a signed deviation. */
function figureOf(m: MetricBaseline) {
  const latest = m.latest;
  if (latest == null) return { value: "—" };
  const text = m.showAsDeviation ? fmt(m, latest.delta ?? 0, true) : fmt(m, latest.value);
  // "38 ms" splits into the number and its unit; "81%" and "+0.2 °C" likewise.
  const match = /^([+−±-]?[\d.,]+)\s*(.*)$/.exec(text);
  return match ? { value: match[1], unit: match[2] || undefined } : { value: text };
}

/** The window as a ridge, drawn through every day; the baseline is the dotted line. */
function Trend({ m, result }: { m: MetricBaseline; result: BaselinesResult }) {
  if (m.baseline == null || m.series.length < 3) return null;
  const samples = m.series.map((p) => ({ day: dayIndex(p.date, m.start), value: p.value }));
  const unit = m.unit ? m.unit.trim() : null;
  return (
    <TrendLandform
      testId={`spark-${m.key}`}
      samples={samples}
      days={result.windowDays}
      readings={dailyReadings(samples, result.windowDays, result.today, unit, m.decimals)}
      average={m.baseline}
      averageLabel={`Baseline, ${fmt(m, m.baseline)}`}
      startLabel={shortDate(m.start)}
      endLabel="Today"
      sigma={result.windowDays > 30 ? 0.8 : 0.5}
      ariaLabel={`${m.label} over the last ${result.windowDays} days. Baseline ${fmt(m, m.baseline)}, normal range ${fmt(m, m.bandLow!)} to ${fmt(m, m.bandHigh!)}`}
    />
  );
}

function MetricBlock({ m, result }: { m: MetricBaseline; result: BaselinesResult }) {
  const ready = m.status === "ready" && m.baseline != null && m.bandLow != null && m.bandHigh != null;
  const latest = m.latest;
  return (
    <li
      className={styles.metric}
      data-testid={`baseline-${m.key}`}
      data-status={m.status}
      data-position={latest?.position ?? "none"}
    >
      {ready ? (
        <>
          <MarginRow
            figure={figureOf(m)}
            label={m.label}
            note={[latest ? dayLabel(latest.date, result.today) : null, latest?.position ? POSITION_TEXT[latest.position] : null]
              .filter(Boolean)
              .join(", ")}
          />
          <span className="sr-only" data-testid={`latest-${m.key}`}>
            {latest == null ? "—" : m.showAsDeviation ? fmt(m, latest.delta ?? 0, true) : fmt(m, latest.value)}
          </span>
          <Trend m={m} result={result} />
          <p className={styles.facts}>
            Baseline <span data-testid={`median-${m.key}`}>{fmt(m, m.baseline!)}</span>, median of {m.days} days.
            Normal range{" "}
            <span data-testid={`band-${m.key}`}>
              {formatMetricValue(m.bandLow!, m.decimals)}–{fmt(m, m.bandHigh!)}
            </span>
            , the middle half of your days.
            {latest && m.showAsDeviation ? ` ${fmt(m, latest.value)} measured.` : null}
          </p>
          <p className={styles.facts} data-testid={`trend-${m.key}`} data-trend={m.trend?.direction ?? "none"}>
            {m.trend == null
              ? `Baseline trend: not enough history for ${TREND_LOOKBACK_DAYS} days ago.`
              : `Baseline trend: ${
                  m.trend.direction === "steady" ? "steady" : m.trend.direction === "rising" ? "rising" : "falling"
                }, ${fmt(m, m.trend.change, true)} vs ${fmt(m, m.trend.previous)} ${TREND_LOOKBACK_DAYS} days ago.`}
          </p>
        </>
      ) : (
        <>
          <MarginRow figure={{ blank: true }} label={m.label} note="Building baseline" quiet />
          <p className={styles.facts}>
            {m.days} of {MIN_BASELINE_DAYS} days so far
          </p>
        </>
      )}
      <p className={styles.summary} data-testid={`summary-${m.key}`}>
        {m.summary}
      </p>
      <p className={styles.about}>{m.about}</p>
    </li>
  );
}

export default function BaselinesView({ result }: { result: BaselinesResult }) {
  const { windowDays, start, today } = result;
  return (
    <Page testId="baselines-hero">
      <Intro
        lens={
          <Lens
            label="Baseline window"
            selected={String(windowDays)}
            options={BASELINE_WINDOWS.map((w) => ({ value: String(w), label: `${w} days`, href: `/baselines?window=${w}` }))}
          />
        }
      >
        What is normal for you over the last {windowDays} days ({shortDate(start)}–{shortDate(today)})
      </Intro>
      <Note>
        Baseline = median of your daily values in the window. Normal range = the {Math.round(BAND_LOW_PCT * 100)}th–
        {Math.round(BAND_HIGH_PCT * 100)}th percentile (the middle half of your days). A metric needs{" "}
        {MIN_BASELINE_DAYS}{" "}
        days of data before it gets a baseline. The trend compares today&apos;s baseline with the
        one from {TREND_LOOKBACK_DAYS} days ago. Day strain uses yesterday, because today is still in progress.
      </Note>
      {!result.anyReady && (
        <Empty title="Building your baselines" testId="baselines-empty">
          Each metric needs {MIN_BASELINE_DAYS} days of Whoop data in the window. Keep wearing your strap, they fill in
          automatically.
        </Empty>
      )}
      <ul className={styles.list}>
        {result.metrics.map((m) => (
          <MetricBlock key={m.key} m={m} result={result} />
        ))}
      </ul>
    </Page>
  );
}
