import Link from "next/link";
import type { ReactNode } from "react";
import styles from "./coach-ds.module.css";

/** What sits in the fixed left column of a row. */
export type MarginRowFigure =
  /** A measurement with an optional unit in ink2 ("6.1" "h"). A lone "—" is a quiet dash. */
  | { value: string; unit?: string }
  /** A date such as "Dec 3", for logs and thread lists. */
  | { date: string }
  /** An empty column, for a day's later rows in a log: the label keeps the baseline. */
  | { blank: true };

export type MarginRowProps = {
  figure: MarginRowFigure;
  label: string;
  note?: string | null;
  /** A hard session (strain 10 and up): the label is bold. */
  emphasized?: boolean;
  /** A quiet row (an easy session, or something that has not happened yet): regular weight. */
  quiet?: boolean;
  /** Run rows set the label in the run color. */
  tone?: "run";
  /** Words after the label in regular weight ("Longest run yet"). */
  labelSuffix?: string;
  /** Quiet tabular metadata at the row's trailing edge on the label's line ("strain 18.3"). */
  trailing?: string;
  /** A navigation row in a Settings-style list shows a trailing chevron. */
  chevron?: boolean;
  /** The row's series is the one in front on the ground: a small ink dot after the label. */
  marked?: boolean;
  /** The row is the current one in a list (the open thread): `aria-current`. */
  current?: boolean;
  /** Makes the row a link. */
  href?: string;
  /** Makes the row a button. */
  onClick?: () => void;
  className?: string;
};

function figureCell(figure: MarginRowFigure): ReactNode {
  if ("blank" in figure) return <span className={`${styles.figure} ${styles.figureBlank}`} aria-hidden="true">0</span>;
  if ("date" in figure) return <span className={styles.figure}>{figure.date}</span>;
  const missing = figure.value === "—";
  return (
    <span className={`${styles.figure} ${missing ? styles.figureMissing : ""}`}>
      {figure.value}
      {figure.unit ? <span className={styles.unit}>{figure.unit}</span> : null}
    </span>
  );
}

/**
 * A figure in the margin and the words beside it. The only row of the design
 * system: no separator, background or icon, and a trailing chevron only where
 * the caller says it is a Settings-style navigation row. The figure sits in a
 * left column at least `--figure-column` wide (96px; 92px on a phone) that
 * grows to fit a longer figure rather than letting it run under the label; the
 * label and note beside it align on the figure's first baseline. At least 58px
 * tall.
 *
 * Several sessions of one sport on one day collapse into one row ("Two runs,
 * 7.21 mi") in the caller.
 */
export default function MarginRow({
  figure,
  label,
  note,
  emphasized = false,
  quiet = false,
  tone,
  labelSuffix,
  trailing,
  chevron = false,
  marked = false,
  current = false,
  href,
  onClick,
  className,
}: MarginRowProps) {
  const interactive = Boolean(href || onClick);
  const labelClass = [
    styles.label,
    emphasized ? styles.labelEmphasized : quiet ? styles.labelQuiet : "",
    tone === "run" ? styles.labelRun : "",
  ]
    .filter(Boolean)
    .join(" ");
  const rootClass = [styles.row, interactive ? styles.rowInteractive : "", className ?? ""].filter(Boolean).join(" ");

  const body = (
    <>
      {figureCell(figure)}
      <span className={styles.words}>
        <span className={styles.firstLine}>
          <span className={labelClass}>
            {label}
            {labelSuffix ? <span className={styles.labelSuffix}> {labelSuffix}</span> : null}
            {marked ? <span className={styles.labelMark} aria-hidden="true" data-testid="row-mark" /> : null}
          </span>
          {trailing ? <span className={styles.trailing}>{trailing}</span> : null}
        </span>
        {note ? <span className={styles.note}>{note}</span> : null}
      </span>
      {chevron ? (
        <span className={styles.chevron} aria-hidden="true">
          ›
        </span>
      ) : null}
    </>
  );

  if (href) {
    return (
      <Link href={href} className={rootClass} aria-current={current ? "true" : undefined}>
        {body}
      </Link>
    );
  }
  if (onClick) {
    return (
      <button type="button" className={rootClass} onClick={onClick} aria-current={current ? "true" : undefined}>
        {body}
      </button>
    );
  }
  return (
    <div className={rootClass} aria-current={current ? "true" : undefined}>
      {body}
    </div>
  );
}
