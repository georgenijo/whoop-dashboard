import {
  DATA_HEALTH_WINDOWS,
  daysBetween,
  type DataHealthSummary,
  type MetricCoverage,
} from "@/lib/analytics/dataHealth";
import Lens from "@/components/coach-ds/Lens";
import MarginRow from "@/components/coach-ds/MarginRow";
import { Empty, Intro, Note, Page, Section } from "@/components/page-kit/Section";
import styles from "./data-health.module.css";

function shortDate(date: string): string {
  return new Date(`${date}T00:00:00Z`).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    timeZone: "UTC",
  });
}

function gapRange(start: string, end: string): string {
  return start === end ? shortDate(start) : `${shortDate(start)}–${shortDate(end)}`;
}

/** An ISO instant in the user's zone, e.g. "Nov 27, 8:14 AM". */
export function formatInstant(iso: string, tz: string): string {
  return new Date(iso).toLocaleString("en-US", {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
    timeZone: tz,
  });
}

const STATUS_TEXT: Record<MetricCoverage["status"], string> = {
  complete: "Complete",
  good: "Good",
  patchy: "Patchy",
  poor: "Sparse",
  none: "No data",
  "not-recorded": "Not recorded",
  activity: "Activity",
};

function cellTitle(m: MetricCoverage, date: string, state: string): string {
  const what =
    state === "present"
      ? m.kind === "activity" ? "workout logged" : "recorded"
      : state === "missing"
        ? "missing"
        : state === "pending"
          ? "not in yet (today)"
          : m.kind === "activity" ? "no workout" : "not recorded";
  return `${m.label}, ${shortDate(date)}: ${what}`;
}

function MetricRow({ m }: { m: MetricCoverage }) {
  const sub =
    m.status === "not-recorded"
      ? "Your device didn't report this metric in this window"
      : m.kind === "activity"
        ? `${m.present} active day${m.present === 1 ? "" : "s"}`
        : m.longestGap
          ? `Longest gap ${m.longestGap.days}d, ${gapRange(m.longestGap.start, m.longestGap.end)}`
          : m.present > 0 ? "No gaps" : "Nothing recorded yet";
  return (
    <li className={styles.row} data-testid={`metric-${m.key}`} data-status={m.status}>
      <div>
        <div className={styles.name}>{m.label}</div>
        <div className={styles.nameSub}>{sub}</div>
      </div>
      <div
        className={styles.strip}
        role="img"
        aria-label={
          m.kind === "activity"
            ? `${m.label}: ${m.present} of ${m.days.length} days had a workout`
            : m.status === "not-recorded"
              ? `${m.label}: not recorded`
              : `${m.label}: ${m.present} of ${m.expected} days recorded`
        }
      >
        {m.days.map((d) => (
          <span
            key={d.date}
            data-state={d.state}
            title={cellTitle(m, d.date, d.state)}
            className={`${styles.cell} ${
              d.state === "present"
                ? m.kind === "activity" ? styles.activity : styles.present
                : styles[d.state]
            }`}
          />
        ))}
      </div>
      <div className={styles.stat}>
        {m.kind === "activity" || m.status === "not-recorded" ? (
          <span className={styles.muted}>{m.kind === "activity" ? `${m.present}/${m.days.length}` : "—"}</span>
        ) : (
          <span>{m.pct === null ? "—" : `${m.pct}%`}</span>
        )}
        <div className={styles.statSub}>
          {m.kind === "activity" || m.status === "not-recorded"
            ? STATUS_TEXT[m.status]
            : `${m.present}/${m.expected} days, ${STATUS_TEXT[m.status]}`}
        </div>
      </div>
    </li>
  );
}

