import Link from "next/link";
import type { CSSProperties, ReactNode } from "react";
import styles from "./screen.module.css";

/**
 * The two-page screen of the design system, after Today: a title (and its
 * lens) and a hero on the left page, rows on the right page, the ground under
 * the left page. On a narrow pane it is one column that scrolls above a ground
 * fixed to the bottom. The page draws its own title, so the top bar is absent
 * (see `isScreenPath` in `TopBar`).
 */
export function Screen({
  title,
  subtitle,
  lens,
  back,
  hero,
  below,
  rows,
  actions,
  ground,
  testId,
}: {
  title: string;
  /** The line under the title (a date). */
  subtitle?: string;
  /** Filter and range as words under the title. */
  lens?: ReactNode;
  /** A quiet link above the title ("Activity"). */
  back?: { href: string; label: string };
  hero: ReactNode;
  /** Under the hero on the left page (a link). */
  below?: ReactNode;
  /** The right page, as rows and groups of rows; scrolls above the actions. */
  rows: ReactNode;
  /** The one primary action, pinned under the rows. */
  actions?: ReactNode;
  ground?: ReactNode;
  testId?: string;
}) {
  return (
    <div className={`ds-screen ${styles.screen}`} data-testid={testId}>
      <div className={styles.pages}>
        <section className={styles.left}>
          {back ? (
            <Link href={back.href} className={styles.back}>
              <span aria-hidden="true">‹&nbsp;</span>
              {back.label}
            </Link>
          ) : null}
          <h1 className={styles.title}>{title}</h1>
          {subtitle ? <p className={styles.date}>{subtitle}</p> : null}
          {lens ? <div className={styles.lens}>{lens}</div> : null}
          {hero}
          {below}
        </section>
        <section className={styles.right}>
          <div className={`${styles.rows} ${styles.rowsScroll}`}>{rows}</div>
          {actions ? <div className={styles.actions}>{actions}</div> : null}
        </section>
      </div>
      {ground ?? <div className={styles.ground} />}
    </div>
  );
}

/** The hero figure with its caption: a semibold clause, the rest plain, then a quiet line in ink2. */
export function Hero({
  figure,
  unit,
  lead,
  rest,
  quiet,
  href,
  ariaLabel,
}: {
  figure: string;
  unit?: string | null;
  lead: string;
  rest?: string | null;
  quiet?: string | null;
  /** Makes the figure a link (a metric's history). */
  href?: string;
  ariaLabel?: string;
}) {
  const body = (
    <>
      <span className={styles.heroNumber}>{figure}</span>
      {unit ? (
        <span className={styles.heroUnit} aria-hidden="true">
          {unit}
        </span>
      ) : null}
    </>
  );
  // Width in digits, so a long figure can step down on a phone; the unit is 42% of the figure.
  const fit = { "--hero-chars": figure.length + (unit ? unit.length * 0.42 : 0) } as CSSProperties;
  return (
    <div className={styles.hero}>
      {href ? (
        <Link href={href} className={styles.heroFigure} style={fit} aria-label={ariaLabel}>
          {body}
        </Link>
      ) : (
        <p className={styles.heroFigure} style={fit} aria-label={ariaLabel ?? `${figure}${unit ? ` ${unit}` : ""}`}>
          {body}
        </p>
      )}
      <div className={styles.caption} data-testid="hero-caption">
        <p>
          <strong>{lead}</strong>
          {rest ? ` ${rest}` : null}
        </p>
        {quiet ? <p className={styles.quiet}>{quiet}</p> : null}
      </div>
    </div>
  );
}

/** A quiet text link under the hero ("Year in review ›"). */
export function ScreenLink({ href, children }: { href: string; children: ReactNode }) {
  return (
    <Link href={href} className={styles.link}>
      {children} <span aria-hidden="true">›</span>
    </Link>
  );
}

/** A group of rows with a heading, set apart by a gap. */
export function Group({ children }: { children: ReactNode }) {
  return <div className={styles.group}>{children}</div>;
}

/** One quiet sentence on the text edge ("No workouts yet today"). */
export function QuietNote({ children }: { children: ReactNode }) {
  return <p className={styles.note}>{children}</p>;
}

/** The fixed ground of a screen, for a ground that is not a landform (a run's heart-rate curve). */
export function GroundFrame({ children }: { children: ReactNode }) {
  return <div className={styles.ground}>{children}</div>;
}
