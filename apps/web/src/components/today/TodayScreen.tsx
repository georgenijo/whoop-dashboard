import Link from "next/link";
import type { ReactNode } from "react";
import { InkCapsule } from "@/components/coach-ds/InkCapsule";
import MarginRow from "@/components/coach-ds/MarginRow";
import {
  averageLabel,
  dateLine,
  hero as heroCopy,
  hrvRow,
  landformEnd,
  landformStart,
  recoveryFill,
  rhrRow,
  sleepRow,
  stepsRow,
  strainRow,
  workoutRow,
  type TodayRow,
} from "@/lib/coach-ds/today-copy";
import type { TodayPageData } from "@/lib/today-page";
import TodayGround from "./TodayGround";
import styles from "./today.module.css";

function Row({ row, href }: { row: TodayRow; href: string }) {
  return <MarginRow figure={row.figure} label={row.label} note={row.note} href={href} />;
}

/**
 * Today, drawn from plain values. The one focal point is the recovery figure;
 * the rest is `MarginRow`s, one `InkCapsule` and the month as a landform.
 *
 * Two pages when the page is wide (hero and caption on the left, rows and the
 * capsule on the right, the ground under the left page), one column when it is
 * not (the rows scroll above a fixed ground).
 */
export default function TodayScreen({
  data,
  dayDetailEnabled,
  nudge,
}: {
  data: TodayPageData;
  /** `/day` 404s unless DAY_DETAIL is on, so the earlier-days row needs it. */
  dayDetailEnabled: boolean;
  /** A quiet line under the date (finish setup, reconnect Whoop). */
  nudge?: ReactNode;
}) {
  const { facts, context, workouts, landform } = data;
  const hero = heroCopy(facts, context);

  if (data.needsMainDevice) {
    // MULTI_DEVICE, no main device: nothing to show yet, so say so and offer the one next step.
    return (
      <div className={`ds-today ${styles.today}`} data-testid="today-choose-device">
        <div className={styles.pages}>
          <section className={styles.left} aria-label="Choose your main device">
            <h1 className={styles.title}>Today</h1>
            <p className={styles.date}>{dateLine(data.today)}</p>
            <div className={styles.hero}>
              <div className={styles.caption}>
                <p>
                  <strong>Choose your main device.</strong> It supplies your sleep, recovery, HRV and resting
                  heart rate. Connect Whoop or Garmin here, or Apple Health from the Coach app on your iPhone.
                </p>
              </div>
            </div>
          </section>
          <section className={styles.right} aria-label="Set up">
            <div className={styles.actions}>
              <InkCapsule title="Choose your device" href="/settings#devices" />
            </div>
          </section>
        </div>
        <div className={styles.ground} />
      </div>
    );
  }

  return (
    <div className={`ds-today ${styles.today}`} data-testid="today">
      <div className={styles.pages}>
        <section className={styles.left} aria-label="Recovery">
          <h1 className={styles.title}>Today</h1>
          <p className={styles.date}>{dateLine(data.today)}</p>
          {nudge}

          <div className={styles.hero}>
            {hero.hasReading ? (
              <Link
                href={hero.isVitals ? "/history/hrv" : "/history/recovery"}
                className={styles.heroFigure}
                aria-label={
                  hero.isVitals
                    ? `${hero.lead} Opens history`
                    : `Recovery, ${hero.figure} percent. Opens recovery history`
                }
              >
                <span className={styles.heroNumber}>{hero.figure}</span>
                <span className={styles.heroUnit} aria-hidden="true">
                  {hero.unit ?? "%"}
                </span>
              </Link>
            ) : (
              <p className={styles.heroFigure} aria-label="Recovery, no reading yet">
                <span className={`${styles.heroNumber} ${styles.heroDash}`} aria-hidden="true">
                  –
                </span>
              </p>
            )}
            <div className={styles.caption} data-testid="hero-caption">
              <p>
                <strong>{hero.lead}</strong>
                {hero.rest ? ` ${hero.rest}` : null}
              </p>
              {hero.quiet ? <p className={styles.quiet}>{hero.quiet}</p> : null}
              {hero.note ? (
                <p className={styles.quiet} data-testid="hero-note">
                  {hero.note}
                </p>
              ) : null}
            </div>
          </div>
        </section>

        <section className={styles.right} aria-label="Today in numbers">
          <div className={styles.rows}>
            <Row row={sleepRow(facts)} href="/history/sleep" />
            <Row row={hrvRow(facts)} href="/history/hrv" />
            <Row row={rhrRow(facts)} href="/history/rhr" />
            <Row row={strainRow(facts)} href="/history/strain" />
            <Row row={stepsRow(facts)} href="/history/steps" />
            {workouts.length === 0 ? (
              // Said once, on the text edge, after a gap: not a note in the label column.
              <p className={styles.noWorkouts}>No workouts yet today</p>
            ) : (
              workouts.map((w) => {
                const { row, hard } = workoutRow(w, context);
                return (
                  <MarginRow
                    key={row.id}
                    figure={row.figure}
                    label={row.label}
                    note={row.note}
                    emphasized={hard}
                    href={`/workouts/${encodeURIComponent(w.id)}`}
                  />
                );
              })
            )}
            {dayDetailEnabled ? (
              <Link href="/day" className={styles.earlier}>
                Yesterday and earlier days <span aria-hidden="true">›</span>
              </Link>
            ) : null}
          </div>
          <div className={styles.actions}>
            {/* Coach has no prefilled-prompt entry yet: the capsule opens the newest thread. */}
            <InkCapsule title="Review with Coach" href="/coach" />
          </div>
        </section>
      </div>

      <TodayGround
        samples={landform.samples}
        readings={landform.readings}
        average={facts.recoveryAverage}
        averageLabel={averageLabel(facts.recoveryAverage)}
        startLabel={landformStart(data.today)}
        endLabel={landformEnd(facts)}
        fill={recoveryFill(facts.score)}
      />
    </div>
  );
}

/**
 * What the page shows while its readings load: the title and the day, and the
 * room the rest will take. No figure, no sentence: nothing claims a reading is
 * missing before it has been looked for.
 */
export function TodayFallback({ day }: { day: string }) {
  return (
    <div className={`ds-today ${styles.today}`} data-testid="today-loading" aria-busy="true">
      <div className={styles.pages}>
        <section className={styles.left}>
          <h1 className={styles.title}>Today</h1>
          <p className={styles.date}>{dateLine(day)}</p>
        </section>
      </div>
      <div className={styles.ground} />
    </div>
  );
}
