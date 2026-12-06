import Link from "next/link";
import type { ReactNode } from "react";
import {
  addDays,
  formatDayShort,
  formatHm,
  type RecoveryBand,
} from "@/lib/analytics/dayDetail";
import type { TodayHomeData } from "@/lib/today-home";
import { WORKOUT_SOURCE_LABEL, type WorkoutSource } from "@/lib/workout-sources";
import styles from "./today.module.css";

// Server-rendered, no client JS. The earlier-days picker is a plain GET form
// to `/day?date=…`, which redirects to `/day/<date>` (same as the Day page).

const BAND_LABEL: Record<RecoveryBand, string> = { green: "Green", yellow: "Yellow", red: "Red" };
const SOURCE_CLASS: Record<WorkoutSource, string> = {
  whoop: "source-badge sm",
  healthkit: "source-badge sm healthkit",
  garmin: "source-badge sm garmin",
};

const dash = "—";
const fixed = (v: number | null, digits = 0, unit = "") =>
  v === null ? dash : `${v.toFixed(digits)}${unit}`;

/** "Sunday, December 6" — formatted in UTC so the calendar day never shifts. */
export function formatTodayLong(date: string): string {
  const [y, m, d] = date.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d)).toLocaleDateString("en-US", {
    timeZone: "UTC",
    weekday: "long",
    month: "long",
    day: "numeric",
  });
}

function Tile({
  id,
  label,
  href,
  value,
  valueExtra,
  sub,
  emptyText,
}: {
  id: string;
  label: string;
  href: string;
  /** null = nothing arrived yet today; the tile shows `emptyText`. */
  value: string | null;
  valueExtra?: ReactNode;
  sub?: string | null;
  emptyText: string;
}) {
  return (
    <Link href={href} className={`card ${styles.tile}`} data-tile={id}>
      <span className={styles.label}>{label}</span>
      {value === null ? (
        <span className={styles.empty}>{emptyText}</span>
      ) : (
        <>
          <span className={styles.big}>
            {value}
            {valueExtra}
          </span>
          {sub ? <span className={styles.sub}>{sub}</span> : null}
        </>
      )}
    </Link>
  );
}

