import MarginRow from "@/components/coach-ds/MarginRow";
import ScreenGround from "@/components/coach-ds/ScreenGround";
import { Group, Hero, QuietNote, Screen } from "@/components/coach-ds/Screen";
import { Sigma } from "@/lib/coach-ds/landform-shape";
import type { YearPageData } from "@/lib/activity/server";
import type { YearRow } from "@/lib/activity/year";

function Rows({ rows }: { rows: YearRow[] }) {
  return (
    <>
      {rows.map((row) => (
        <MarginRow
          key={row.id}
          figure={{ value: row.figure, unit: row.unit ?? undefined }}
          label={row.label}
          note={row.note}
          href={row.href}
        />
      ))}
    </>
  );
}

/**
 * Year: sessions this year as the hero, records with their dates as rows, and
 * weekly sessions as ground with a month ruler. No vitals rows: nothing has
 * the best recovery, HRV or resting heart rate of the whole year.
 */
export default function YearScreen({ data }: { data: YearPageData }) {
  const { model } = data;
  const empty = model.records.length === 0 && model.consistency.length === 0;
  return (
    <Screen
      testId="year"
      title="Year"
      back={{ href: "/activity", label: "Activity" }}
      hero={<Hero figure={model.hero.figure} lead={model.hero.lead} rest={model.hero.rest} quiet={model.hero.quiet} />}
      rows={
        <>
          {empty ? <QuietNote>Nothing to set records against yet.</QuietNote> : <Rows rows={model.records} />}
          {model.consistency.length > 0 ? (
            <Group>
              <Rows rows={model.consistency} />
            </Group>
          ) : null}
        </>
      }
      ground={
        <ScreenGround
          samples={model.samples}
          days={Math.max(model.weeks, 1)}
          average={model.average}
          averageLabel={model.averageLabel}
          fill="ground"
          sigma={Sigma.weekly}
          partialLast={model.partialLast}
          readings={model.readings}
          months={model.months}
          ariaLabel={`Sessions each week of the year${model.averageLabel ? `. ${model.averageLabel}` : ""}`}
        />
      }
    />
  );
}
