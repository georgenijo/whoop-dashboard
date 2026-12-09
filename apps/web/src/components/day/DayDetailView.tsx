import Link from "next/link";
import type { ReactNode } from "react";
import MarginRow, { type MarginRowFigure } from "@/components/coach-ds/MarginRow";
import { Empty, Note, Page, Section as PageSection } from "@/components/page-kit/Section";
import {
  formatDayLong,
  formatDayShort,
  formatHm,
  type DayDetail,
  type RecoveryBand,
} from "@/lib/analytics/dayDetail";
import styles from "./day.module.css";

// Server-rendered, no client JS. The date picker is a plain GET form to
// `/day?date=…`, which redirects to `/day/<date>`, so it works without
// hydration.

const BAND_LABEL: Record<RecoveryBand, string> = { green: "Green", yellow: "Yellow", red: "Red" };
const STAGE_CLASS = { deep: "stageDeep", rem: "stageRem", light: "stageLight", awake: "stageAwake" } as const;

const dash = "—";

/** "48" and "ms": the figure for a margin row; a missing value is a quiet dash. */
function figureOf(v: number | null, digits = 0, unit = ""): MarginRowFigure {
  return v === null ? { value: dash } : { value: v.toFixed(digits), unit: unit.trim() || undefined };
}

/** "6h 30m" as "6" and "h 30m", so a duration still fits the figure column. */
function durationFigure(ms: number | null): MarginRowFigure {
  if (ms === null) return { value: dash };
  const text = formatHm(ms);
  const match = /^(\d+)(.*)$/.exec(text);
  return match ? { value: match[1], unit: match[2].trim() || undefined } : { value: text };
}

function Block({ id, title, children }: { id: string; title: string; children: ReactNode }) {
  return (
    <PageSection title={title} id={`day-${id}`}>
      <div data-section={id}>{children}</div>
    </PageSection>
  );
}

function NavLink({ href, children, label }: { href: string | null; children: ReactNode; label: string }) {
  if (!href) {
    return (
      <span className={`${styles.btn} ${styles.disabled}`} aria-disabled="true" aria-label={label}>
        {children}
      </span>
    );
  }
  return (
    <Link className={styles.btn} href={href} aria-label={label}>
      {children}
    </Link>
  );
}

