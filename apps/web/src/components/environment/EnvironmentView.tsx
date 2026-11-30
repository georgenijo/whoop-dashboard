import Link from "next/link";
import {
  ENVIRONMENT_WINDOWS,
  MIN_PAIRED_DAYS,
  WET_DAY_MM,
  describePair,
  rollingMean,
  type EnvironmentResult,
  type EnvironmentWindow,
  type JoinedDay,
  type PairResult,
} from "@/lib/analytics/environment";
import type { RefreshState } from "@/lib/environment/refresh";
import styles from "./environment.module.css";

const BLUE = "#5aa9ff";
const RED = "#ff6b6b";
const GREEN = "#00d4aa";
const PURPLE = "#7b61ff";
const AMBER = "#ffb347";

const W = 720;
const PANEL_H = 120;
const PAD_L = 40;
const PAD_R = 8;
const PAD_T = 10;
const PAD_B = 18;

const WINDOW_LABEL: Record<EnvironmentWindow, string> = {
  "90": "90 days",
  "180": "180 days",
  "365": "1 year",
  all: "All",
};

function shortDate(date: string, withYear = false): string {
  return new Date(`${date}T00:00:00Z`).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    ...(withYear ? { year: "numeric" } : {}),
    timeZone: "UTC",
  });
}

function formatAgo(iso: string, now: Date): string {
  const mins = Math.max(0, Math.round((now.getTime() - Date.parse(iso)) / 60000));
  if (mins < 1) return "just now";
  if (mins < 60) return `${mins} min ago`;
  const hours = Math.round(mins / 60);
  if (hours < 48) return `${hours} h ago`;
  return `${Math.round(hours / 24)} days ago`;
}

type Series = {
  label: string;
  color: string;
  kind: "line" | "bars";
  values: (number | null)[];
};

type Panel = { title: string; unit: string; series: Series[]; band?: { lo: (number | null)[]; hi: (number | null)[]; color: string } };

/** Indices of values with no non-null neighbour: a path would not draw them. */
function isolatedIndices(values: (number | null)[]): number[] {
  return values.flatMap((v, i) =>
    v != null && values[i - 1] == null && values[i + 1] == null ? [i] : [],
  );
}

/** Path through non-null values; a null breaks the line. */
function linePath(values: (number | null)[], x: (i: number) => number, y: (v: number) => number): string {
  let d = "";
  let pen = false;
  values.forEach((v, i) => {
    if (v == null) {
      pen = false;
      return;
    }
    d += `${pen ? "L" : "M"}${x(i).toFixed(1)},${y(v).toFixed(1)} `;
    pen = true;
  });
  return d.trim();
}

function niceTicks(lo: number, hi: number): number[] {
  const span = hi - lo;
  if (span <= 0) return [lo];
  const raw = span / 3;
  const mag = 10 ** Math.floor(Math.log10(raw));
  const step = [1, 2, 5, 10].map((m) => m * mag).find((s) => s >= raw) ?? raw;
  const out: number[] = [];
  for (let t = Math.ceil(lo / step) * step; t <= hi + 1e-9; t += step) out.push(Number(t.toFixed(6)));
  return out;
}

