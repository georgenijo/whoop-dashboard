import type { ReactNode } from "react";
import { isFeatureEnabled } from "@/lib/feature-flags";
import Link from "next/link";
import { headers } from "next/headers";
import KPIStrip from "@/components/overview/KPIStrip";
import TrendChart from "@/components/charts/TrendChart";
import HRVTrend from "@/components/charts/HRVTrend";
import StrainRecoveryScatter from "@/components/charts/StrainRecoveryScatter";
import RecoveryReboundCard from "@/components/charts/RecoveryReboundCard";
import DayOfWeekRecovery from "@/components/recovery/DayOfWeekRecovery";
import OvertrainingCard from "@/components/recovery/OvertrainingCard";
import IllnessSignalCard from "@/components/recovery/IllnessSignalCard";
import SkinTempDeviationCard from "@/components/recovery/SkinTempDeviationCard";
import Spo2TrendCard from "@/components/recovery/Spo2TrendCard";
import RecoveryCalendarCard from "@/components/recovery/RecoveryCalendarCard";
import RecoveryDriversCard from "@/components/recovery/RecoveryDriversCard";
import RecoveryOutlookCard from "@/components/recovery/RecoveryOutlookCard";
import {
  getJournalRange,
  getOverviewSnapshot,
  getRecoveryByDayOfWeek,
  getRecoveryRange,
  getSleepRange,
  getStrainRange,
  getWorkoutRowsRange,
} from "@/lib/db";
import { requireAuthOrSignin } from "@/lib/auth";
import { computeIllnessSignal } from "@/lib/analytics/illness";
import { computeRebound } from "@/lib/analytics/rebound";
import {
  buildRecoveryCalendar,
  windowStartFor,
} from "@/lib/analytics/recoveryCalendar";
import {
  RECOVERY_DRIVERS_LOOKBACK_DAYS,
  computeRecoveryDrivers,
} from "@/lib/analytics/recoveryDrivers";
import { buildChartMarkers, type ChartMarker } from "@/lib/analytics/chartMarkers";
import { isChartMarkersEnabled } from "@/lib/chart-markers-flag";
import {
  RECOVERY_OUTLOOK_LOOKBACK_DAYS,
  computeRecoveryOutlook,
} from "@/lib/analytics/recoveryOutlook";
import { resolveRangeWindow, rowsInWindow, shiftDate } from "@/lib/range";
import { localToday } from "@/lib/date";
import { isEnvironmentPageEnabled } from "@/lib/environment-flag";

export const dynamic = "force-dynamic";

// getRecoveryTrend / getStrainTrend each `LIMIT N` ordered by date desc within
// their own table, so a recovery row dated D and a cycles row dated D might not
// both appear in the same N-day window if either table has gaps. Over-fetch and
// let computeOTS do the inner-join + slice(-7) (cost is negligible — it always
// trims to the last 7 paired days).
const OTS_LOOKBACK_DAYS = 30;

