// Server-rendered markup for /compare. No "use client": the picker is a plain
// GET <form> and preset links, so the page needs no client JS of its own.
import {
  formatChange,
  formatRange,
  formatValue,
  sparklinePaths,
  type MetricComparison,
  type PresetKey,
  type ResolvedComparison,
} from "@/lib/analytics/comparePeriods";
import Lens from "@/components/coach-ds/Lens";
import { Intro, Page } from "@/components/page-kit/Section";
import styles from "./compare.module.css";

const ARROWS = { up: "↑", down: "↓", flat: "→" } as const;

const VERDICT_TEXT: Record<MetricComparison["verdict"], string> = {
  better: "better",
  worse: "worse",
  same: "about the same",
  changed: "changed",
  "no-data": "not enough data",
};

const SPARK_W = 96;
const SPARK_H = 28;

/** Both periods day by day: A solid ink, B dashed ink2. */
function Sparkline({ row }: { row: MetricComparison }) {
  const paths = sparklinePaths(row.a.series, row.b.series, SPARK_W, SPARK_H);
  return (
    <svg
      className={styles.spark}
      viewBox={`0 0 ${SPARK_W} ${SPARK_H}`}
      width={SPARK_W}
      height={SPARK_H}
      role="img"
      aria-label={`${row.def.label} daily values, period A over period B`}
    >
      {paths.b && <path d={paths.b} className={styles.sparkB} data-series="b" />}
      {paths.a && <path d={paths.a} className={styles.sparkA} data-series="a" />}
    </svg>
  );
}

function MetricRow({ row }: { row: MetricComparison }) {
  const { def } = row;
  const unit = def.unit ? <span className={styles.unit}>{def.unit}</span> : null;
  const pct =
    row.changePct != null && row.verdict !== "same" && Number.isFinite(row.changePct)
      ? ` (${row.changePct > 0 ? "+" : "−"}${Math.abs(row.changePct).toFixed(0)}%)`
      : "";
  return (
    <li className={styles.row} data-metric={def.key} data-verdict={row.verdict}>
      <div className={styles.figure} data-side="a">
        {formatValue(def, row.a.value)}
        {row.a.value != null && unit}
      </div>
      <div className={styles.words}>
        <div className={styles.label}>{def.label}</div>
        <div className={styles.note}>
          <span data-side="b">
            B {formatValue(def, row.b.value)}
            {row.b.value != null && def.unit ? `${def.unit === "%" ? "" : " "}${def.unit}` : ""}
          </span>
          {". "}
          {row.direction && (
            <span className={styles.arrow} aria-hidden>
              {ARROWS[row.direction]}
            </span>
          )}
          <span>{row.verdict === "no-data" ? "—" : `${formatChange(def, row.change)}${pct}`}</span>
          {", "}
          <span className={styles.verdict}>{VERDICT_TEXT[row.verdict]}</span>
        </div>
        <div className={styles.note}>
          {row.a.scoredDays} / {row.b.scoredDays} days scored
        </div>
      </div>
      <Sparkline row={row} />
    </li>
  );
}

export default function CompareView({
  resolved,
  rows,
  today,
  presets,
}: {
  resolved: ResolvedComparison;
  rows: MetricComparison[];
  today: string;
  presets: { key: PresetKey; label: string }[];
}) {
  const { a, b } = resolved;
  return (
    <Page>
      <Intro
        lens={
          <Lens
            label="Comparison presets"
            selected={resolved.preset ?? ""}
            options={presets.map((p) => ({ value: p.key, label: p.label, href: `/compare?preset=${p.key}` }))}
          />
        }
      >
        Averages per scored day; workouts as per-week rates. Small changes inside each metric&apos;s noise band read
        as &ldquo;about the same&rdquo;.
      </Intro>

      <form method="get" action="/compare" className={styles.form}>
        <fieldset className={styles.fs}>
          <legend>Period A</legend>
          <label>
            From <input type="date" name="a_from" defaultValue={a.from} max={today} required />
          </label>
          <label>
            To <input type="date" name="a_to" defaultValue={a.to} max={today} required />
          </label>
        </fieldset>
        <fieldset className={styles.fs}>
          <legend>Period B</legend>
          <label>
            From <input type="date" name="b_from" defaultValue={b.from} max={today} required />
          </label>
          <label>
            To <input type="date" name="b_to" defaultValue={b.to} max={today} required />
          </label>
        </fieldset>
        <button type="submit" className={styles.submit}>
          Compare
        </button>
      </form>

      {resolved.errors.length > 0 && (
        <div className={styles.errors} role="alert">
          <strong>Showing the default comparison instead:</strong>
          <ul>
            {resolved.errors.map((e) => (
              <li key={e}>{e}</li>
            ))}
          </ul>
        </div>
      )}
      {resolved.notes.length > 0 && (
        <ul className={styles.notes} aria-label="Notes">
          {resolved.notes.map((n) => (
            <li key={n}>{n}</li>
          ))}
        </ul>
      )}

      <section className={styles.table} aria-label="Comparison">
        <p className={styles.periods}>
          <strong>A</strong> {formatRange(a)}, {a.days} days. <strong>B</strong> {formatRange(b)}, {b.days} days.
        </p>
        <ul className={styles.rows}>
          {rows.map((r) => (
            <MetricRow key={r.def.key} row={r} />
          ))}
        </ul>
      </section>
    </Page>
  );
}
