import Link from "next/link";
import MarginRow from "@/components/coach-ds/MarginRow";
import { Empty, Intro, Page, Section } from "@/components/page-kit/Section";
import type {
  AlertSeverity,
  CheckStatus,
  HealthAlert,
  HealthAlertsResult,
} from "@/lib/analytics/healthAlerts";
import styles from "./alerts.module.css";

// Health Alerts center (HEALTH_ALERTS=1). Presentational only: the page hands
// it the computed result. No client hooks, so it renders on the server.

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

/** "Nov 24" from "2026-11-24" without touching any runtime timezone. */
export function shortDate(date: string): string {
  return `${MONTHS[Number(date.slice(5, 7)) - 1]} ${Number(date.slice(8, 10))}`;
}

const SEVERITY_LABEL: Record<AlertSeverity, string> = { act: "Act", watch: "Watch", info: "Info" };

const CHECK_TEXT: Record<CheckStatus, string> = {
  flagged: "flagged",
  clear: "clear",
  insufficient: "not enough data",
  covered: "in illness alert",
};

function sinceText(a: HealthAlert): string | null {
  if (a.since && a.days != null) {
    return a.days <= 1 ? `since ${shortDate(a.since)}` : `since ${shortDate(a.since)}, ${a.days} days`;
  }
  if (a.days != null) return `last ${a.days} days`;
  return null;
}

/** An alert: its severity as the figure (a word, not a color), what it found, what usually helps, where to look. */
function AlertRow({ alert }: { alert: HealthAlert }) {
  const since = sinceText(alert);
  return (
    <li className={styles.alert} data-alert={alert.kind} data-severity={alert.severity}>
      <MarginRow
        figure={{ value: SEVERITY_LABEL[alert.severity] }}
        label={alert.title}
        note={alert.detail}
        emphasized={alert.severity === "act"}
      />
      <p className={styles.help}>
        <span>What usually helps: </span>
        {alert.help}
      </p>
      <p className={styles.help}>
        {since ? `${since}. ` : null}
        <Link href={alert.href} className={styles.link}>
          See the chart
        </Link>
      </p>
    </li>
  );
}

export default function HealthAlertsView({ result }: { result: HealthAlertsResult }) {
  const { alerts, checks, asOf } = result;
  const clearCount = checks.filter((c) => c.status === "clear").length;

  return (
    <Page>
      <Intro>
        {asOf ? `Based on data through ${shortDate(asOf)}` : "No Whoop data yet"}, fixed rules against your own
        baselines, guidance, not medical advice
      </Intro>

      {alerts.length === 0 ? (
        <Empty title="Nothing to flag" testId="alerts-empty">
          {clearCount} of {checks.length} checks are within your usual range.
        </Empty>
      ) : (
        <ul aria-label="Health alerts" className={styles.list}>
          {alerts.map((a) => (
            <AlertRow key={a.kind} alert={a} />
          ))}
        </ul>
      )}

      <Section title="Checks">
        <ul aria-label="Checks" className={styles.checks}>
          {checks.map((c) => (
            <li key={c.kind} data-check={c.kind} className={styles.check}>
              <span>{c.label}</span>
              <span className={c.status === "flagged" ? styles.flagged : styles.status}>{CHECK_TEXT[c.status]}</span>
            </li>
          ))}
        </ul>
      </Section>
    </Page>
  );
}
