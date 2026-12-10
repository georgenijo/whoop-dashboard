import type { ReactNode } from "react";
import { InkCapsule } from "@/components/coach-ds/InkCapsule";
import MarginRow from "@/components/coach-ds/MarginRow";
import { recoveryFill } from "@/lib/coach-ds/today-copy";
import { buildOnRows, savedNote, sessionCount } from "@/lib/plans/guidance";
import type { PlansPageData } from "@/lib/plans/page-data";
import PlansGround from "./PlansGround";
import styles from "./plans.module.css";

/** "By Coach, active, updated Nov 2": who made it leads; the session count is the row's figure. */
const rowNote = savedNote;

/**
 * Plans, drawn from plain values. The hero is today's guidance, one sentence
 * that accounts for yesterday's strain and last night's sleep; saved plans are
 * rows on the right, or, with none, what a plan would build on.
 */
export default function PlansScreen({ data, nudge }: { data: PlansPageData; nudge?: ReactNode }) {
  const { hero, plans, buildContext, distanceUnit, week, score } = data;
  const scheduled = data.scheduledWorkouts ?? [];
  const buildOn = buildContext ? buildOnRows(buildContext, distanceUnit) : [];

  return (
    <div className={`ds-plans ${styles.plans}`} data-testid="plans">
      <div className={styles.pages}>
        <section className={styles.left} aria-label="Guidance for today">
          <h1 className={styles.title}>Plans</h1>
          <p className={styles.titleNote}>Guided by your recovery</p>
          {nudge}
          <div className={styles.hero}>
            <p className={styles.sentence} data-testid="plans-sentence">
              {hero.sentence}
            </p>
            <p className={styles.caption} data-testid="plans-caption">
              <strong>{hero.lead}</strong>
              {hero.rest ? ` ${hero.rest}` : null}
            </p>
          </div>
          <div className={styles.actions}>
            <InkCapsule title={plans.length === 0 ? "Plan with Coach" : "Adjust with Coach"} href="/coach" />
          </div>
        </section>

        <section className={styles.right} aria-label={plans.length === 0 ? "What a plan would build on" : "Saved plans"}>
          {plans.length > 0 ? (
            <div className={styles.rows}>
              {plans.map((plan) => (
                <MarginRow
                  key={plan.id}
                  figure={{ value: String(sessionCount(plan)), unit: sessionCount(plan) === 1 ? "session" : "sessions" }}
                  label={plan.title}
                  note={rowNote(plan)}
                  chevron
                  href={`/plans?plan=${plan.id}`}
                />
              ))}
            </div>
          ) : (
            <>
              <p className={styles.emptyLead}>No plans yet</p>
              <p className={styles.emptyNote}>
                {buildOn.length > 0
                  ? "Ask Coach for one. It would build on your running so far."
                  : "Ask Coach for one. It will show up here."}
              </p>
              {buildOn.length > 0 ? (
                <div className={styles.buildOn}>
                  {buildOn.map((row) => (
                    <MarginRow key={row.id} figure={row.figure} label={row.label} note={row.note} />
                  ))}
                </div>
              ) : null}
            </>
          )}
          {scheduled.length > 0 ? (
            <div className={styles.scheduled} data-testid="plans-scheduled">
              <p className={styles.emptyLead}>On your watch</p>
              <div className={styles.rows}>
                {scheduled.map((w) => (
                  <MarginRow key={w.id} figure={{ date: w.dateLabel }} label={w.name} note={w.note} quiet={w.tone === "pending"} />
                ))}
              </div>
            </div>
          ) : null}
        </section>
      </div>

      {week ? (
        <PlansGround
          samples={week.samples}
          days={week.days}
          readings={week.readings}
          average={week.average}
          averageLabel={`Average, ${Math.round(week.average)}`}
          startLabel={week.startLabel}
          endLabel={week.endLabel}
          fill={recoveryFill(score)}
          ariaLabel={`Recovery over the last week. Average, ${Math.round(week.average)}, from ${week.startLabel} to ${week.endLabel}`}
        />
      ) : null}
    </div>
  );
}
