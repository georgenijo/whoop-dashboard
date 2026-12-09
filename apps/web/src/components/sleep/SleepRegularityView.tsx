import Lens from "@/components/coach-ds/Lens";
import MarginRow from "@/components/coach-ds/MarginRow";
import { Empty, Intro, Note, Page, Section } from "@/components/page-kit/Section";
import {
  MIN_NIGHTS,
  MIN_SRI_PAIRS,
  REGULARITY_WINDOWS,
  formatClock,
  formatMinutes,
  type RegularityNight,
  type SleepRegularityResult,
  type TimingStats,
} from "@/lib/analytics/sleepRegularity";
import styles from "./sleep-regularity.module.css";

// Chart geometry: y is clock time from 18:00 (top) to 14:00 next day (bottom).
const CHART_W = 600;
const CHART_H = 240;
const PAD_L = 44;
const PAD_R = 8;
const PAD_T = 8;
const PAD_B = 22;
const Y_START = 18; // 6pm
const Y_SPAN = 20; // through 2pm
const PLOT_H = CHART_H - PAD_T - PAD_B;
const PLOT_W = CHART_W - PAD_L - PAD_R;

/** Hours after 18:00 on the bed evening for a bedtime anchored at 20:00. */
function bedOffset(n: RegularityNight): number {
  return n.bedFromAnchor + 2;
}

export function yFor(hoursAfterSix: number): number {
  const clamped = Math.min(Math.max(hoursAfterSix, 0), Y_SPAN);
  return PAD_T + (clamped / Y_SPAN) * PLOT_H;
}

function dayIndex(start: string, date: string): number {
  return Math.round((Date.parse(`${date}T00:00:00Z`) - Date.parse(`${start}T00:00:00Z`)) / 86_400_000);
}

function shortDate(date: string): string {
  return new Date(`${date}T00:00:00Z`).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    timeZone: "UTC",
  });
}

function TimingRows({ title, stats }: { title: string; stats: TimingStats }) {
  return (
    <Section title={title}>
      <MarginRow figure={{ value: formatClock(stats.median) }} label="Median" />
      <MarginRow figure={{ value: `± ${formatMinutes(stats.sdMin)}` }} label="Variability (SD)" />
      <MarginRow figure={{ value: formatClock(stats.earliest.hour) }} label="Earliest" note={shortDate(stats.earliest.date)} />
      <MarginRow figure={{ value: formatClock(stats.latest.hour) }} label="Latest" note={shortDate(stats.latest.date)} />
    </Section>
  );
}

export function NightRangeChart({
  nights,
  start,
  windowDays,
  medianBed,
  medianWake,
}: {
  nights: readonly RegularityNight[];
  start: string;
  windowDays: number;
  medianBed?: number;
  medianWake?: number;
}) {
  const slot = PLOT_W / windowDays;
  const barW = Math.max(3, Math.min(18, slot * 0.6));
  const ticks = [0, 4, 8, 12, 16, 20]; // 6pm, 10pm, 2am, 6am, 10am, 2pm
  const medianLine = (clock: number | undefined, key: string) => {
    if (clock == null) return null;
    // Map a clock hour onto the 18:00-based axis.
    const off = (clock - Y_START + 24) % 24;
    const yy = yFor(off);
    return (
      <line
        key={key}
        data-testid={`median-${key}`}
        x1={PAD_L}
        x2={CHART_W - PAD_R}
        y1={yy}
        y2={yy}
        className={styles.median}
      />
    );
  };
  return (
    <svg
      viewBox={`0 0 ${CHART_W} ${CHART_H}`}
      role="img"
      aria-label={`In-bed window for each of ${nights.length} nights over the last ${windowDays} days`}
      className={styles.chart}
      data-testid="regularity-chart"
    >
      {ticks.map((t) => (
        <g key={t}>
          <line
            x1={PAD_L}
            x2={CHART_W - PAD_R}
            y1={yFor(t)}
            y2={yFor(t)}
            className={styles.grid}
          />
          <text
            x={PAD_L - 6}
            y={yFor(t) + 3}
            textAnchor="end"
            className={styles.tick}
          >
            {formatClock(Y_START + t).replace(":00", "")}
          </text>
        </g>
      ))}
      {medianLine(medianBed, "bed")}
      {medianLine(medianWake, "wake")}
      {nights.map((n) => {
        const i = dayIndex(start, n.date);
        const x = PAD_L + slot * (i + 0.5) - barW / 2;
        const y1 = yFor(bedOffset(n));
        const y2 = yFor(bedOffset(n) + n.hours);
        return (
          <rect
            key={n.date}
            data-night={n.date}
            data-weekend={n.weekend ? "1" : "0"}
            x={x.toFixed(1)}
            y={y1.toFixed(1)}
            width={barW.toFixed(1)}
            height={Math.max(1, y2 - y1).toFixed(1)}
            rx={Math.min(4, barW / 2)}
            className={n.weekend ? styles.weekend : styles.weekday}
          >
            <title>{`${shortDate(n.date)}: ${formatClock(n.bedFromAnchor + 20)} → ${formatClock(n.wakeFromAnchor)} (${n.hours.toFixed(1)}h)`}</title>
          </rect>
        );
      })}
      {[0, Math.floor(windowDays / 2), windowDays - 1].map((i) => {
        const d = new Date(Date.parse(`${start}T00:00:00Z`) + i * 86_400_000).toISOString().slice(0, 10);
        return (
          <text
            key={i}
            x={PAD_L + slot * (i + 0.5)}
            y={CHART_H - 6}
            textAnchor="middle"
            className={styles.tick}
          >
            {i === windowDays - 1 ? "Today" : shortDate(d)}
          </text>
        );
      })}
    </svg>
  );
}