export default function DataHealthView({ summary, tz }: { summary: DataHealthSummary; tz: string }) {
  const { metrics, window, today } = summary;
  const groups = ["Recovery", "Sleep", "Strain"] as const;
  const daily = metrics.filter((m) => m.kind === "daily" && m.status !== "not-recorded");
  const totalMissing = daily.reduce((s, m) => s + m.missing, 0);
  const hasAnyData = metrics.some((m) => m.present > 0);
  const staleDays = summary.latestDataDate ? daysBetween(summary.latestDataDate, today) : null;
  const gappy = daily.filter((m) => m.missing > 0);
  const midIdx = Math.floor(summary.dates.length / 2);

  return (
    <Page testId="data-health-hero">
      <Intro
        lens={
          <Lens
            label="Coverage window"
            selected={String(window)}
            options={DATA_HEALTH_WINDOWS.map((w) => ({ value: String(w), label: `${w} days`, href: `/data-health?window=${w}` }))}
          />
        }
      >
        How complete your Whoop data is over the last {window} days ({shortDate(summary.start)}–{shortDate(today)})
      </Intro>

      <div className={styles.kpis}>
        <div data-testid="overall-pct">
          <MarginRow
            figure={{ value: summary.overallPct === null ? "—" : String(summary.overallPct), unit: summary.overallPct === null ? undefined : "%" }}
            label="Core coverage"
            note="Recovery, sleep and strain days recorded"
          />
        </div>
        <MarginRow figure={{ value: String(totalMissing) }} label="Missing metric-days" note={`Across ${daily.length} daily metrics`} />
        <div data-testid="newest-data">
          <MarginRow
            figure={{ value: summary.latestDataDate ? shortDate(summary.latestDataDate) : "—" }}
            label="Newest data"
            note={
              staleDays === null
                ? "No Whoop data yet"
                : staleDays === 0
                  ? "Up to date (today)"
                  : `${staleDays} day${staleDays === 1 ? "" : "s"} ago`
            }
          />
        </div>
        <MarginRow figure={{ value: String(summary.warningTotal) }} label="Data warnings" note="Duplicate or overlapping sleeps" />
      </div>

      <Section
        title={`Coverage, ${window} days`}
        rest="One cell per day, oldest on the left. Today stays dashed until its data arrives."
        testId="coverage-card"
      >
        {!hasAnyData ? (
          <Empty title="No Whoop data in this window">
            Connect Whoop or run a sync from Settings; coverage fills in as days arrive.
          </Empty>
        ) : (
          <>
            {groups.map((g) => (
              <section key={g} aria-label={`${g} metrics`}>
                <h3 className={styles.groupLabel}>{g}</h3>
                <ul className={styles.rows}>
                  {metrics.filter((m) => m.group === g).map((m) => (
                    <MetricRow key={m.key} m={m} />
                  ))}
                </ul>
              </section>
            ))}
            <div className={styles.axis} aria-hidden>
              <span>{shortDate(summary.dates[0])}</span>
              <span>{shortDate(summary.dates[midIdx])}</span>
              <span>Today</span>
            </div>
            <div className={styles.legend}>
              <span><i className={`${styles.swatch} ${styles.present}`} />Recorded</span>
              <span><i className={`${styles.swatch} ${styles.missing}`} />Missing</span>
              <span><i className={`${styles.swatch} ${styles.activity}`} />Workout day</span>
              <span><i className={`${styles.swatch} ${styles.idle}`} />Rest day or not recorded</span>
            </div>
          </>
        )}
      </Section>

      <Section
        title="What missing data affects"
        rest="Features that need a minimum amount of history, and what gaps do to the rest"
        testId="affects-card"
      >
        {summary.requirements.length > 0 && (
          <ul className={styles.list} data-testid="requirements">
            {summary.requirements.map((r) => (
              <li key={r.key} data-met={r.met ? "yes" : "no"}>
                <div className={styles.itemHead}>
                  <span>{r.feature}</span>
                  <span className={styles.meta}>
                    {r.have}/{r.need} days, last {r.lookbackDays}d, {r.met ? "Ready" : "Needs more data"}
                  </span>
                </div>
                <p className={styles.detail}>{r.explanation}</p>
              </li>
            ))}
          </ul>
        )}
        {gappy.length > 0 ? (
          <ul className={styles.list} data-testid="gap-effects">
            {gappy.map((m) => (
              <li key={m.key}>
                <div className={styles.itemHead}>
                  <span>{m.label}</span>
                  <span className={styles.meta}>{m.missing} missing day{m.missing === 1 ? "" : "s"}</span>
                </div>
                <p className={styles.detail}>{m.affects}</p>
              </li>
            ))}
          </ul>
        ) : (
          hasAnyData && <Note>No missing days in this window, every trend has full data.</Note>
        )}
        {!hasAnyData && summary.requirements.length === 0 && (
          <Note>Once data arrives, this lists what each gap affects.</Note>
        )}
      </Section>

      <Section
        title="Duplicates and overlaps"
        rest="Same rules the charts use: one main sleep per day (the longest), naps kept separate"
        testId="warnings-card"
      >
        {summary.warnings.length === 0 ? (
          <Note>No duplicate or overlapping sleeps in this window.</Note>
        ) : (
          <>
            <ul className={styles.list}>
              {summary.warnings.map((w, i) => (
                <li key={`${w.kind}-${w.date}-${i}`} data-kind={w.kind}>
                  <div className={styles.itemHead}>
                    <span>{w.title}</span>
                    <span className={styles.meta}>{shortDate(w.date)}</span>
                  </div>
                  <p className={styles.detail}>{w.detail}</p>
                </li>
              ))}
            </ul>
            {summary.warningTotal > summary.warnings.length && (
              <Note>
                Showing the newest {summary.warnings.length} of {summary.warningTotal}.
              </Note>
            )}
          </>
        )}
      </Section>

      <Section title="Last sync by source" rest="From your recent sync history" testId="sync-card">
        {summary.sync.length === 0 ? (
          <Note>
            No sync history recorded.
            {summary.latestDataDate ? ` Your newest data is from ${shortDate(summary.latestDataDate)}.` : ""}
          </Note>
        ) : (
          <ul className={styles.list}>
            {summary.sync.map((s) => (
              <li key={s.source} data-source={s.source}>
                <div className={styles.itemHead}>
                  <span>{s.label}</span>
                  <span className={styles.meta}>
                    {s.failing ? "Last attempt failed" : s.lastOkAt ? "OK" : "Never succeeded"}
                  </span>
                </div>
                <p className={styles.detail}>
                  {s.lastOkAt ? `Last success ${formatInstant(s.lastOkAt, tz)}` : "No successful sync yet"}
                  {s.failing && s.lastErrorAt ? `, failed ${formatInstant(s.lastErrorAt, tz)}: ${s.failing}` : ""}
                </p>
              </li>
            ))}
          </ul>
        )}
      </Section>

      <Note>
        A day counts as recorded when Whoop scored it. Days are your local calendar days ({tz}). Nothing here changes
        your data, it only reads what is already synced.
      </Note>
    </Page>
  );
}