function Timeline({
  testId,
  days,
  panels,
  ariaLabel,
}: {
  testId: string;
  days: JoinedDay[];
  panels: Panel[];
  ariaLabel: string;
}) {
  const n = days.length;
  const innerW = W - PAD_L - PAD_R;
  const x = (i: number) => PAD_L + (n <= 1 ? innerW / 2 : (i / (n - 1)) * innerW);
  const barW = Math.max(1, innerW / Math.max(1, n) - 0.5);
  const totalH = panels.length * PANEL_H + PAD_B;
  const tickIdx = [...new Set(n > 1 ? [0, Math.floor((n - 1) / 2), n - 1] : [0])];
  return (
    <svg
      className={styles.chart}
      viewBox={`0 0 ${W} ${totalH}`}
      role="img"
      aria-label={ariaLabel}
      data-testid={testId}
    >
      {panels.map((p, pi) => {
        const top = pi * PANEL_H + PAD_T;
        const bottom = (pi + 1) * PANEL_H - PAD_B / 2;
        const all = [
          ...p.series.flatMap((s) => s.values),
          ...(p.band ? [...p.band.lo, ...p.band.hi] : []),
        ].filter((v): v is number => v != null);
        const hasBars = p.series.some((s) => s.kind === "bars");
        let lo = all.length ? Math.min(...all) : 0;
        let hi = all.length ? Math.max(...all) : 1;
        if (hasBars) lo = Math.min(0, lo);
        if (hi === lo) {
          hi += 1;
          lo -= hasBars ? 0 : 1;
        }
        const y = (v: number) => top + ((hi - v) / (hi - lo)) * (bottom - top);
        return (
          <g key={p.title} data-panel={p.title}>
            {niceTicks(lo, hi).map((t) => (
              <g key={t}>
                <line className={styles.grid} x1={PAD_L} x2={W - PAD_R} y1={y(t)} y2={y(t)} />
                <text className={styles.axis} x={PAD_L - 4} y={y(t) + 3} textAnchor="end">
                  {t}
                </text>
              </g>
            ))}
            <text className={styles.axis} x={PAD_L} y={top - 1}>
              {p.title} ({p.unit.trim()})
            </text>
            {p.band &&
              p.band.lo.map((l, i) => {
                const h = p.band!.hi[i];
                if (l == null || h == null) return null;
                return (
                  <rect
                    key={i}
                    x={x(i) - barW / 2}
                    width={barW}
                    y={y(h)}
                    height={Math.max(1, y(l) - y(h))}
                    fill={p.band!.color}
                    opacity={0.22}
                  />
                );
              })}
            {p.series.map((s) =>
              s.kind === "bars" ? (
                <g key={s.label} fill={s.color} opacity={0.7}>
                  {s.values.map((v, i) =>
                    v == null ? null : (
                      <rect key={i} x={x(i) - barW / 2} width={barW} y={y(v)} height={Math.max(0.5, y(lo) - y(v))} />
                    ),
                  )}
                </g>
              ) : (
                <g key={s.label}>
                  <path
                    d={linePath(s.values, x, y)}
                    fill="none"
                    stroke={s.color}
                    strokeWidth={1.5}
                    strokeLinejoin="round"
                  />
                  {isolatedIndices(s.values).map((i) => (
                    <circle key={i} cx={x(i)} cy={y(s.values[i]!)} r={2} fill={s.color} data-isolated />
                  ))}
                </g>
              ),
            )}
          </g>
        );
      })}
      {n > 0 &&
        tickIdx.map((i) => (
          <text
            key={i}
            className={styles.axis}
            x={x(i)}
            y={totalH - 4}
            textAnchor={i === 0 ? "start" : i === n - 1 ? "end" : "middle"}
          >
            {shortDate(days[i].date, true)}
          </text>
        ))}
    </svg>
  );
}

function Legend({ items }: { items: { label: string; color: string }[] }) {
  return (
    <div className={styles.legend}>
      {items.map((it) => (
        <span key={it.label}>
          <span className={styles.swatch} style={{ background: it.color }} />
          {it.label}
        </span>
      ))}
    </div>
  );
}

const SC_W = 320;
const SC_H = 180;
const SC_PAD = 28;

