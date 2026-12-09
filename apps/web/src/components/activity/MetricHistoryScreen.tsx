import Lens from "@/components/coach-ds/Lens";
import MarginRow from "@/components/coach-ds/MarginRow";
import ScreenGround from "@/components/coach-ds/ScreenGround";
import { Group, Hero, QuietNote, Screen } from "@/components/coach-ds/Screen";
import { METRIC_TITLES, WINDOWS, sigmaFor, type MetricRow } from "@/lib/activity/metric-history";
import type { MetricPageData } from "@/lib/activity/server";

function Rows({ rows }: { rows: MetricRow[] }) {
  return (
    <>
      {rows.map((row) => (
        <MarginRow key={row.id} figure={{ value: row.figure, unit: row.unit ?? undefined }} label={row.label} note={row.note} />
      ))}
    </>
  );
}

/**
 * One template for recovery, sleep, strain, steps, HRV and resting heart rate:
 * the average as the figure, the days as the landform, the best and lowest days
 * and the related vitals as rows. The lens offers 30 days, 90 days and a year.
 */
export default function MetricHistoryScreen({ data }: { data: MetricPageData }) {
  const { kind, window, model } = data;
  const title = METRIC_TITLES[kind];
  const lens = (
    <Lens
      label="Time range"
      options={WINDOWS.map((w) => ({ value: String(w.value), label: w.label, href: `/history/${kind}?range=${w.param}` }))}
      selected={String(window)}
    />
  );
  if (!model) {
    return (
      <Screen
        testId="metric-history"
        title={title}
        back={{ href: "/", label: "Today" }}
        lens={lens}
        hero={<QuietNote>{`No ${title.toLowerCase()} readings in this window yet.`}</QuietNote>}
        rows={null}
      />
    );
  }
  return (
    <Screen
      testId="metric-history"
      title={title}
      back={{ href: "/", label: "Today" }}
      lens={lens}
      hero={<Hero figure={model.hero.figure} unit={model.hero.unit} lead={model.hero.lead} rest={model.hero.rest} />}
      rows={
        <>
          <Rows rows={model.rows} />
          {model.vitals.length > 0 ? (
            <Group>
              <Rows rows={model.vitals} />
            </Group>
          ) : null}
        </>
      }
      ground={
        <ScreenGround
          samples={model.samples}
          days={model.days}
          average={model.average}
          averageLabel={model.averageLabel}
          startLabel={model.startLabel}
          endLabel={model.endLabel}
          fill={model.fill}
          sigma={sigmaFor(window)}
          readings={model.readings}
          ariaLabel={`${title} over the last ${model.days} days. ${model.averageLabel}, from ${model.startLabel} to ${model.endLabel}`}
        />
      }
    />
  );
}