export default async function RecoveryPage({
  searchParams,
}: {
  searchParams: Promise<{ range?: string }>;
}) {
  const headerList = await headers();
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: headerList }),
  );
  const { range } = await searchParams;
  const window = resolveRangeWindow(range, localToday());
  const { label: rangeLabel } = window;
  const data = getOverviewSnapshot(user.id);
  // Illness signal needs ~14 days of pre-window history for the baseline, plus
  // the current display window. That one wider fetch also serves the window
  // itself, so the recovery and sleep ranges are each queried once.
  const baselineStart = window.start === "0000-01-01"
    ? window.start
    : shiftDate(window.start, -14);
  const illnessRecovery = getRecoveryRange(user.id, baselineStart, window.end);
  const illnessSleep = getSleepRange(user.id, baselineStart, window.end);
  const trend = rowsInWindow(illnessRecovery, window.start, window.end);
  const sleepTrend = rowsInWindow(illnessSleep, window.start, window.end);
  const strainTrend = getStrainRange(user.id, window.start, window.end);
  const otsRecovery = trend.slice(-OTS_LOOKBACK_DAYS);
  const otsCycles = strainTrend.slice(-OTS_LOOKBACK_DAYS);

  const recoveryData = trend.map((r) => ({ date: r.date, value: r.recovery_score }));
  const hrvSeries = trend.map((r) => ({ date: r.date, hrv: r.hrv }));
  const rhrData = trend.map((r) => ({ date: r.date, value: r.rhr }));
  const skinTempSeries = trend.map((r) => ({
    date: r.date,
    skin_temp: r.skin_temp,
    recovery_score: r.recovery_score,
  }));
  const spo2Series = trend.map((r) => ({ date: r.date, spo2: r.spo2 }));

  const illnessRows = computeIllnessSignal(illnessRecovery, illnessSleep)
    .filter((row) => row.date >= window.start && row.date <= window.end);
  const dowRecovery = getRecoveryByDayOfWeek(user.id, window.start, window.end);

  const strainByDate = new Map(strainTrend.map((c) => [c.date, c.strain]));
  const sleepByDate = new Map(
    sleepTrend.map((s) => {
      const total = (s.light_ms ?? 0) + (s.deep_ms ?? 0) + (s.rem_ms ?? 0);
      const hours =
        s.light_ms != null && s.deep_ms != null && s.rem_ms != null
          ? total / 3_600_000
          : null;
      return [s.date, hours];
    })
  );
  const scatterRows = trend.map((r) => ({
    date: r.date,
    strain: strainByDate.get(r.date) ?? null,
    recovery: r.recovery_score,
    sleep_hours: sleepByDate.get(r.date) ?? null,
  }));

  const reboundEvents = computeRebound(trend);

  // RECOVERY_CALENDAR=1 only: one extra user-scoped read covering the trailing
  // 12 months, independent of the range picker. Flag off = no read, no card.
  let recoveryCalendar: ReactNode = null;
  if (isFeatureEnabled("RECOVERY_CALENDAR")) {
    const today = window.end; // resolveRangeWindow's `today` (localToday())
    const calendarRows = getRecoveryRange(user.id, windowStartFor(today), today);
    recoveryCalendar = (
      <RecoveryCalendarCard calendar={buildRecoveryCalendar(calendarRows, today)} />
    );
  }

  // RECOVERY_DRIVERS=1 only: a fixed lookback independent of the range picker
  // (a 7-day window can never clear the minimum-data gate). Four extra
  // user-scoped reads; flag off does none of them.
  let recoveryDrivers: ReactNode = null;
  if (isFeatureEnabled("RECOVERY_DRIVERS")) {
    const today = localToday();
    // One extra day so the earliest recovery can pair with its prior-day strain.
    const start = shiftDate(today, -RECOVERY_DRIVERS_LOOKBACK_DAYS);
    const driversStart = shiftDate(today, -(RECOVERY_DRIVERS_LOOKBACK_DAYS - 1));
    const result = computeRecoveryDrivers({
      recovery: getRecoveryRange(user.id, driversStart, today),
      sleep: getSleepRange(user.id, driversStart, today),
      cycles: getStrainRange(user.id, start, today),
      workouts: getWorkoutRowsRange(user.id, start, today),
    });
    recoveryDrivers = <RecoveryDriversCard result={result} />;
  }

  // CHART_MARKERS=1 only: event markers on the recovery + HRV charts. Two
  // window-bounded, user-scoped reads (workouts, journal); strain and recovery
  // come from rows already loaded above. The illness fetch's 14-day pre-window
  // lead-in lets a big drop on the window's first day see the day before it.
  // Flag off = neither read runs and both charts get `markers={undefined}`.
  let chartMarkers: ChartMarker[] | undefined;
  if (isChartMarkersEnabled()) {
    chartMarkers = buildChartMarkers({
      start: window.start,
      end: window.end,
      recovery: illnessRecovery,
      cycles: strainTrend,
      workouts: getWorkoutRowsRange(user.id, window.start, window.end),
      journal: getJournalRange(user.id, window.start, window.end),
    });
  }

  // RECOVERY_OUTLOOK=1 only: a fixed 90-day lookback independent of the range
  // picker. Three extra user-scoped reads; flag off does none of them.
  let recoveryOutlook: ReactNode = null;
  if (isFeatureEnabled("RECOVERY_OUTLOOK")) {
    const today = localToday();
    const outlookStart = shiftDate(today, -(RECOVERY_OUTLOOK_LOOKBACK_DAYS - 1));
    recoveryOutlook = (
      <RecoveryOutlookCard
        outlook={computeRecoveryOutlook({
          today,
          recovery: getRecoveryRange(user.id, outlookStart, today),
          sleep: getSleepRange(user.id, outlookStart, today),
          // One extra day so the earliest recovery can pair with its prior-day strain.
          cycles: getStrainRange(user.id, shiftDate(outlookStart, -1), today),
        })}
      />
    );
  }

  return (
    <>
      {isEnvironmentPageEnabled() && (
        <Link
          href="/environment"
          className="card"
          data-testid="environment-link"
          style={{ display: "block", marginBottom: 24, textDecoration: "none", color: "inherit" }}
        >
          <div className="card-title">
            <span className="dot" style={{ background: "#5aa9ff", color: "#5aa9ff" }} />
            Environment →
          </div>
          <div className="card-sub" style={{ marginTop: 4 }}>
            Weather, daylight and air quality next to your recovery, HRV and sleep
          </div>
        </Link>
      )}
      <KPIStrip
        latestRecovery={data.latestRecovery}
        previousRecovery={data.previousRecovery}
        latestCycle={data.latestCycle}
        previousCycle={data.previousCycle}
        latestSleep={data.latestSleep}
        previousSleep={data.previousSleep}
        latestSteps={data.latestSteps}
        previousSteps={data.previousSteps}
      />

      {recoveryOutlook}

      {recoveryDrivers}

      <OvertrainingCard recovery={otsRecovery} cycles={otsCycles} />

      {recoveryCalendar}

      <DayOfWeekRecovery rows={dowRecovery} rangeLabel={rangeLabel} />

      <div className="grid-main">
        <div className="col">
          <TrendChart
            title="Recovery score"
            subtitle={rangeLabel}
            color="#00d4aa"
            gradientId="recovery"
            data={recoveryData}
            unit="%"
            showRollingToggle
            markers={chartMarkers}
          />
          <HRVTrend subtitle={rangeLabel} data={hrvSeries} markers={chartMarkers} />
          <SkinTempDeviationCard data={skinTempSeries} rangeLabel={rangeLabel} />
        </div>
        <div className="col">
          <TrendChart
            title="Resting Heart Rate"
            subtitle={rangeLabel}
            color="#ff6b6b"
            gradientId="rhr"
            data={rhrData}
            unit=" bpm"
            showRollingToggle
          />
          <Spo2TrendCard data={spo2Series} rangeLabel={rangeLabel} />
        </div>
      </div>

      <IllnessSignalCard rows={illnessRows} rangeLabel={rangeLabel} />

      <StrainRecoveryScatter rows={scatterRows} rangeLabel={rangeLabel} />

      <RecoveryReboundCard events={reboundEvents} rangeLabel={rangeLabel} />
    </>
  );
}