function Scatter({ p }: { p: PairResult }) {
  if (p.points.length === 0) return null;
  const xs = p.points.map((q) => q.x);
  const ys = p.points.map((q) => q.y);
  let xlo = Math.min(...xs);
  let xhi = Math.max(...xs);
  let ylo = Math.min(...ys);
  let yhi = Math.max(...ys);
  if (xhi === xlo) {
    xlo -= 1;
    xhi += 1;
  }
  if (yhi === ylo) {
    ylo -= 1;
    yhi += 1;
  }
  const x = (v: number) => SC_PAD + ((v - xlo) / (xhi - xlo)) * (SC_W - SC_PAD - 8);
  const y = (v: number) => 8 + ((yhi - v) / (yhi - ylo)) * (SC_H - SC_PAD - 8);
  return (
    <svg
      className={styles.scatter}
      viewBox={`0 0 ${SC_W} ${SC_H}`}
      role="img"
      aria-label={`${p.yLabel} against ${p.xNoun}, ${p.n} days`}
      data-testid={`scatter-${p.key}`}
    >
      <line className={styles.grid} x1={SC_PAD} x2={SC_W - 8} y1={SC_H - SC_PAD} y2={SC_H - SC_PAD} />
      <line className={styles.grid} x1={SC_PAD} x2={SC_PAD} y1={8} y2={SC_H - SC_PAD} />
      {p.points.map((q) => (
        <circle key={q.date} className={styles.dot} cx={x(q.x)} cy={y(q.y)} r={2.2} data-point />
      ))}
      {p.status === "ok" && (
        <line
          className={styles.fit}
          x1={x(xlo)}
          x2={x(xhi)}
          y1={y(Math.min(yhi, Math.max(ylo, p.intercept + p.slope * xlo)))}
          y2={y(Math.min(yhi, Math.max(ylo, p.intercept + p.slope * xhi)))}
        />
      )}
      <text className={styles.axis} x={SC_PAD} y={SC_H - 8}>
        {xlo.toFixed(p.xDecimals)}
      </text>
      <text className={styles.axis} x={SC_W - 8} y={SC_H - 8} textAnchor="end">
        {xhi.toFixed(p.xDecimals)}
        {p.xUnit}
      </text>
      <text className={styles.axis} x={SC_PAD - 4} y={14} textAnchor="end">
        {yhi.toFixed(0)}
      </text>
      <text className={styles.axis} x={SC_PAD - 4} y={SC_H - SC_PAD} textAnchor="end">
        {ylo.toFixed(0)}
      </text>
    </svg>
  );
}

function PairCard({ p }: { p: PairResult }) {
  return (
    <li className={`card ${styles.pair}`} data-testid={`pair-${p.key}`} data-status={p.status}>
      <div className={styles.pairHead}>
        <div className={styles.name}>
          {p.xLabel} → {p.yLabel}
        </div>
        <div className={styles.r} data-testid={`r-${p.key}`}>
          {`${p.status === "ok" ? `r = ${p.r.toFixed(2)}` : "r = —"} · n = ${p.n}`}
        </div>
      </div>
      <Scatter p={p} />
      <p className={styles.verdict}>{describePair(p)}</p>
      {p.status === "ok" && (
        <>
          <p className={styles.detail} data-testid={`interval-${p.key}`}>
            {p.interval
              ? `95% range for r: ${p.interval[0].toFixed(2)} to ${p.interval[1].toFixed(2)}, ` +
                `treating the ${p.n} days as about ${Math.round(p.nEff!)} independent ones (weather and readings carry over day to day).`
              : p.nEff == null
                ? "Not enough back-to-back days to tell how much each day repeats the last, so no range on r."
                : `Too few independent days (about ${Math.round(p.nEff)}) to put a range on r.`}
          </p>
          {p.sentence && <p className={styles.detail}>{p.sentence}</p>}
        </>
      )}
      <p className={styles.detail}>{p.pairing}</p>
    </li>
  );
}

function Stat({ label, value, sub }: { label: string; value: string; sub?: string }) {
  return (
    <li className={`card ${styles.stat}`}>
      <div className={styles.kLabel}>{label}</div>
      <div className={styles.kValue}>{value}</div>
      {sub && <div className={styles.kSub}>{sub}</div>}
    </li>
  );
}