function Legend() {
  return (
    <div className={styles.legend}>
      <span>
        <i className={`${styles.swatch} ${styles.weekday}`} />
        Weekday night
      </span>
      <span>
        <i className={`${styles.swatch} ${styles.weekend}`} />
        Weekend night (wake Sat/Sun)
      </span>
      <span>
        <i className={styles.dash} />
        Median bedtime and wake
      </span>
    </div>
  );
}

export default function SleepRegularityView({ result }: { result: SleepRegularityResult }) {
  const intro = (
    <Intro
      lens={
        <div data-testid="regularity-window">
          <Lens
            label="Regularity window"
            selected={String(result.windowDays)}
            options={REGULARITY_WINDOWS.map((w) => ({ value: String(w), label: `${w} days`, href: `/sleep/regularity?window=${w}` }))}
          />
        </div>
      }
    >
      {`Sleep regularity, last ${result.windowDays} days, ${shortDate(result.start)} – ${shortDate(result.end)}, naps excluded`}
    </Intro>
  );

  if (result.status === "insufficient") {
    return (
      <Page testId="regularity-hero">
        {intro}
        <Empty title="Not enough data yet" testId="regularity-insufficient">
          {`Regularity needs at least ${MIN_NIGHTS} recorded nights in the last ${result.windowDays} days, ${result.nights.length} so far.`}
        </Empty>
      </Page>
    );
  }

  const { sri, matchPct, sriPairs, bedtime, wake, socialJetlag, rating, tip } = result;

  return (
    <Page testId="regularity-hero">
      <div className={styles.wide}>
      {intro}
      <div className={styles.rows}>
        <MarginRow
          figure={{ value: sri == null ? "—" : Math.round(sri).toString() }}
          label="Sleep Regularity Index"
          note={
            sri == null
              ? `Needs ${MIN_SRI_PAIRS} back-to-back nights (${sriPairs} so far)`
              : `${Math.round(matchPct!)}% same state 24h later, ${sriPairs} night pairs`
          }
        />
        <MarginRow
          figure={{ blank: true }}
          label={`Rating, ${rating.label}`}
          note={rating.basis === "sri" ? "From SRI" : "From bed/wake variability"}
        />
        <MarginRow
          figure={{ value: socialJetlag ? formatMinutes(socialJetlag.minutes) : "—" }}
          label="Social jetlag"
          note={
            socialJetlag
              ? `Weekend mid-sleep ${formatClock(socialJetlag.weekendMid)} vs weekday ${formatClock(socialJetlag.weekdayMid)}`
              : "Needs both weekday and weekend nights"
          }
        />
        <MarginRow
          figure={{ value: `${result.nights.length}/${result.windowDays}` }}
          label="Nights recorded"
          note="Missing nights are skipped, not scored"
        />
      </div>
      <p className={styles.tip} data-testid="regularity-tip">
        <strong>Tip. </strong>
        {tip}
      </p>

      <Section title="Bedtime to wake, per night" rest="Each bar is one night's in-bed window, steadier bars mean higher regularity">
        <NightRangeChart
          nights={result.nights}
          start={result.start}
          windowDays={result.windowDays}
          medianBed={bedtime.median}
          medianWake={wake.median}
        />
        <Legend />
      </Section>

      <TimingRows title="Bedtime consistency" stats={bedtime} />
      <TimingRows title="Wake-time consistency" stats={wake} />

      <Section title="How this is calculated">
        <Note>
          SRI (Phillips et al., 2017) = 200 × P(match) − 100, where P(match) is the share of 5-minute clock slots
          whose sleep/wake state is the same 24 hours later, compared only across back-to-back nights that both have
          data. 100 is a perfectly repeating schedule; 0 is chance. &quot;Asleep&quot; is Whoop&apos;s in-bed window, so
          brief wakes count as sleep. Social jetlag is the gap between average mid-sleep on weekend nights (waking
          Sat/Sun) and weekday nights. All times are local clock time (a DST night is measured on the clock, so it
          reads an hour longer or shorter). Fewer than 7 nights shows &quot;not enough data&quot;.
        </Note>
      </Section>
      </div>
    </Page>
  );
}
