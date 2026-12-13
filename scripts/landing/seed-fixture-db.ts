/**
 * Seed a throwaway SQLite database with a fully fictional athlete, for
 * marketing screenshots of the running web app. Nothing here is real health
 * data: every number comes from a seeded PRNG, the user is "Demo Athlete" with
 * an `.invalid` email and no Apple id, and the Whoop tokens are placeholders.
 *
 * Usage (from the repo root; the app's own modules are imported, so run it with
 * apps/web as the working directory and the `react-server` condition that the
 * app's `server-only` imports need):
 *
 *   mkdir -p /tmp/landing-fixture && rm -f /tmp/landing-fixture/whoop.db*
 *   cd apps/web
 *   TZ=America/New_York node --conditions=react-server --import tsx \
 *     ../../scripts/landing/seed-fixture-db.ts /tmp/landing-fixture/whoop.db
 *
 * It prints the fixture user id on the last line and writes
 * `<db dir>/fixture.env` (mode 600) with a throwaway VAULT_KEY and
 * JWT_SIGNING_KEY generated at runtime. Source that file when starting the app
 * and when running mint-session.ts so both sides share the keys.
 *
 * Safety: the script refuses any path that is not under the OS temp dir, is
 * under the repo's `shared/` directory, is the default canonical DB, or
 * already holds user rows. The schema comes from the app's own openWrite();
 * rows are written through the app's own upsert helpers where they exist.
 */
import { randomBytes } from "node:crypto";
import { closeSync, existsSync, mkdirSync, openSync, realpathSync, statSync, writeFileSync } from "node:fs";
import os from "node:os";
import path from "node:path";

process.env.TZ ||= "America/New_York";
const USER_TZ = "America/New_York";
const DAYS = 120;
const FIXTURE_EMAIL = "demo@example.invalid";
const FIXTURE_NAME = "Demo Athlete";

// ---------------------------------------------------------------------------
// Target path guard
// ---------------------------------------------------------------------------

function resolveTarget(arg: string | undefined): string {
  if (!arg) {
    console.error("usage: seed-fixture-db.ts <db-path under the OS temp dir>");
    process.exit(2);
  }
  const target = path.resolve(arg);
  const repoRoot = path.resolve(__dirname, "..", "..");
  const sharedDir = path.join(repoRoot, "shared");
  const canonical = path.join(sharedDir, "whoop_data.db");
  const canonicalFromCwd = path.resolve(process.cwd(), "..", "..", "shared", "whoop_data.db");
  const parent = path.dirname(target);
  if (!existsSync(parent)) {
    console.error(`refusing: parent directory ${parent} does not exist (mkdir it first)`);
    process.exit(2);
  }
  const real = path.join(realpathSync(parent), path.basename(target));
  const tmp = realpathSync(os.tmpdir());
  const inside = (child: string, dir: string) => child === dir || child.startsWith(dir + path.sep);
  const shared = existsSync(sharedDir) ? realpathSync(sharedDir) : sharedDir;
  if ([target, real].some((p) => p === canonical || p === canonicalFromCwd || inside(p, sharedDir) || inside(p, shared))) {
    console.error(`refusing: ${target} is the canonical database or under shared/`);
    process.exit(2);
  }
  if (!inside(real, tmp)) {
    console.error(`refusing: fixture databases must live under ${tmp}, got ${real}`);
    process.exit(2);
  }
  return real;
}

// ---------------------------------------------------------------------------
// Deterministic randomness + date helpers
// ---------------------------------------------------------------------------