export default function EnvironmentView({
  result,
  window,
  locationName,
  refreshState,
  refreshing,
  now,
}: {
  result: EnvironmentResult;
  window: EnvironmentWindow;
  locationName: string;
  refreshState: RefreshState | null;
  refreshing: boolean;
  now: Date;
}) {
  const { days, summary: s } = result;
  const hasWeather = s.weatherDays > 0;
  const hasAq = s.airQualityDays > 0;
  const sleep7 = rollingMean(days.map((d) => d.sleep_performance), 7);
  const recovery7 = rollingMean(days.map((d) => d.recovery), 7);
  const hrv7 = rollingMean(days.map((d) => d.hrv), 7);

  return (
    <>
      <div className="card" data-testid="environment-hero">
        <div className={styles.head}>
          <div>
            <div className="card-title">
              <span className="dot" style={{ background: BLUE, color: BLUE }} />
              Environment · {locationName}
            </div>
            <div className="card-sub" style={{ marginTop: 4 }}>
              Weather, daylight and air quality next to your recovery and sleep ({shortDate(result.start, true)}–
              {shortDate(result.end, true)})
            </div>
          </div>
          <nav className={styles.toggle} aria-label="Environment window">
            {ENVIRONMENT_WINDOWS.map((w) => (
              <Link key={w} href={`/environment?window=${w}`} aria-current={w === window ? "page" : undefined}>
                {WINDOW_LABEL[w]}
              </Link>
            ))}
          </nav>
        </div>
        <p className={styles.method}>
          Weather and daylight for {locationName}{" "}come from Open-Meteo (historical reanalysis; the most recent few
          days are forecast-model values until the archive catches up). Air quality is Open-Meteo&apos;s CAMS model:
          daily average PM2.5 and the worst hour&apos;s US AQI. Temperatures are in °F. Each day is matched to the
          recovery and sleep you woke up to that morning.
        </p>
        <p className={styles.status} data-testid="environment-status">
          {refreshState?.last_ok ? `Updated ${formatAgo(refreshState.last_ok, now)}. ` : null}
          {refreshState?.status === "error" && (
            <span className={styles.warn}>The last update failed; showing cached data. </span>
          )}
          {refreshing && <>Fetching new data in the background — reload in a minute to see it.</>}
        </p>
        {!hasWeather && (
          <div className="empty-state" data-testid="environment-empty">
            <div className="title">{refreshing ? "Fetching weather history" : "No weather data yet"}</div>
            <div className="sub">
              {refreshing
                ? `Backfilling weather for ${locationName} to match your Whoop history. Reload in a minute.`
                : "The weather cache is empty for this window. It refreshes automatically; try again later."}
            </div>
          </div>
        )}
      </div>

      {hasWeather && (
        <>
          <ul className={styles.stats} data-testid="environment-stats">
            <Stat
              label="Coldest night"
              value={s.coldestNight ? `${s.coldestNight.f.toFixed(0)}°F` : "—"}
              sub={s.coldestNight ? shortDate(s.coldestNight.date, true) : undefined}
            />
            <Stat
              label="Hottest day"
              value={s.hottestDay ? `${s.hottestDay.f.toFixed(0)}°F` : "—"}
              sub={s.hottestDay ? shortDate(s.hottestDay.date, true) : undefined}
            />
            <Stat
              label="Daylight"
              value={s.shortestDay && s.longestDay ? `${s.shortestDay.h.toFixed(1)}–${s.longestDay.h.toFixed(1)} h` : "—"}
              sub="shortest to longest day"
            />
            <Stat
              label="Wet days"
              value={String(s.wetDays)}
              sub={`of ${s.weatherDays} days had ≥ ${WET_DAY_MM} mm`}
            />
            <Stat
              label="PM2.5"
              value={s.avgPm25 != null ? `${s.avgPm25.toFixed(1)} µg/m³` : "—"}
              sub={s.worstAqi ? `worst AQI ${s.worstAqi.aqi.toFixed(0)} on ${shortDate(s.worstAqi.date)}` : "no air-quality data"}
            />
            <Stat
              label="Matched days"
              value={String(result.matchedDays)}
              sub="weather + a Whoop reading"
            />
          </ul>

          <div className={`card ${styles.section}`} data-testid="chart-temperature">
            <div className="card-title">
              <span className="dot" style={{ background: BLUE, color: BLUE }} />
              Temperature and sleep
            </div>
            <Timeline
              testId="timeline-temperature"
              days={days}
              ariaLabel="Daily low and high temperature above your 7-day average sleep performance"
              panels={[
                {
                  title: "Temperature",
                  unit: "°F",
                  band: { lo: days.map((d) => d.low_f), hi: days.map((d) => d.high_f), color: RED },
                  series: [{ label: "Overnight low", color: BLUE, kind: "line", values: days.map((d) => d.low_f) }],
                },
                {
                  title: "Sleep performance, 7-day avg",
                  unit: "%",
                  series: [{ label: "Sleep performance", color: PURPLE, kind: "line", values: sleep7 }],
                },
              ]}
            />
            <Legend
              items={[
                { label: "Low–high range", color: RED },
                { label: "Overnight low", color: BLUE },
                { label: "Sleep performance (7-day avg)", color: PURPLE },
              ]}
            />
          </div>

          <div className={`card ${styles.section}`} data-testid="chart-daylight">
            <div className="card-title">
              <span className="dot" style={{ background: AMBER, color: AMBER }} />
              Daylight and recovery
            </div>
            <Timeline
              testId="timeline-daylight"
              days={days}
              ariaLabel="Hours of daylight above your 7-day average recovery"
              panels={[
                {
                  title: "Daylight",
                  unit: "h",
                  series: [{ label: "Daylight", color: AMBER, kind: "line", values: days.map((d) => d.daylight_h) }],
                },
                {
                  title: "Recovery, 7-day avg",
                  unit: "%",
                  series: [{ label: "Recovery", color: GREEN, kind: "line", values: recovery7 }],
                },
              ]}
            />
            <Legend
              items={[
                { label: "Daylight hours", color: AMBER },
                { label: "Recovery (7-day avg)", color: GREEN },
              ]}
            />
          </div>

          {hasAq && (
            <div className={`card ${styles.section}`} data-testid="chart-air">
              <div className="card-title">
                <span className="dot" style={{ background: RED, color: RED }} />
                Air quality and HRV
              </div>
              <Timeline
                testId="timeline-air"
                days={days}
                ariaLabel="Daily average PM2.5 above your 7-day average HRV"
                panels={[
                  {
                    title: "PM2.5",
                    unit: "µg/m³",
                    series: [{ label: "PM2.5", color: RED, kind: "bars", values: days.map((d) => d.pm25) }],
                  },
                  {
                    title: "HRV, 7-day avg",
                    unit: "ms",
                    series: [{ label: "HRV", color: GREEN, kind: "line", values: hrv7 }],
                  },
                ]}
              />
              <Legend
                items={[
                  { label: "PM2.5 daily average", color: RED },
                  { label: "HRV (7-day avg)", color: GREEN },
                ]}
              />
            </div>
          )}

          <div className={styles.section}>
            <div className="card-title">Simple correlations</div>
            <div className="card-sub" style={{ marginTop: 4 }}>
              Pearson r between each pair, over every day that has both values (n). r runs from −1 to 1; near 0 means
              no straight-line link. Needs {MIN_PAIRED_DAYS} matched days.
            </div>
            <ul className={styles.pairs} data-testid="environment-pairs">
              {result.pairs.map((p) => (
                <PairCard key={p.key} p={p} />
              ))}
            </ul>
          </div>

          <div className={`card ${styles.section}`} data-testid="environment-caveat">
            <div className="card-title">Correlation isn&apos;t causation</div>
            <p className={styles.caveat}>
              These numbers show what tends to happen together in your data, not what causes what. Temperature,
              daylight, training, travel and illness all shift with the seasons, so a seasonal trend can look like a
              link between weather and recovery even when neither drives the other.
            </p>
            <p className={styles.caveat}>
              The weather is for {locationName}, not where you actually slept, and the overnight low is the outdoor
              low for the day you woke, not your bedroom temperature. Days are matched as calendar dates, which
              assumes you live in {locationName}&apos;s time zone. The 95% range is computed from an effective
              number of days, because one day&apos;s weather and readings are a lot like the next day&apos;s; an r under about
              0.3 is easily noise.
            </p>
          </div>
        </>
      )}
    </>
  );
}
