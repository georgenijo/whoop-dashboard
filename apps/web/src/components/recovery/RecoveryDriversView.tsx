import Link from "next/link";
import {
  DRIVER_WINDOWS,
  MIN_FACTOR_DAYS,
  MIN_GROUP_DAYS,
  type FactorReady,
  type FactorResult,
  type FactorTiming,
  type RecoveryDriversViewResult,
} from "@/lib/analytics/recoveryDriversView";
import { MIN_ABS_R, MIN_EFFECT_POINTS } from "@/lib/analytics/recoveryDrivers";
import styles from "./recoveryDriversView.module.css";

const ACCENT = "#00d4aa";
/** Effect (recovery points) at which a bar reaches the edge of its track. */
const BAR_FULL_POINTS = 20;

const TIMING_TEXT: Record<FactorTiming, string> = {
  night: "the night the recovery was scored from",
  cycle: "the previous Whoop day (wake to sleep)",
  day: "the calendar day before",
  morning: "the previous morning",
};

function shortDate(date: string): string {
  return new Date(`${date}T00:00:00Z`).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    timeZone: "UTC",
  });
}

/**
 * Signed interval bound. One decimal normally; a nonzero value that would
 * round to zero gets more decimals (up to 3, then "<0.001"), so a bound is
 * never displayed as zero unless it is zero.
 */
export function signedBound(v: number): string {
  const sign = v > 0 ? "+" : v < 0 ? "−" : "±";
  const abs = Math.abs(v);
  if (abs === 0) return "±0";
  for (let d = 1; d <= 3; d++) {
    const text = abs.toFixed(d);
    if (Number(text) !== 0) return `${sign}${text}`;
  }
  return `${sign}<0.001`;
}

const pts = (v: number) => {
  const r = Math.round(v);
  return `${r > 0 ? "+" : r < 0 ? "−" : "±"}${Math.abs(r)}`;
};

/** Position on the bar track, 0–100%, with 0 points at the centre. */
const pos = (v: number) => 50 + (Math.max(-BAR_FULL_POINTS, Math.min(BAR_FULL_POINTS, v)) / BAR_FULL_POINTS) * 50;

function EffectBar({ f }: { f: FactorReady }) {
  const left = Math.min(pos(0), pos(f.effect));
  const width = Math.abs(pos(f.effect) - pos(0));
  const tone = f.pattern !== "clear" ? styles.unclear : f.effect >= 0 ? styles.up : styles.down;
  return (
    <div
      className={styles.track}
      role="img"
      aria-label={`Effect ${pts(f.effect)} recovery points, 95% range ${signedBound(f.ciLow)} to ${signedBound(f.ciHigh)}`}
      data-testid={`bar-${f.key}`}
    >
      <span className={styles.zero} />
      <span
        className={styles.ci}
        style={{ left: `${pos(f.ciLow)}%`, width: `${Math.max(0.5, pos(f.ciHigh) - pos(f.ciLow))}%` }}
      />
      <span className={`${styles.fill} ${tone}`} style={{ left: `${left}%`, width: `${width}%` }} />
    </div>
  );
}

function ReadyRow({ f }: { f: FactorReady }) {
  return (
    <li
      className={`card ${styles.factor}`}
      data-testid={`factor-${f.key}`}
      data-status={f.status}
      data-pattern={f.pattern}
    >
      <div className={styles.factorHead}>
        <div>
          <div className={styles.name}>{f.label}</div>
          <div className={styles.timing}>from {TIMING_TEXT[f.timing]}</div>
        </div>
        <div className={styles.effectBlock}>
          <div className={`${styles.effect} ${f.pattern === "clear" ? (f.effect >= 0 ? styles.upText : styles.downText) : ""}`} data-testid={`effect-${f.key}`}>
            {pts(f.effect)}
          </div>
          <div className={styles.kSub}>recovery points</div>
        </div>
      </div>
      <EffectBar f={f} />
      <div className={styles.groups}>
        {[f.high, f.low].map((g, i) => (
          <div key={i} data-testid={`group-${f.key}-${i === 0 ? "high" : "low"}`}>
            <div className={styles.kLabel}>{g.label}</div>
            {g.range && <div className={styles.kSub}>{g.range}</div>}
            <div className={styles.kValue}>{Math.round(g.mean)}%</div>
            <div className={styles.kSub}>avg recovery · {g.n} days</div>
          </div>
        ))}
      </div>
      <div className={styles.stats} data-testid={`stats-${f.key}`}>
        {f.pattern === "clear" ? (
          <span className={styles.pill}>{f.strength} pattern</span>
        ) : (
          <span className={`${styles.pill} ${styles.muted}`}>no clear pattern</span>
        )}{" "}
        95% range <span data-testid={`ci-${f.key}`}>{signedBound(f.ciLow)} to {signedBound(f.ciHigh)}</span> (from {f.high.n} vs {f.low.n} days) · r{" "}
        {f.r >= 0 ? "+" : "−"}
        {Math.abs(f.r).toFixed(2)} (over all {f.n} days)
      </div>
    </li>
  );
}