export default function TodayHome({
  data,
  dayDetailEnabled,
  insight,
  history,
}: {
  data: TodayHomeData;
  /** `/day` 404s unless DAY_DETAIL is on, so the earlier-days nav needs it. */
  dayDetailEnabled: boolean;
  insight: ReactNode;
  history: ReactNode;
}) {
  const { day, today, steps, sources } = data;
  const { recovery, sleep, strain, workouts, journal } = day;
  const yesterday = addDays(today, -1);
  // Newest first; the day model sorts oldest first.
  const newestFirst = [...workouts].reverse();
  const earlier = day.pickerDates.filter((d) => d < today);

  const recoveryScore = recovery?.score ?? null;
  const sleepAsleep = sleep?.asleepMs ?? null;

  return (
    <div className={styles.root} data-testid="today-home">
      <header className={styles.head}>
        <div>
          <h1 className={styles.title}>Today</h1>
          <p className={styles.date}>{formatTodayLong(today)}</p>
        </div>
        {dayDetailEnabled ? (
          <nav className={styles.nav} aria-label="Earlier days">
            <Link className={styles.btn} href={`/day/${yesterday}`} aria-label={`Yesterday, ${formatDayShort(yesterday)}`}>
              ← Yesterday
            </Link>
            {earlier.length > 0 ? (
              <form className={styles.picker} action="/day" method="get">
                <select
                  name="date"
                  aria-label="Jump to an earlier day"
                  className={styles.select}
                  defaultValue={earlier[0]}>
                  {earlier.map((d) => (
                    <option key={d} value={d}>
                      {formatDayShort(d)}
                    </option>
                  ))}
                </select>
                <button type="submit" className={styles.btn}>
                  Earlier days
                </button>
              </form>
            ) : null}
          </nav>
        ) : null}
      </header>

      <div className={styles.insight}>{insight}</div>

      <section className={styles.section} aria-label="Today’s readings" data-section="readings">
        <span className="overview-kicker">Today’s readings</span>
        <div className={styles.tiles}>
          <Tile
            id="recovery"
            label="Recovery"
            href="/recovery"
            value={recoveryScore === null ? null : `${Math.round(recoveryScore)}%`}
            valueExtra={
              recovery?.band ? (
                <span className={`${styles.band} ${styles[recovery.band]}`}>{BAND_LABEL[recovery.band]}</span>
              ) : null
            }
            sub={`HRV ${fixed(recovery?.hrv ?? null, 0, " ms")} · RHR ${fixed(recovery?.rhr ?? null, 0, " bpm")}`}
            emptyText="Not scored yet"
          />
          <Tile
            id="sleep"
            label="Sleep"
            href="/sleep"
            value={sleepAsleep === null ? null : formatHm(sleepAsleep)}
            sub={sleep?.performance != null ? `${Math.round(sleep.performance)}% performance` : "Last night"}
            emptyText="Waiting for today’s data"
          />
          <Tile
            id="strain"
            label="Strain so far"
            href="/strain"
            value={strain?.strain == null ? null : strain.strain.toFixed(1)}
            sub={strain?.kcal != null ? `${strain.kcal.toLocaleString("en-US")} kcal` : null}
            emptyText="Waiting for today’s data"
          />
          <Tile
            id="steps"
            label="Steps today"
            href="/steps"
            value={steps === null ? null : steps.count.toLocaleString("en-US")}
            sub={steps ? (steps.source === "whoop" ? "Whoop" : "Apple Health") : null}
            emptyText="Waiting for today’s data"
          />
        </div>
      </section>

      <section className={styles.section} aria-label="Today’s workouts" data-section="workouts">
        <span className="overview-kicker">Today’s workouts{newestFirst.length ? ` · ${newestFirst.length}` : ""}</span>
        {newestFirst.length > 0 ? (
          <ul className={`card ${styles.workouts}`}>
            {newestFirst.map((w) => (
              <li key={w.id}>
                <Link className={styles.workout} href={`/workouts/${encodeURIComponent(w.id)}`}>
                  <span className={styles.workoutMain}>
                    <span className={styles.sport}>{w.sport}</span>
                    {w.startTime ? <span className={styles.meta}> · {w.startTime}</span> : null}
                    {sources[w.id]?.length ? (
                      <span className="source-badges" data-testid="workout-sources">
                        {sources[w.id].map((s) => (
                          <span key={s} className={SOURCE_CLASS[s]} data-source={s}>
                            <span className="mark" />
                            {WORKOUT_SOURCE_LABEL[s]}
                          </span>
                        ))}
                      </span>
                    ) : null}
                  </span>
                  <span className={styles.meta}>
                    {w.durationSec === null ? dash : formatHm(w.durationSec * 1000)} · strain {fixed(w.strain, 1)}
                    {w.avgHr !== null ? ` · ${Math.round(w.avgHr)} bpm avg` : ""}
                    {w.distanceKm !== null ? ` · ${w.distanceKm.toFixed(2)} km` : ""}
                  </span>
                </Link>
              </li>
            ))}
          </ul>
        ) : (
          <p className={`card ${styles.emptyCard}`}>No workouts yet today.</p>
        )}
      </section>

      {journal.length > 0 ? (
        <section className={styles.section} aria-label="Today’s journal" data-section="journal">
          <span className="overview-kicker">Today’s journal</span>
          <ul className={`card ${styles.journal}`}>
            {journal.map((j, i) => (
              <li key={i}>
                {j.title ? <strong className={styles.journalTitle}>{j.title}</strong> : null}
                {j.mood ? <span className={styles.meta}> · mood: {j.mood}</span> : null}
                {j.content ? <p className={styles.journalText}>{j.content}</p> : null}
                {j.tags.length > 0 ? (
                  <div className={styles.tags}>
                    {j.tags.map((t) => (
                      <span key={t} className={styles.tag}>
                        {t}
                      </span>
                    ))}
                  </div>
                ) : null}
              </li>
            ))}
          </ul>
        </section>
      ) : null}

      <section className={styles.section} aria-label="History" data-section="history">
        <details className="overview-disclosure">
          <summary>
            <span>History</span>
            <span className="overview-disclosure-meta">Recovery trend · personal records</span>
            <span className="overview-disclosure-chevron" aria-hidden />
          </summary>
          <div className="overview-disclosure-body">{history}</div>
        </details>
      </section>
    </div>
  );
}
