import Link from "next/link";
import { InkCapsule } from "@/components/coach-ds/InkCapsule";
import MarginRow from "@/components/coach-ds/MarginRow";
import ScreenGround from "@/components/coach-ds/ScreenGround";
import { GroundFrame, Hero, Screen } from "@/components/coach-ds/Screen";
import { Sigma } from "@/lib/coach-ds/landform-shape";
import type { RunDetailModel, ZoneRow } from "@/lib/activity/run-detail";
import HeartRateGround from "./HeartRateGround";
import RoutePlate from "./RoutePlate";
import styles from "./run.module.css";

function Rows({ model }: { model: RunDetailModel }) {
  return (
    <>
      {model.rows.map((row) => (
        <MarginRow
          key={row.id}
          figure={{ value: row.figure, unit: row.unit ?? undefined }}
          label={row.label}
          note={row.note}
        />
      ))}
    </>
  );
}

/** A zone's minutes as one line: "13 min", a piece of the route's own line in the zone's color, and its name. */
function ZoneLine({ zone }: { zone: ZoneRow }) {
  return (
    <div
      className={styles.zoneLine}
      aria-label={`${zone.label}, ${zone.minutes} minutes`}
    >
      <span className={styles.zoneMinutes}>
        {zone.minutes}
        <span>min</span>
      </span>
      <span
        className={styles.zoneSwatch}
        style={{ background: `var(--zone-${zone.zone})` }}
        aria-hidden="true"
      />
      <span className={styles.zoneName}>{zone.label}</span>
    </div>
  );
}

function Zones({ zones }: { zones: ZoneRow[] }) {
  if (zones.length === 0) return null;
  return (
    <div className={styles.zones} data-testid="zones">
      {zones.map((zone) => (
        <ZoneLine key={zone.zone} zone={zone} />
      ))}
    </div>
  );
}

/**
 * A run (or any session). With a route, the plate is the left page: the map,
 * the line in zone colors, the heart-rate line against the average, the
 * elevation as the lower edge and the pace of each mile. Without one the plate
 * collapses and the page leads with the distance, standing on the heart-rate
 * curve (or, with no heart-rate series, on the sport's last 12 weeks).
 */
export default function RunScreen({ model }: { model: RunDetailModel }) {
  const askCoach = <InkCapsule title={model.askCoachTitle} href="/coach" />;

  if (!model.hasRoute) {
    const ground = model.weekGround;
    return (
      <Screen
        testId="run"
        title={model.title}
        subtitle={model.dateLine}
        back={{ href: "/activity", label: "Activity" }}
        hero={
          <Hero
            figure={model.hero.figure}
            unit={model.hero.unit}
            lead={model.hero.lead}
            rest={model.hero.rest}
            quiet={model.hero.quiet}
          />
        }
        rows={
          <>
            <Rows model={model} />
            <Zones zones={model.zones} />
          </>
        }
        actions={askCoach}
        ground={
          model.hasHeartRate ? (
            <GroundFrame>
              <HeartRateGround model={model} />
            </GroundFrame>
          ) : ground ? (
            <ScreenGround
              samples={ground.samples}
              days={ground.days}
              fill={ground.isRun ? "run" : "ground"}
              sigma={Sigma.weekly}
              partialLast={ground.partialLast}
              startLabel={ground.startLabel}
              endLabel={ground.endLabel}
              readings={{ days: ground.days, readings: ground.readings }}
              mark={
                ground.markUnit !== null
                  ? { unit: ground.markUnit, days: ground.days }
                  : undefined
              }
              showsDot={ground.markUnit !== null}
              ariaLabel={`${ground.isRun ? "Running distance" : "Minutes"} each week for the last ${ground.days} weeks`}
            />
          ) : undefined
        }
      />
    );
  }

  return (
    <div className={`ds-screen ${styles.run}`} data-testid="run">
      <div className={styles.pages}>
        <div className={styles.plateColumn}>
          <RoutePlate model={model}>
            <div className={styles.plateTitle}>
              <Link href="/activity" className={styles.back}>
                <span aria-hidden="true">‹&nbsp;</span>
                Activity
              </Link>
              <h1 className={styles.title}>{model.title}</h1>
              <p className={styles.date}>{model.dateLine}</p>
            </div>
          </RoutePlate>
        </div>
        <div className={styles.info}>
          <div className={styles.infoScroll}>
            <Hero
              figure={model.hero.figure}
              unit={model.hero.unit}
              lead={model.hero.lead}
              rest={model.hero.rest}
              quiet={model.hero.quiet}
            />
            <div className={styles.rows}>
              <Rows model={model} />
            </div>
            <Zones zones={model.zones} />
          </div>
          <div className={styles.actions}>{askCoach}</div>
        </div>
      </div>
    </div>
  );
}