function InsufficientRow({ f }: { f: FactorResult & { status: "insufficient" } }) {
  return (
    <li className={styles.thin} data-testid={`factor-${f.key}`} data-status={f.status}>
      <span className={styles.name}>{f.label}</span>
      <span className={styles.thinReason}>Not enough data — {f.reason.charAt(0).toLowerCase() + f.reason.slice(1)}</span>
    </li>
  );
}

export default function RecoveryDriversView({ result }: { result: RecoveryDriversViewResult }) {
  const { windowDays, start, today } = result;
  const ready = result.factors.filter((f): f is FactorReady => f.status === "ready");
  const insufficient = result.factors.filter(
    (f): f is FactorResult & { status: "insufficient" } => f.status === "insufficient",
  );
  const clear = ready.filter((f) => f.pattern === "clear").length;
  return (
    <>
      <div className="card" data-testid="drivers-hero">
        <div className={styles.head}>
          <div>
            <div className="card-title">
              <span className="dot" style={{ background: ACCENT, color: ACCENT }} />
              Recovery drivers
            </div>
            <div className="card-sub" style={{ marginTop: 4 }}>
              How your next-day recovery differs when each factor is high vs low · last {windowDays} days (
              {shortDate(start)}–{shortDate(today)}) · {result.recoveryDays} scored recovery days
            </div>
          </div>
          <nav className={styles.toggle} aria-label="Drivers window">
            {DRIVER_WINDOWS.map((w) => (
              <Link
                key={w}
                href={`/recovery/drivers?window=${w}`}
                aria-current={w === windowDays ? "page" : undefined}
              >
                {w} days
              </Link>
            ))}
          </nav>
        </div>
        <p className={styles.caveat} data-testid="drivers-caveat">
          <strong>Correlation, not cause.</strong> These are patterns in your own data. A factor that lines up with
          recovery may not be the reason for it. Illness, travel, stress or alcohol can move both at once, and one
          habit often travels with another.
        </p>
        <p className={styles.method}>
          Each recovery is paired with what came before it: the sleep it was scored from (duration, consistency,
          bedtime); the previous Whoop day, wake to sleep (strain, workouts, Whoop steps); the calendar day before
          (journal tags and mood, Apple Health steps); and the previous morning&apos;s HRV and resting HR. Same-morning
          HRV and RHR are left out because Whoop uses them to calculate recovery. Continuous factors compare your top
          third of days with your bottom third; days tied at a cutoff stay in the same group, so a group can be larger
          than a third. A factor needs {MIN_FACTOR_DAYS} paired days and {MIN_GROUP_DAYS} in
          each group. A &ldquo;clear pattern&rdquo; needs a correlation of |r| ≥ {MIN_ABS_R} (t ≥ 2) and a gap of at
          least {MIN_EFFECT_POINTS} points whose 95% range excludes zero. Consecutive days are not independent, so the
          95% ranges understate the real uncertainty.
        </p>
        {!result.enough ? (
          <div className="empty-state" data-testid="drivers-empty">
            <div className="title">Not enough data yet</div>
            <div className="sub">
              {result.recoveryDays} of {MIN_FACTOR_DAYS} scored recovery days in this window.
              {windowDays !== DRIVER_WINDOWS[DRIVER_WINDOWS.length - 1] ? " Try a longer window, or" : ""} keep
              wearing your strap and check back.
            </div>
          </div>
        ) : (
          <div className={styles.summary} data-testid="drivers-summary">
            {clear === 0
              ? "No factor lines up with your recovery clearly enough to call it in this window."
              : `${clear} of ${result.factors.length} factors show a clear pattern in this window.`}
          </div>
        )}
      </div>

      {result.enough && ready.length > 0 && (
        <ul className={styles.grid}>
          {ready.map((f) => (
            <ReadyRow key={f.key} f={f} />
          ))}
        </ul>
      )}

      {result.enough && insufficient.length > 0 && (
        <div className="card" style={{ marginTop: 24 }} data-testid="drivers-insufficient">
          <div className="card-title">Not enough data</div>
          <ul className={styles.thinList}>
            {insufficient.map((f) => (
              <InsufficientRow key={f.key} f={f} />
            ))}
          </ul>
        </div>
      )}

      {result.enough && result.journalDays === 0 && (
        <p className={styles.method} data-testid="drivers-no-journal">
          No journal entries in this window, so there are no journal-tag factors.
        </p>
      )}
    </>
  );
}
