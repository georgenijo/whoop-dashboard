import Lens from "@/components/coach-ds/Lens";
import MarginRow from "@/components/coach-ds/MarginRow";
import ScreenGround from "@/components/coach-ds/ScreenGround";
import WeekHeading from "@/components/coach-ds/WeekHeading";
import { Group, Hero, Screen, ScreenLink } from "@/components/coach-ds/Screen";
import { Sigma } from "@/lib/coach-ds/landform-shape";
import { LENSES, PAGE_WEEKS, type LogRow } from "@/lib/activity/log";
import type { ActivityPageData } from "@/lib/activity/server";
import LoadMore from "./LoadMore";

export function LogRows({ rows }: { rows: LogRow[] }) {
  return (
    <>
      {rows.map((row) => (
        <MarginRow
          key={row.id}
          figure={row.figure}
          label={row.label}
          note={row.note}
          trailing={row.trailing ?? undefined}
          emphasized={row.emphasized}
          quiet={row.quiet}
          tone={row.tone}
          href={row.href ?? undefined}
        />
      ))}
    </>
  );
}

/**
 * Activity: the training log. The hero is the current calendar week (last week
 * when this one is empty); its sessions are the rows on the right page, newest
 * first, and history follows one week heading at a time. The ground is twelve
 * weeks of running distance. On the Steps lens the rows are days, the ground
 * is twelve weeks of daily averages and a week heading opens Steps history.
 */
export default function ActivityScreen({ data }: { data: ActivityPageData }) {
  const { log, lens } = data;
  const lensOptions = LENSES.map((l) => ({
    value: l.value,
    label: l.label,
    href: l.value === "all" ? "/activity" : `/activity?lens=${l.value}`,
  }));
  const ground = log.landform;

  return (
    <Screen
      testId="activity"
      title="Activity"
      lens={<Lens label="Sessions" options={lensOptions} selected={lens} />}
      hero={<Hero figure={log.hero.figure} unit={log.hero.unit} lead={log.hero.lead} rest={log.hero.rest} quiet={log.hero.quiet} />}
      below={<ScreenLink href="/activity/year">Year in review</ScreenLink>}
      rows={
        <>
          <div data-testid="hero-week">
            <LogRows rows={log.heroRows} />
          </div>
          {log.history.map((week) => (
            <Group key={week.id}>
              <WeekHeading title={week.title} lead={week.lead} rest={week.rest} quiet={week.quiet} href={week.href} />
              <LogRows rows={week.rows} />
            </Group>
          ))}
          <LoadMore weeks={data.weeks} pageSize={PAGE_WEEKS} more={data.more} />
        </>
      }
      ground={
        ground ? (
          <ScreenGround
            samples={ground.samples}
            days={ground.days}
            average={ground.average}
            averageLabel={ground.averageLabel}
            startLabel={ground.startLabel}
            endLabel={ground.endLabel}
            fill="run"
            sigma={Sigma.weekly}
            partialLast={ground.partialLast}
            readings={ground.readings}
            ariaLabel={`${lens === "steps" ? "Steps a day" : "Running distance"} over the last ${ground.days} weeks. ${[ground.averageLabel, `from ${ground.startLabel}`, `to ${ground.endLabel}`].filter(Boolean).join(", ")}`}
          />
        ) : undefined
      }
    />
  );
}
