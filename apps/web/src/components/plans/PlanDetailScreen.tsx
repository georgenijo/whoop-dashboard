"use client";

import Link from "next/link";
import { useState } from "react";
import { InkCapsule } from "@/components/coach-ds/InkCapsule";
import MarginRow from "@/components/coach-ds/MarginRow";
import type { DistanceUnit } from "@/lib/coach/distance-unit";
import type { WorkoutPlan } from "@/lib/db/plans";
import {
  dayNote,
  exerciseRow,
  hasDetails,
  planRamp,
  provenance,
  sessionNumbers,
  sessionSummary,
  type PlanBuildContext,
} from "@/lib/plans/guidance";
import PlansGround from "./PlansGround";
import styles from "./plans.module.css";

/**
 * One plan: its days on the left, the selected day's exercises on the right,
 * on one column the exercises under the days. Read only; changing a plan is a
 * conversation with Coach. A running plan has the weekly distance it builds on
 * standing under it.
 */
export default function PlanDetailScreen({
  plan,
  buildContext,
  distanceUnit,
}: {
  plan: WorkoutPlan;
  buildContext: PlanBuildContext | null;
  distanceUnit: DistanceUnit;
}) {
  const { days, why } = plan.plan;
  const numbers = sessionNumbers(days);
  const sessions = numbers.filter((n) => n !== null).length;
  const firstWithDetails = days.findIndex(hasDetails);
  const [selected, setSelected] = useState(firstWithDetails === -1 ? 0 : firstWithDetails);
  const day = days[selected];
  const ramp = planRamp(plan, buildContext, distanceUnit);

  return (
    <div className={`ds-plans ${styles.plans}`} data-testid="plan-detail">
      <div className={styles.pages}>
        <section className={styles.left} aria-label="Days">
          <Link href="/plans" className={styles.back}>
            <span aria-hidden="true">‹</span>&nbsp;Plans
          </Link>
          <h1 className={styles.title}>{plan.title}</h1>
          <p className={styles.titleNote}>{provenance(plan)}</p>
          {plan.description ? <p className={styles.why}>{plan.description}</p> : null}
          {why ? (
            <p className={styles.why}>
              <strong>Why this plan.</strong> {why}
            </p>
          ) : null}

          <div className={styles.sessions}>
            {days.map((d, index) => (
              <MarginRow
                key={`${d.name}-${index}`}
                figure={numbers[index] === null ? { blank: true } : { value: String(numbers[index]) }}
                label={d.name}
                note={dayNote(d)}
                quiet={index !== selected}
                current={index === selected}
                onClick={hasDetails(d) ? () => setSelected(index) : undefined}
              />
            ))}
          </div>

          <div className={styles.actions}>
            <InkCapsule title="Adjust with Coach" href="/coach" />
          </div>
        </section>

        <section className={styles.right} aria-label={day ? `${day.name}, exercises` : "Exercises"}>
          {day ? (
            <>
              <div className={styles.exerciseHead}>
                <h2 className={styles.exerciseName}>{day.name}</h2>
                <p className={styles.exerciseSummary}>{sessionSummary(day, numbers[selected], sessions)}</p>
              </div>
              {day.exercises.length > 0 ? (
                day.exercises.map((exercise, index) => {
                  const row = exerciseRow(exercise);
                  return <MarginRow key={`${exercise.name}-${index}`} figure={row.figure} label={row.label} note={row.note} />;
                })
              ) : (
                <p className={styles.restNote}>Nothing planned. Rest.</p>
              )}
            </>
          ) : null}
        </section>
      </div>

      {ramp ? <p className={styles.rampCaption}>{ramp.caption}</p> : null}
      {ramp ? (
        <PlansGround
          variant="full"
          samples={ramp.values.map((value, index) => ({ day: index, value }))}
          days={ramp.values.length}
          startLabel={ramp.labels[0]}
          endLabel={ramp.labels[ramp.labels.length - 1]}
          fill="run"
          ariaLabel={`${ramp.caption}: ${ramp.labels.join(", ")}`}
        />
      ) : null}
    </div>
  );
}