export default function DayDetailView({ day }: { day: DayDetail }) {
  const { recovery, sleep, strain, naps, workouts, journal } = day;
  return (
    <Page>
      <header className={styles.head}>
        <h2 className={styles.title}>
          {formatDayLong(day.date)}
          {day.isToday ? ", Today" : null}
        </h2>
        <p className={styles.recap} data-testid="day-recap">
          {day.recap}
        </p>
        <nav className={styles.nav} aria-label="Day navigation">
          <NavLink href={`/day/${day.prevDate}`} label={`Previous day, ${formatDayShort(day.prevDate)}`}>
            ‹ Previous
          </NavLink>
          <NavLink
            href={day.nextDate ? `/day/${day.nextDate}` : null}
            label={day.nextDate ? `Next day, ${formatDayShort(day.nextDate)}` : "Next day (in the future)"}
          >
            Next ›
          </NavLink>
          {day.pickerDates.length > 0 ? (
            <form className={styles.picker} action="/day" method="get">
              <select
                id="day-picker"
                name="date"
                aria-label="Jump to a day with data"
                className={styles.select}
                defaultValue={day.pickerDates.includes(day.date) ? day.date : undefined}>
                {day.pickerDates.map((d) => (
                  <option key={d} value={d}>
                    {formatDayShort(d)}
                  </option>
                ))}
              </select>
              <button type="submit" className={`${styles.btn} ${styles.go}`}>
                Go
              </button>
            </form>
          ) : null}
        </nav>
      </header>

      {!day.hasAnyData ? (
        <section data-section="empty">
          <Empty title="No data for this day">
            {day.isToday
              ? "Today's data appears here once your Whoop syncs."
              : "Nothing was recorded or synced for this date."}
          </Empty>
          {day.prevWithData || day.nextWithData ? (
            <div className={styles.nearest}>
              {day.prevWithData ? (
                <Link className={styles.btn} href={`/day/${day.prevWithData}`}>
                  ‹ Nearest earlier: {formatDayShort(day.prevWithData)}
                </Link>
              ) : null}
              {day.nextWithData ? (
                <Link className={styles.btn} href={`/day/${day.nextWithData}`}>
                  Nearest later: {formatDayShort(day.nextWithData)} ›
                </Link>
              ) : null}
            </div>
          ) : null}
        </section>
      ) : (
        <>
          <Block id="recovery" title="Recovery">
            {recovery ? (
              <>
                <MarginRow
                  figure={recovery.score === null ? { value: dash } : { value: String(Math.round(recovery.score)), unit: "%" }}
                  label="Recovery"
                  note={recovery.band ? BAND_LABEL[recovery.band] : null}
                />
                <MarginRow figure={figureOf(recovery.hrv, 0, "ms")} label="HRV" />
                <MarginRow figure={figureOf(recovery.rhr, 0, "bpm")} label="Resting HR" />
                <MarginRow figure={figureOf(recovery.respiratoryRate, 1, "rpm")} label="Respiratory rate" />
                <MarginRow figure={figureOf(recovery.skinTemp, 1, "°C")} label="Skin temp" />
                <MarginRow figure={figureOf(recovery.spo2, 0, "%")} label="SpO₂" />
              </>
            ) : (
              <Note>No recovery recorded.</Note>
            )}
          </Block>

          <Block id="sleep" title="Sleep">
            {sleep ? (
              <>
                <MarginRow
                  figure={durationFigure(sleep.asleepMs)}
                  label="Asleep"
                  note={[
                    sleep.bedtime && sleep.wake ? `${sleep.bedtime} → ${sleep.wake}` : null,
                    sleep.inBedMs !== null ? `${formatHm(sleep.inBedMs)} in bed` : null,
                  ]
                    .filter(Boolean)
                    .join(", ")}
                />
                <MarginRow figure={figureOf(sleep.performance, 0, "%")} label="Performance" />
                <MarginRow figure={figureOf(sleep.efficiency, 0, "%")} label="Efficiency" />
                <MarginRow figure={figureOf(sleep.consistency, 0, "%")} label="Consistency" />
                <MarginRow figure={figureOf(sleep.disturbances)} label="Disturbances" />
                <MarginRow figure={durationFigure(sleep.needMs)} label="Sleep need" />
                {sleep.stages.length > 0 ? (
                  <>
                    <div className={styles.stages} role="img" aria-label="Sleep stages">
                      {sleep.stages.map((s) => (
                        <span key={s.key} className={styles[STAGE_CLASS[s.key]]} style={{ width: `${s.pct}%` }} />
                      ))}
                    </div>
                    <div className={styles.stageLegend}>
                      {sleep.stages.map((s) => (
                        <span key={s.key}>
                          <i aria-hidden className={`${styles.swatch} ${styles[STAGE_CLASS[s.key]]}`} />
                          {s.label} {formatHm(s.ms)}
                        </span>
                      ))}
                    </div>
                  </>
                ) : null}
                {naps.count > 0 ? (
                  <Note>
                    Plus {naps.count === 1 ? "1 nap" : `${naps.count} naps`}, {formatHm(naps.totalMs)}
                  </Note>
                ) : null}
              </>
            ) : naps.count > 0 ? (
              <Note>
                No main sleep recorded. {naps.count === 1 ? "1 nap" : `${naps.count} naps`} ({formatHm(naps.totalMs)})
              </Note>
            ) : (
              <Note>No sleep recorded.</Note>
            )}
          </Block>

          <Block id="strain" title="Day strain">
            {strain ? (
              <>
                <MarginRow figure={figureOf(strain.strain, 1)} label="Strain" />
                <MarginRow
                  figure={strain.kcal === null ? { value: dash } : { value: strain.kcal.toLocaleString("en-US"), unit: "kcal" }}
                  label="Calories"
                />
                <MarginRow figure={figureOf(strain.avgHr, 0, "bpm")} label="Avg HR" />
                <MarginRow figure={figureOf(strain.maxHr, 0, "bpm")} label="Max HR" />
              </>
            ) : (
              <Note>No strain recorded.</Note>
            )}
          </Block>

          <Block id="workouts" title={`Workouts${workouts.length ? `, ${workouts.length}` : ""}`}>
            {workouts.length > 0 ? (
              workouts.map((w) => (
                <MarginRow
                  key={w.id}
                  figure={w.durationSec === null ? { value: dash } : durationFigure(w.durationSec * 1000)}
                  label={w.sport}
                  note={[
                    w.startTime,
                    `strain ${w.strain === null ? dash : w.strain.toFixed(1)}`,
                    w.avgHr !== null ? `${Math.round(w.avgHr)} bpm avg` : null,
                    w.kcal !== null ? `${w.kcal} kcal` : null,
                    w.distanceKm !== null ? `${w.distanceKm.toFixed(2)} km` : null,
                  ]
                    .filter(Boolean)
                    .join(", ")}
                  href={`/workouts/${encodeURIComponent(w.id)}`}
                />
              ))
            ) : (
              <Note>No workouts.</Note>
            )}
          </Block>

          {journal.length > 0 ? (
            <Block id="journal" title="Journal">
              {journal.map((j, i) => (
                <div key={i} className={styles.entry}>
                  {j.title ? <p className={styles.entryTitle}>{j.title}</p> : null}
                  {j.mood ? <p className={styles.entryNote}>Mood: {j.mood}</p> : null}
                  {j.content ? <p className={styles.journalText}>{j.content}</p> : null}
                  {j.tags.length > 0 ? <p className={styles.entryNote}>{j.tags.join(", ")}</p> : null}
                </div>
              ))}
            </Block>
          ) : null}
        </>
      )}
    </Page>
  );
}
