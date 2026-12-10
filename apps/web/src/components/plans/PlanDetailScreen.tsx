import Link from "next/link";
import { InkCapsule } from "@/components/coach-ds/InkCapsule";
import MarginRow from "@/components/coach-ds/MarginRow";
import type { DistanceUnit } from "@/lib/coach/distance-unit";
import type { WorkoutPlan } from "@/lib/db/plans";
import {
  dayLine,
  exerciseRow,
  phaseDetailByDay,
  planRamp,
  planTimeline,
  provenance,
  sessionNumbers,
  sessionWeekday,
  todayDayIndex,
  type PlanBuildContext,
} from "@/lib/plans/guidance";
import PlansGround from "./PlansGround";
import styles from "./plans.module.css";

/**
 * One plan, all of it on the page: what it builds to and where today falls,
 * every day of the week with its exercises (today marked), then how it builds
 * phase by phase and the rules that go with it. Read only; changing a plan is
 * a conversation with Coach. The page scrolls as one document, and a running
 * plan ends on the weekly distance it builds on.
 */
export default function PlanDetailScreen({
  plan,
  buildContext,
  distanceUnit,
  today,
}: {
  plan: WorkoutPlan;
  buildContext: PlanBuildContext | null;
  distanceUnit: DistanceUnit;
  /** The user's local date, YYYY-MM-DD. */
  today: string;
}) {
  const { days, why, goal, guidelines } = plan.plan;
  const numbers = sessionNumbers(days);
  const sessions = numbers.filter((n) => n !== null).length;
  const timeline = planTimeline(plan.plan, today);
  const ended = timeline !== null && timeline.current === null;
  // "Today" is what you do today, so only on the plan being followed.
  const todayIndex = plan.is_active && !ended ? todayDayIndex(days, today) : null;
  const nowByDay = phaseDetailByDay(days, timeline?.current?.phase);
  const currentName = timeline?.current?.phase.name ?? null;
  const ramp = planRamp(plan, buildContext, distanceUnit);
  const hasRight = timeline !== null || (guidelines?.length ?? 0) > 0 || Boolean(why);

  return (
    <div className={`ds-plans ${styles.plans} ${styles.detail}`} data-testid="plan-detail">
      <div className={styles.pages}>
        <section className={styles.left} aria-label="The week">
          <Link href="/plans" className={styles.back}>
            <span aria-hidden="true">‹</span>&nbsp;Plans
          </Link>
          <h1 className={styles.title}>{plan.title}</h1>
          <p className={styles.titleNote}>{provenance(plan)}</p>

          {goal ? (
            <p className={styles.goal} data-testid="plan-goal">
              <strong>Goal.</strong> {goal}
            </p>
          ) : null}
          {plan.description ? <p className={styles.why}>{plan.description}</p> : null}
          {todayIndex !== null || timeline ? (
            <p className={styles.now} data-testid="plan-now">
              {todayIndex !== null ? <strong>Today, {days[todayIndex].name}.</strong> : null}
              {todayIndex !== null && timeline ? " " : null}
              {timeline ? timeline.status : null}
            </p>
          ) : null}

          <div className={styles.actions}>
            <InkCapsule title="Adjust with Coach" href="/coach" />
          </div>

          <div className={styles.week}>
            {days.map((day, index) => {
              const now = nowByDay.get(index);
              return (
                <section
                  key={`${day.name}-${index}`}
                  className={styles.day}
                  aria-label={day.name}
                  aria-current={index === todayIndex ? "date" : undefined}
                >
                  <h2 className={styles.dayName}>
                    {day.name}
                    {index === todayIndex ? <span className={styles.dayToday}>Today</span> : null}
                  </h2>
                  <p className={styles.dayLine}>{dayLine(day, numbers[index], sessions)}</p>
                  {now && currentName ? (
                    <p className={styles.dayPhase}>
                      <strong>{currentName}:</strong> {now}
                    </p>
                  ) : null}
                  {day.exercises.length > 0 ? (
                    <div className={styles.dayRows}>
                      {day.exercises.map((exercise, row) => {
                        const parts = exerciseRow(exercise);
                        return (
                          <MarginRow
                            key={`${exercise.name}-${row}`}
                            figure={parts.figure}
                            label={parts.label}
                            note={parts.note}
                            quiet={day.intensity === "rest"}
                          />
                        );
                      })}
                    </div>
                  ) : null}
                </section>
              );
            })}
          </div>
        </section>

        {hasRight ? (
          <section className={styles.right} aria-label="How it builds">
            {timeline ? (
              <div className={styles.block} data-testid="plan-phases">
                <h2 className={styles.blockTitle}>How it builds</h2>
                {timeline.phases.map((view) => (
                  <div
                    key={`${view.phase.name}-${view.phase.start_date}`}
                    className={styles.phase}
                    aria-current={view.state === "now" ? "step" : undefined}
                  >
                    <h3 className={`${styles.phaseName} ${view.state === "done" ? styles.phaseDone : ""}`}>
                      {view.number}. {view.phase.name}
                      {view.state === "now" ? <span className={styles.phaseState}>Now</span> : null}
                      {view.state === "next" ? <span className={styles.phaseState}>Next</span> : null}
                    </h3>
                    <p className={styles.phaseDates}>{view.dates}</p>
                    {view.phase.sessions.map((session, row) => {
                      const weekday = sessionWeekday(days, session);
                      return (
                        <MarginRow
                          key={`${session.day}-${row}`}
                          figure={weekday ? { date: weekday } : { blank: true }}
                          label={session.detail}
                          note={weekday ? null : session.day}
                          quiet={view.state === "done"}
                        />
                      );
                    })}
                  </div>
                ))}
              </div>
            ) : null}

            {guidelines && guidelines.length > 0 ? (
              <div className={styles.block} data-testid="plan-guidelines">
                <h2 className={styles.blockTitle}>Along the way</h2>
                {guidelines.map((rule, index) => (
                  <p key={`${rule.title}-${index}`} className={styles.rule}>
                    <strong>{rule.title}.</strong> {rule.detail}
                  </p>
                ))}
              </div>
            ) : null}

            {why ? (
              <div className={styles.block}>
                <p className={styles.rule}>
                  <strong>Why this plan.</strong> {why}
                </p>
              </div>
            ) : null}
          </section>
        ) : null}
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
