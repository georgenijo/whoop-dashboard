import type { ReactNode } from "react";
import WeekHeading from "@/components/coach-ds/WeekHeading";
import styles from "./page-kit.module.css";

/**
 * A titled part of a utility page: a heading, what it is in one plain line,
 * an optional control on the trailing edge (a `Lens`), then its rows. No card,
 * no border, no dot before the title.
 */
export function Section({
  id,
  testId,
  title,
  lead,
  rest,
  quiet,
  aside,
  children,
}: {
  id?: string;
  testId?: string;
  title: string;
  lead?: string;
  rest?: string;
  quiet?: string;
  aside?: ReactNode;
  children?: ReactNode;
}) {
  return (
    <section className={styles.section} id={id} aria-label={title} data-testid={testId}>
      <div className={styles.head}>
        <WeekHeading title={title} lead={lead} rest={rest} quiet={quiet} />
        {aside ? <div className={styles.aside}>{aside}</div> : null}
      </div>
      {children}
    </section>
  );
}

/** The page: one column on the same two text edges as the title above it. */
export function Page({ children, testId }: { children: ReactNode; testId?: string }) {
  return (
    <div className={styles.page} data-testid={testId}>
      {children}
    </div>
  );
}

/** A plain sentence of explanation, in ink2. */
export function Note({ children, testId }: { children: ReactNode; testId?: string }) {
  return (
    <p className={styles.note} data-testid={testId}>
      {children}
    </p>
  );
}

/** The one thing a page says when there is nothing to show yet. */
export function Empty({ title, children, testId }: { title: string; children?: ReactNode; testId?: string }) {
  return (
    <div className={styles.empty} data-testid={testId}>
      <p className={styles.emptyTitle}>{title}</p>
      {children ? <p className={styles.note}>{children}</p> : null}
    </div>
  );
}

/**
 * The opening of a page whose title is already in the bar above: one plain
 * sentence of what the page shows, the range as a `Lens` under it, then any
 * explanation. Does not repeat the page's title.
 */
export function Intro({ children, lens, testId }: { children: ReactNode; lens?: ReactNode; testId?: string }) {
  return (
    <header className={styles.intro} data-testid={testId}>
      <p className={styles.introText}>{children}</p>
      {lens ? <div className={styles.introLens}>{lens}</div> : null}
    </header>
  );
}