function mulberry32(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
const rand = mulberry32(20260612);
const uniform = (a: number, b: number) => a + (b - a) * rand();
const gauss = () => {
  const u = Math.max(rand(), 1e-9);
  return Math.sqrt(-2 * Math.log(u)) * Math.cos(2 * Math.PI * rand());
};
const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));
const round1 = (v: number) => Math.round(v * 10) / 10;
const pick = <T>(xs: readonly T[]): T => xs[Math.floor(rand() * xs.length)];
function uuid(): string {
  const h = Array.from({ length: 32 }, () => Math.floor(rand() * 16).toString(16)).join("");
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-4${h.slice(13, 16)}-a${h.slice(17, 20)}-${h.slice(20)}`;
}

const dateParts = new Intl.DateTimeFormat("en-CA", { timeZone: USER_TZ, year: "numeric", month: "2-digit", day: "2-digit" });
const localDate = (ms: number) => dateParts.format(new Date(ms));
const tzParts = new Intl.DateTimeFormat("en-US", {
  timeZone: USER_TZ, hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit",
  hour: "2-digit", minute: "2-digit", second: "2-digit",
});
function offsetMin(ms: number): number {
  const p = Object.fromEntries(tzParts.formatToParts(new Date(ms)).map((x) => [x.type, x.value]));
  const asUtc = Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute, +p.second);
  return Math.round((asUtc - Math.floor(ms / 1000) * 1000) / 60000);
}
/** UTC ms for a wall-clock time on a local calendar date. Minutes may overflow (e.g. 25h). */
function localMs(date: string, minutesOfDay: number): number {
  const [y, m, d] = date.split("-").map(Number);
  const guess = Date.UTC(y, m - 1, d, 0, Math.round(minutesOfDay));
  let ms = guess - offsetMin(guess) * 60000;
  ms = guess - offsetMin(ms) * 60000;
  return ms;
}
function offsetString(ms: number): string {
  const o = offsetMin(ms);
  const sign = o < 0 ? "-" : "+";
  const a = Math.abs(o);
  return `${sign}${String(Math.floor(a / 60)).padStart(2, "0")}:${String(a % 60).padStart(2, "0")}`;
}
const addDays = (date: string, n: number) => {
  const [y, m, d] = date.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d + n)).toISOString().slice(0, 10);
};
const weekday = (date: string) => new Date(`${date}T12:00:00Z`).getUTCDay(); // 0 = Sunday
const WEEKDAY_NAMES = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
const iso = (ms: number) => new Date(ms).toISOString();

// ---------------------------------------------------------------------------
// Workout profiles
// ---------------------------------------------------------------------------

type Profile = {
  key: string;
  sport: string;
  dur: [number, number]; // minutes
  avgHr: [number, number];
  maxHr: [number, number];
  strain: [number, number];
  zones: [number, number, number, number, number, number];
  kjPerMin: number;
  paceMinPerKm?: [number, number];
  speedKmh?: [number, number];
  startMinute: [number, number]; // local minute of day
};

const PROFILES: Record<string, Profile> = {
  runEasy: { key: "runEasy", sport: "running", dur: [38, 58], avgHr: [146, 152], maxHr: [163, 171], strain: [8.6, 10.8], zones: [0.02, 0.08, 0.22, 0.5, 0.17, 0.01], kjPerMin: 55, paceMinPerKm: [5.6, 6.2], startMinute: [1050, 1110] },
  runIntervals: { key: "runIntervals", sport: "running", dur: [48, 58], avgHr: [156, 162], maxHr: [182, 188], strain: [12.8, 14.8], zones: [0.03, 0.06, 0.13, 0.28, 0.38, 0.12], kjPerMin: 64, paceMinPerKm: [5.0, 5.4], startMinute: [1050, 1110] },
  runLong: { key: "runLong", sport: "running", dur: [75, 100], avgHr: [145, 150], maxHr: [162, 170], strain: [12.0, 14.0], zones: [0.02, 0.07, 0.3, 0.48, 0.12, 0.01], kjPerMin: 55, paceMinPerKm: [5.9, 6.3], startMinute: [510, 570] },
  ride: { key: "ride", sport: "cycling", dur: [60, 75], avgHr: [134, 142], maxHr: [160, 168], strain: [8.8, 11.0], zones: [0.04, 0.12, 0.34, 0.38, 0.11, 0.01], kjPerMin: 45, speedKmh: [26, 29], startMinute: [1020, 1080] },
  rideLong: { key: "rideLong", sport: "cycling", dur: [105, 150], avgHr: [133, 139], maxHr: [158, 166], strain: [12.4, 14.6], zones: [0.05, 0.14, 0.4, 0.33, 0.08, 0], kjPerMin: 46, speedKmh: [27, 30], startMinute: [480, 540] },
  strength: { key: "strength", sport: "weightlifting", dur: [50, 68], avgHr: [112, 122], maxHr: [145, 158], strain: [7.2, 9.8], zones: [0.12, 0.34, 0.32, 0.17, 0.05, 0], kjPerMin: 35, startMinute: [1050, 1110] },
  yoga: { key: "yoga", sport: "yoga", dur: [35, 50], avgHr: [86, 94], maxHr: [110, 120], strain: [3.1, 4.4], zones: [0.3, 0.55, 0.13, 0.02, 0, 0], kjPerMin: 18, startMinute: [1140, 1200] },
  hike: { key: "hike", sport: "hiking", dur: [90, 150], avgHr: [118, 126], maxHr: [142, 152], strain: [8.8, 11.2], zones: [0.07, 0.28, 0.42, 0.2, 0.03, 0], kjPerMin: 38, speedKmh: [4.3, 5.0], startMinute: [540, 600] },
};

function scheduleFor(date: string, weekIndex: number): Profile | null {
  switch (weekday(date)) {
    case 1: return PROFILES.strength;
    case 2: return PROFILES.runEasy;
    case 3: return rand() < 0.55 ? PROFILES.ride : PROFILES.yoga;
    case 4: return PROFILES.runIntervals;
    case 5: return rand() < 0.7 ? PROFILES.strength : PROFILES.yoga;
    case 6: return weekIndex % 2 === 0 ? PROFILES.rideLong : PROFILES.runLong;
    default: return rand() < 0.5 ? PROFILES.hike : null;
  }
}

type FixtureWorkout = {
  id: string; date: string; profile: Profile; startMs: number; endMs: number;
  durMin: number; strain: number; avgHr: number; maxHr: number; distanceM: number | null;
};

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------

async function main() {
  const dbFile = resolveTarget(process.argv[2]);
  if (!existsSync(dbFile)) closeSync(openSync(dbFile, "w")); // openWrite() will not create a file
  else if (statSync(dbFile).isDirectory()) throw new Error(`${dbFile} is a directory`);

  process.env.WHOOP_DB_PATH = dbFile;
  const envFile = path.join(path.dirname(dbFile), "fixture.env");
  const vaultKey = process.env.VAULT_KEY || randomBytes(32).toString("base64");
  const jwtKey = process.env.JWT_SIGNING_KEY || randomBytes(48).toString("base64");
  process.env.VAULT_KEY = vaultKey;
  process.env.JWT_SIGNING_KEY = jwtKey;
  for (const k of ["ANTHROPIC_API_KEY", "CURSOR_API_KEY", "WHOOP_CLIENT_ID", "WHOOP_CLIENT_SECRET"]) delete process.env[k];

  const { openWrite, closeConnections } = await import("@/lib/db/connection");
  const upsert = await import("@/lib/whoop/upsert");
  const { upsertIntegration } = await import("@/lib/db/integrations");
  const { upsertUserSettings } = await import("@/lib/db/user_settings");
  const { createChatThread, addChatMessages, setChatThreadContext, setChatThreadTitle } = await import("@/lib/db/coach");
  const { saveWorkoutPlan } = await import("@/lib/db/plans");
  const { saveInsight } = await import("@/lib/db/summary");

  const db = openWrite();
  if (!db) throw new Error("openWrite() returned null for " + dbFile);

  // Refuse a database that already holds a real user or any domain data.
  const identities = (db.prepare("SELECT COUNT(*) AS n FROM users WHERE id <> 1 OR email IS NOT NULL OR name IS NOT NULL OR apple_sub IS NOT NULL").get() as { n: number }).n;
  const domainRows = ["recovery", "cycles", "sleep", "workouts", "chat_threads", "integrations"].reduce(
    (sum, t) => sum + (db.prepare(`SELECT COUNT(*) AS n FROM ${t}`).get() as { n: number }).n, 0);
  if (identities > 0 || domainRows > 0) {
    closeConnections();
    console.error(`refusing: ${dbFile} already has user rows (${identities} users, ${domainRows} domain rows). Delete it and rerun.`);
    process.exit(2);
  }

  const now = Date.now();
  const today = localDate(now);
  const userId = Number(
    db.prepare("INSERT INTO users (email, name, timezone) VALUES (?, ?, ?)").run(FIXTURE_EMAIL, FIXTURE_NAME, USER_TZ).lastInsertRowid,
  );

  upsertUserSettings({
    user_id: userId,
    tz: USER_TZ,
    timezone: USER_TZ,
    onboarded_at: new Date(now - 130 * 86400000).toISOString(),
    coach_goals: ["improve_recovery", "run_faster", "build_strength"],
    distance_unit: "km",
  });
  upsertIntegration({
    user_id: userId,
    provider: "whoop",
    access_token: "fixture-access-token-not-a-real-credential",
    refresh_token: "fixture-refresh-token-not-a-real-credential",
    expires_at: new Date(now + 30 * 86400000).toISOString(),
    scope: "offline read:recovery read:cycles read:sleep read:workout read:body_measurement",
    token_type: "bearer",
  });

  // ------------------------------------------------------------------ days
  const dates = Array.from({ length: DAYS }, (_, i) => addDays(today, -(DAYS - 1 - i)));
  const napDays = new Set<string>([5, 19, 33, 47, 70, 96].map((i) => dates[i]));
  const hardTail = new Set(dates.slice(-4)); // keep the last few days' sessions deterministic

  let r = 0.2; // latent readiness
  let prevStrain = 9;
  const wakeMsByDate = new Map<string, number>();
  type DayPlan = {
    date: string; wakeMs: number; sleepId: string; sleepH: number;
    recovery: number; hrv: number; rhr: number; workouts: FixtureWorkout[]; dayStrain: number;
  };
  const plans: DayPlan[] = [];

  dates.forEach((date, idx) => {
    const dow = weekday(date);
    const weekend = dow === 5 || dow === 6;
    const sleepH = clamp(7.3 + (weekend ? 0.45 : 0) + 0.38 * gauss() + 0.25 * r, 6.5, 8.5);
    r = clamp(0.5 * r + 0.75 * gauss() * 0.8 - 0.07 * (prevStrain - 9.5), -2, 1.9);
    const recovery = clamp(Math.round(63 + 15 * r + 5 * (sleepH - 7.4) + 4 * gauss()), 24, 97);
    const hrv = round1(clamp(68 + 8 * r + 2.5 * (sleepH - 7.4) + 3 * gauss(), 46, 92));
    const rhr = clamp(Math.round(52.5 - 1.8 * r + 0.9 * gauss() + (sleepH < 7 ? 0.8 : 0)), 48, 58);

    const wakeMin = 6 * 60 + (weekend ? 40 : 10) + Math.round(uniform(0, 55));
    const wakeMs = localMs(date, wakeMin);
    wakeMsByDate.set(date, wakeMs);

    const isToday = date === today;
    const profile = isToday ? null : (!hardTail.has(date) && rand() < 0.12 ? null : scheduleFor(date, Math.floor(idx / 7)));
    const workouts: FixtureWorkout[] = [];
    if (profile) {
      const durMin = Math.round(uniform(...profile.dur));
      const startMs = localMs(date, uniform(...profile.startMinute));
      let distanceM: number | null = null;
      if (profile.paceMinPerKm) distanceM = Math.round((durMin / uniform(...profile.paceMinPerKm)) * 1000 / 10) * 10;
      else if (profile.speedKmh) distanceM = Math.round((durMin / 60) * uniform(...profile.speedKmh) * 1000 / 10) * 10;
      workouts.push({
        id: uuid(), date, profile, startMs, endMs: startMs + durMin * 60000, durMin,
        strain: round1(uniform(...profile.strain)),
        avgHr: Math.round(uniform(...profile.avgHr)), maxHr: Math.round(uniform(...profile.maxHr)),
        distanceM,
      });
    }
    const base = uniform(6.0, 8.0);
    const wMax = workouts.reduce((m, w) => Math.max(m, w.strain), 0);
    let dayStrain = workouts.length ? Math.min(18.4, Math.max(base, wMax + 0.25 * base)) : base;
    if (isToday) dayStrain = 5.4;
    dayStrain = round1(dayStrain);
    prevStrain = dayStrain;
    plans.push({ date, wakeMs, sleepId: uuid(), sleepH, recovery, hrv, rhr, workouts, dayStrain });
  });

  // Today: a "yellow" morning after a hard Thursday/Saturday, so the coach has something to say.
  const last = plans[plans.length - 1];
  last.recovery = 61;
  last.hrv = 61.4;
  last.rhr = 54;
  last.sleepH = 7.12;

  // ----------------------------------------------------------- write rows
  const { upsertSleep, upsertRecovery, upsertCycle, upsertWorkout, upsertBodyMeasurement, recomputeDailySummary } = upsert;

  plans.forEach((p, idx) => {
    const nextWake = idx + 1 < plans.length ? plans[idx + 1].wakeMs : null;
    const asleepMs = Math.round(p.sleepH * 3600000);
    const awakeFrac = uniform(0.06, 0.1);
    const inBedMs = Math.round(asleepMs / (1 - awakeFrac));
    const awakeMs = inBedMs - asleepMs;
    const deepMs = Math.round(asleepMs * uniform(0.16, 0.21));
    const remMs = Math.round(asleepMs * uniform(0.2, 0.25));
    const lightMs = asleepMs - deepMs - remMs;
    const sleepStart = p.wakeMs - inBedMs;
    const baseline = 27_360_000;
    const debt = Math.round(uniform(0.1, 0.45) * 3600000);
    const strainNeed = Math.round(uniform(0.15, 0.45) * 3600000);
    const need = baseline + debt + strainNeed;
    const offset = offsetString(p.wakeMs);

    upsertSleep(
      {
        id: p.sleepId, start: iso(sleepStart), end: iso(p.wakeMs), timezone_offset: offset, nap: false, score_state: "SCORED",
        score: {
          sleep_performance_percentage: Math.round(clamp((asleepMs / need) * 100, 62, 100)),
          sleep_efficiency_percentage: round1((asleepMs / inBedMs) * 100),
          sleep_consistency_percentage: Math.round(clamp(78 + 8 * gauss(), 55, 97)),
          respiratory_rate: round1(uniform(14.6, 16.4)),
          stage_summary: {
            total_in_bed_time_milli: inBedMs, total_light_sleep_time_milli: lightMs, total_slow_wave_sleep_time_milli: deepMs,
            total_rem_sleep_time_milli: remMs, total_awake_time_milli: awakeMs,
            disturbance_count: Math.round(uniform(7, 17)), sleep_cycle_count: Math.round(uniform(4, 6)),
          },
          sleep_needed: { baseline_milli: baseline, need_from_sleep_debt_milli: debt, need_from_recent_strain_milli: strainNeed, need_from_recent_nap_milli: 0 },
        },
      },
      userId, USER_TZ,
    );

    if (napDays.has(p.date)) {
      const napStart = localMs(p.date, 14 * 60 + Math.round(uniform(0, 50)));
      const napMs = Math.round(uniform(24, 48) * 60000);
      upsertSleep(
        {
          id: uuid(), start: iso(napStart), end: iso(napStart + napMs), timezone_offset: offsetString(napStart), nap: true, score_state: "SCORED",
          score: {
            sleep_performance_percentage: null, sleep_efficiency_percentage: round1(uniform(86, 94)), sleep_consistency_percentage: null,
            respiratory_rate: round1(uniform(14.8, 16)),
            stage_summary: {
              total_in_bed_time_milli: napMs, total_light_sleep_time_milli: Math.round(napMs * 0.62), total_slow_wave_sleep_time_milli: Math.round(napMs * 0.2),
              total_rem_sleep_time_milli: Math.round(napMs * 0.1), total_awake_time_milli: Math.round(napMs * 0.08), disturbance_count: 1, sleep_cycle_count: 1,
            },
            sleep_needed: { baseline_milli: 0, need_from_sleep_debt_milli: 0, need_from_recent_strain_milli: 0, need_from_recent_nap_milli: 0 },
          },
        },
        userId, USER_TZ,
      );
    }

    const cycleId = 7_400_000_000 + idx;
    upsertRecovery(
      {
        cycle_id: cycleId, sleep_id: p.sleepId, score_state: "SCORED", created_at: iso(p.wakeMs + 4 * 60000),
        score: {
          recovery_score: p.recovery, hrv_rmssd_milli: p.hrv, resting_heart_rate: p.rhr,
          spo2_percentage: round1(uniform(95.8, 98.4)), skin_temp_celsius: round1(uniform(33.6, 34.5)),
        },
      },
      userId, USER_TZ,
    );

    const workoutMax = p.workouts.reduce((m, w) => Math.max(m, w.maxHr), 0);
    const isToday = p.date === today;
    const steps = isToday
      ? 4820
      : Math.round(6200 + 1100 * gauss() + p.workouts.reduce((s, w) => s + (w.profile.key.startsWith("run") ? (w.distanceM ?? 0) * 1.25 : w.profile.key === "hike" ? 8500 : w.profile.key.startsWith("ride") ? 700 : 1800), 0));
    upsertCycle(
      {
        id: cycleId, created_at: iso(p.wakeMs), updated_at: isToday ? iso(now) : iso(nextWake ?? p.wakeMs),
        start: iso(p.wakeMs), ...(nextWake ? { end: iso(nextWake) } : {}), score_state: "SCORED", step_count: steps,
        score: {
          strain: p.dayStrain, kilojoule: Math.round(4800 + 560 * p.dayStrain + 250 * gauss()),
          average_heart_rate: Math.round(uniform(64, 73)), max_heart_rate: workoutMax || Math.round(uniform(118, 136)),
        },
      },
      userId, USER_TZ,
    );

    for (const w of p.workouts) {
      const z = w.profile.zones.map((f) => Math.round(f * w.durMin * 60000));
      z[0] += w.durMin * 60000 - z.reduce((a, b) => a + b, 0);
      upsertWorkout(
        {
          id: w.id, start: iso(w.startMs), end: iso(w.endMs), sport_name: w.profile.sport, score_state: "SCORED",
          score: {
            average_heart_rate: w.avgHr, max_heart_rate: w.maxHr, strain: w.strain,
            kilojoule: Math.round(w.durMin * w.profile.kjPerMin * uniform(0.95, 1.05)), distance_meter: w.distanceM,
            zone_durations: { zone_zero_milli: z[0], zone_one_milli: z[1], zone_two_milli: z[2], zone_three_milli: z[3], zone_four_milli: z[4], zone_five_milli: z[5] },
          },
        },
        userId, USER_TZ,
      );
    }
  });

  upsertBodyMeasurement({ height_meter: 1.78, weight_kilogram: 74.6, max_heart_rate: 190 }, userId);
  for (const p of plans) recomputeDailySummary(p.date, userId);

  // -------------------------------------------------------- derived facts
  const n = plans.length;
  const lastDays = plans.slice(-30);
  const avg = (xs: number[]) => xs.reduce((a, b) => a + b, 0) / xs.length;
  const hrvBase = round1(avg(lastDays.slice(0, -1).map((p) => p.hrv)));
  const rhrBase = Math.round(avg(lastDays.slice(0, -1).map((p) => p.rhr)));
  const hrvDeltaPct = Math.round(((last.hrv - hrvBase) / hrvBase) * 100);
  const recentHard = plans.slice(-4, -1).flatMap((p) => p.workouts).sort((a, b) => b.strain - a.strain)[0];
  const lastNight = db.prepare("SELECT performance FROM sleep WHERE user_id = ? AND date = ? AND COALESCE(nap,0)=0").get(userId, today) as { performance: number } | undefined;
  const sleepPerf = Math.round(lastNight?.performance ?? 86);
  const yesterday = plans[n - 2];
  const hardName = recentHard ? WEEKDAY_NAMES[weekday(recentHard.date)] : "Saturday";
  const hardSport = recentHard ? recentHard.profile.sport : "cycling";
  const hardStrain = recentHard ? recentHard.strain.toFixed(1) : "13.5";
  const week7 = plans.slice(-8, -1);
  const hardDays7 = week7.filter((p) => p.dayStrain >= 14).length;
  const hrv14 = plans.slice(-14);

  // ---------------------------------------------------------- the insight
  saveInsight(
    userId, today,
    `## Key Findings
- Recovery is ${last.recovery}% this morning with HRV at ${last.hrv} ms, about ${Math.abs(hrvDeltaPct)}% ${hrvDeltaPct < 0 ? "below" : "above"} your 30-day baseline of ${hrvBase} ms.
- Resting heart rate is ${last.rhr} bpm against a ${rhrBase} bpm baseline, and last night's sleep performance was ${sleepPerf}%.

## Trends
- HRV has held within a narrow band for two weeks; the dips line up with your hard ${hardSport} days.
- Sleep is steady at ${(plans.slice(-14).reduce((s, p) => s + p.sleepH, 0) / 14).toFixed(1)} h per night over the last two weeks.

## Action Items
- Keep today to Zone 2 or a short, controlled session.
- Aim for lights-out by 10:30 pm to bank sleep ahead of the week.

## Watch Out
- ${hardDays7} high-strain day${hardDays7 === 1 ? "" : "s"} in the last 7. Another hard effort today would stack on ${hardName}'s ${hardStrain} strain.`,
    "km",
  );

  // ----------------------------------------------------------- workout plans
  const planA = saveWorkoutPlan(userId, {
    title: "Half-marathon build, week 6",
    tag: "Recovery-tuned",
    description: "Four runs and two strength sessions a week. Quality sessions scale with the morning's recovery score.",
    make_active: true,
    plan: {
      days: [
        { name: "Monday", focus: "Lower body strength", intensity: "moderate", exercises: [
          { name: "Back Squat", scheme: "4 × 5" }, { name: "Romanian Deadlift", scheme: "3 × 8" },
          { name: "Walking Lunge", scheme: "3 × 12 each" }, { name: "Single-leg Calf Raise", scheme: "3 × 15" } ] },
        { name: "Tuesday", focus: "Easy aerobic run", intensity: "reduced", exercises: [
          { name: "Easy run, Zone 2", scheme: "45 min", note: "Conversational pace" }, { name: "Strides", scheme: "4 × 20 s" } ] },
        { name: "Thursday", focus: "Intervals", intensity: "hard", exercises: [
          { name: "Warm-up jog", scheme: "12 min" }, { name: "5 min at threshold", scheme: "4 × 5 min", note: "2 min jog recovery. Drop to 3 reps if recovery < 50%." },
          { name: "Cool-down jog", scheme: "10 min" } ] },
        { name: "Friday", focus: "Upper body strength", intensity: "moderate", exercises: [
          { name: "Bench Press", scheme: "4 × 6" }, { name: "Weighted Pull-up", scheme: "4 × 6" }, { name: "Overhead Press", scheme: "3 × 8" } ] },
        { name: "Saturday", focus: "Long run or ride", intensity: "hard", exercises: [
          { name: "Long run", scheme: "85 min", note: "Alternate with a 2 h ride every other week" } ] },
        { name: "Sunday", focus: "Mobility and recovery", intensity: "rest", exercises: [
          { name: "Yoga flow", scheme: "40 min" }, { name: "Easy walk", scheme: "30 min" } ] },
      ],
      why: `HRV is steady around ${hrvBase} ms, so the two quality sessions stay. Intervals drop to three reps on any morning under 50% recovery, and the long run moves to Sunday after two consecutive red days.`,
    },
    recovery_context: { recovery_score: last.recovery, hrv_trend_pct: hrvDeltaPct, note: "Authored on a mid-recovery morning." },
  });
  const planB = saveWorkoutPlan(userId, {
    title: "Low-recovery day: Zone 2 and mobility",
    tag: "Today",
    description: "A fallback session for mornings when recovery lands in the yellow.",
    plan: {
      days: [
        { name: "Today", focus: "Aerobic base", intensity: "reduced", exercises: [
          { name: "Zone 2 run or spin", scheme: "40 min", note: "Keep heart rate under 150 bpm" },
          { name: "Hip and ankle mobility", scheme: "10 min" }, { name: "Breathing reset", scheme: "5 min" } ] },
      ],
      why: `Recovery ${last.recovery}% with HRV ${Math.abs(hrvDeltaPct)}% ${hrvDeltaPct < 0 ? "under" : "over"} baseline: keep the engine ticking over without adding strain.`,
    },
    recovery_context: { recovery_score: last.recovery, hrv_trend_pct: hrvDeltaPct },
  });
  db.prepare("UPDATE workout_plans SET created_at = ?, updated_at = ? WHERE id = ?").run(iso(now - 6 * 86400000), iso(now - 6 * 86400000), planA!.id);
  db.prepare("UPDATE workout_plans SET created_at = ?, updated_at = ? WHERE id = ?").run(iso(now - 11 * 60000), iso(now - 11 * 60000), planB!.id);

  // --------------------------------------------------------- coach threads
  const olderThreads: Array<{ title: string; daysAgo: number; q: string; a: string }> = [
    {
      title: "Weekly training review", daysAgo: 6,
      q: "Can you review my week of training?",
      a: `You covered **${week7.reduce((s, p) => s + p.workouts.length, 0)} sessions** in the last seven days with a good mix of running, strength and one long aerobic effort.\n\nThe pattern to protect: hard days are spaced at least 48 hours apart, and your HRV has recovered to baseline between them.`,
    },
    {
      title: "Sleep debt check", daysAgo: 13,
      q: "Am I carrying sleep debt?",
      a: `A little. Over the last two weeks you averaged ${(hrv14.reduce((s, p) => s + p.sleepH, 0) / 14).toFixed(1)} hours asleep against roughly 8 hours of need.\n\nTwo earlier bedtimes this week would close most of the gap.`,
    },
    {
      title: "Race pacing", daysAgo: 21,
      q: "What pace should I target for a 10K in six weeks?",
      a: `Your recent tempo work suggests a goal pace near 4:55 per km is realistic. Build it in with one threshold session a week and keep the long run easy.`,
    },
  ];
  // Real replies store the provider's content blocks. The thread reader's
  // visibility clause treats a NULL `blocks` column on an assistant row as
  // hidden (SQL NULL logic), so fixture replies carry a plain text block.
  const textBlocks = (text: string) => [{ type: "text", text }];
  const stamp = (threadId: number, ms: number) => {
    db.prepare("UPDATE chat_threads SET created_at = ?, updated_at = ? WHERE id = ?").run(iso(ms).replace("T", " ").slice(0, 19), iso(ms).replace("T", " ").slice(0, 19), threadId);
    db.prepare("UPDATE chat_messages SET created_at = ? WHERE thread_id = ?").run(iso(ms), threadId);
  };
  for (const t of olderThreads) {
    const th = createChatThread(userId, t.title)!;
    addChatMessages(th.id, [{ role: "user", content: t.q }, { role: "assistant", content: t.a, blocks: textBlocks(t.a) }]);
    stamp(th.id, now - t.daysAgo * 86400000);
  }

  const main = createChatThread(userId, "Should I do intervals today?")!;
  setChatThreadTitle(main.id, "Should I do intervals today?");
  const ids = {
    snap: "toolu_fixture_snapshot_01",
    work: "toolu_fixture_workouts_01",
    plan: "toolu_fixture_save_plan_01",
  };
  const start7 = addDays(today, -6);
  const start14 = addDays(today, -13);
  const answer1 = `**Short version: do them, but trim the volume.** Recovery is ${last.recovery}% (yellow), so this is a day to nudge fitness without digging a hole.

- **HRV ${last.hrv} ms** is ${Math.abs(hrvDeltaPct)}% ${hrvDeltaPct < 0 ? "below" : "above"} your 30-day baseline of ${hrvBase} ms, and resting heart rate is ${last.rhr} bpm (baseline ${rhrBase}).
- You slept to ${sleepPerf}% performance, which is fine but not banked.
- ${hardName}'s ${hardSport} reached ${hardStrain} strain, and yesterday finished at ${yesterday.dayStrain.toFixed(1)}, so you have stacked ${hardDays7} high-strain days this week.

I would swap the full 4 × 5 minute threshold session for **3 × 5 minutes with a longer jog recovery**, and stop early if heart rate will not settle between reps.`;
  const blocks1 = [
    {
      version: 1, type: "metric_strip", fallback: `Recovery ${last.recovery}%, HRV ${last.hrv} ms, RHR ${last.rhr} bpm, sleep ${sleepPerf}%.`,
      metrics: [
        { label: "Recovery", value: last.recovery, display_value: `${last.recovery}`, unit: "%", direction: "down", tone: "warning" },
        { label: "HRV", value: last.hrv, display_value: `${last.hrv}`, unit: "ms", direction: hrvDeltaPct < 0 ? "down" : "up", tone: "warning" },
        { label: "Resting HR", value: last.rhr, display_value: `${last.rhr}`, unit: "bpm", direction: "up", tone: "neutral" },
        { label: "Sleep", value: sleepPerf, display_value: `${sleepPerf}`, unit: "%", direction: "neutral", tone: "positive" },
      ],
    },
    {
      version: 1, type: "chart", title: "HRV, last 14 days", fallback: `HRV over 14 days, baseline ${hrvBase} ms.`,
      labels: hrv14.map((p) => p.date.slice(5)),
      series: [{ id: "hrv", label: "HRV", unit: "ms", kind: "line", values: hrv14.map((p) => p.hrv) }],
      references: [{ label: "30-day baseline", value: hrvBase, unit: "ms" }],
      anomalies: [{ index: hrv14.length - 1, label: "Today" }],
    },
    {
      version: 1, type: "action_plan", title: "Today's plan", fallback: "Trim intervals to 3 reps, easy cool-down, early night.",
      sections: [
        { timeframe: "today", items: ["Warm up 12 minutes, then 3 × 5 minutes at threshold with 3 minutes easy jog between", "Cool down 10 minutes and stretch calves and hips"] },
        { timeframe: "tonight", items: ["In bed by 10:30 pm, no screens for the last 30 minutes"] },
        { timeframe: "conditional", items: ["If HRV is still below baseline tomorrow, keep it to an easy 40 minute run"] },
      ],
    },
  ];
  const workLog1 = {
    version: 1 as const, status: "complete" as const, duration_ms: 11_400,
    notes: ["Pulling this morning's recovery and the last week of training."],
    tools: [
      {
        id: ids.snap, name: "query_daily_snapshot", input: { start_date: start7, end_date: today }, state: "complete" as const, status: "ok" as const,
        duration_ms: 84, rows: 7,
        response: { rows: plans.slice(-7).map((p) => ({ date: p.date, recovery_score: p.recovery, hrv: p.hrv, rhr: p.rhr, day_strain: p.dayStrain })) },
      },
      {
        id: ids.work, name: "query_workouts", input: { start_date: start14, end_date: today }, state: "complete" as const, status: "ok" as const,
        duration_ms: 61, rows: plans.slice(-14).reduce((s, p) => s + p.workouts.length, 0),
        response: { rows: plans.slice(-14).flatMap((p) => p.workouts).map((w) => ({ date: w.date, sport: w.profile.sport, duration_min: w.durMin, strain: w.strain, avg_hr: w.avgHr })) },
      },
    ],
  };
  addChatMessages(main.id, [
    { role: "user", content: "Should I do intervals today?" },
    { role: "assistant", content: answer1, blocks: textBlocks(answer1), work_log: workLog1, presentation_blocks: blocks1 as never },
  ]);

  const answer2 = `Done. I saved a **low-recovery fallback** to your Plans page so it is ready on mornings like this one: 40 minutes of Zone 2, ten minutes of mobility and a short breathing reset.

Your active half-marathon build stays as it is. Thursday's intervals already drop to three reps when recovery lands under 50%.`;
  addChatMessages(main.id, [
    { role: "user", content: "Save a lighter backup session for days like this." },
    {
      role: "assistant", content: answer2, blocks: textBlocks(answer2),
      work_log: {
        version: 1, status: "complete", duration_ms: 6_800, notes: [],
        tools: [
          {
            id: ids.plan, name: "save_workout_plan", input: { title: planB!.title, tag: "Today", make_active: false }, state: "complete", status: "ok",
            duration_ms: 42, rows: 1, response: { id: planB!.id, title: planB!.title, is_active: false },
          },
        ],
      },
    },
  ]);
  stamp(main.id, now - 6 * 60000);
  db.prepare("UPDATE chat_messages SET created_at = ? WHERE thread_id = ? AND role = 'user' AND content LIKE 'Should I%'").run(iso(now - 9 * 60000), main.id);
  db.prepare("UPDATE chat_messages SET created_at = ? WHERE thread_id = ? AND role = 'assistant' AND content LIKE '**Short version%'").run(iso(now - 8 * 60000), main.id);
  setChatThreadContext(userId, main.id, { tokens: 14_200, approximate: false });

  closeConnections();

  writeFileSync(envFile, `VAULT_KEY=${vaultKey}\nJWT_SIGNING_KEY=${jwtKey}\nWHOOP_DB_PATH=${dbFile}\nTZ=${process.env.TZ}\n`, { mode: 0o600 });
  mkdirSync(path.dirname(envFile), { recursive: true });
  console.log(`seeded ${dbFile} (${DAYS} days ending ${today}); keys written to ${envFile}`);
  console.log(`user id: ${userId}`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
