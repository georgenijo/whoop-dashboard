import styles from "./coach-ds.module.css";

/**
 * "November 23 to 29", then one sentence of totals (a semibold clause, then
 * plain), then a quiet recovery and sleep line.
 */
export default function WeekHeading({
  title,
  lead,
  rest,
  quiet,
  level = 2,
}: {
  /** "November 23 to 29" (see `weekTitle`). */
  title: string;
  /** The semibold clause of the totals sentence ("3 runs, 14.2 mi."). */
  lead?: string;
  /** What follows the clause, plain. */
  rest?: string;
  /** The quiet line under it, in ink2. */
  quiet?: string;
  level?: 2 | 3;
}) {
  const Heading = level === 2 ? "h2" : "h3";
  return (
    <header className={styles.weekHeading}>
      <Heading className={styles.weekTitle}>{title}</Heading>
      {lead || rest ? (
        <p className={styles.weekSentence}>
          {lead ? <strong>{lead}</strong> : null}
          {lead && rest ? " " : null}
          {rest}
        </p>
      ) : null}
      {quiet ? <p className={styles.weekQuiet}>{quiet}</p> : null}
    </header>
  );
}
