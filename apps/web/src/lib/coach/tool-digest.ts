// Small, computed "what did Coach look at" digest for a tool call. Pure and
// client-agnostic: no server-only import, so it is unit-testable. Every figure
// comes from the tool's own response; nothing is inferred or invented. No
// distances anywhere (the unit preference lives client-side).

export type ToolDigestPoint = { date: string; value: number; note?: string };
export type ToolDigest = {
  range?: { start: string; end: string };
  summary?: string;
  series?: { label: string; unit: string | null; points: ToolDigestPoint[] };
};

const MAX_POINTS = 120;
const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

type Rec = Record<string, unknown>;

function isRec(value: unknown): value is Rec {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isDate(value: unknown): value is string {
  return typeof value === "string" && DATE_RE.test(value);
}

function num(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) ? value : null;
}

function recs(value: unknown): Rec[] {
  return Array.isArray(value) ? value.filter(isRec) : [];
}

export function toolRange(input: unknown): { start: string; end: string } | undefined {
  if (!isRec(input)) return undefined;
  const { start_date: start, end_date: end } = input;
  if (!isDate(start) || !isDate(end)) return undefined;
  return { start, end };
}

// ---------------------------------------------------------------- formatting

function fmtDate(date: string): string {
  const month = MONTHS[Number(date.slice(5, 7)) - 1];
  return month ? `${month} ${Number(date.slice(8, 10))}` : date;
}

function fmtInt(value: number): string {
  return Math.round(value).toLocaleString("en-US");
}

function fmtDuration(ms: number): string {
  const totalMin = Math.round(ms / 60_000);
  const h = Math.floor(totalMin / 60);
  const m = totalMin % 60;
  if (h === 0) return `${m}m`;
  return m === 0 ? `${h}h` : `${h}h ${m}m`;
}

function round(value: number, dp: number): number {
  const f = 10 ** dp;
  return Math.round(value * f) / f;
}

const WORDS = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"];
function count(n: number): string {
  return WORDS[n] ?? String(n);
}

function plural(n: number, one: string, many = `${one}s`): string {
  return `${n} ${n === 1 ? one : many}`;
}

function avg(values: number[]): number | null {
  return values.length ? values.reduce((a, b) => a + b, 0) / values.length : null;
}

function joinList(items: string[]): string {
  if (items.length <= 1) return items.join("");
  return `${items.slice(0, -1).join(", ")} and ${items[items.length - 1]}`;
}

function dayCount(range: { start: string; end: string } | undefined): number | null {
  if (!range) return null;
  const n = Math.round((Date.parse(range.end) - Date.parse(range.start)) / 86_400_000) + 1;
  return Number.isFinite(n) && n > 0 ? n : null;
}

function dataRange(dates: string[]): { start: string; end: string } | undefined {
  const valid = dates.filter(isDate).sort();
  return valid.length ? { start: valid[0], end: valid[valid.length - 1] } : undefined;
}

function series(
  label: string,
  unit: string | null,
  points: ToolDigestPoint[],
): ToolDigest["series"] | undefined {
  if (!points.length) return undefined;
  const sorted = [...points].sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0));
  return { label, unit, points: sorted.slice(-MAX_POINTS) };
}

type Piece = { summary?: string; series?: ToolDigest["series"]; dates: string[] };

// ----------------------------------------------------------------- per tool

function extremes(rows: { date: string; v: number }[]) {
  let lo = rows[0];
  let hi = rows[0];
  for (const r of rows) {
    if (r.v < lo.v) lo = r;
    if (r.v > hi.v) hi = r;
  }
  return { lo, hi };
}

function strainPiece(rows: Rec[]): Piece {
  const dates = rows.map((r) => r.date).filter(isDate);
  const vals = rows.flatMap((r) => {
    const v = num(r.strain);
    return isDate(r.date) && v != null ? [{ date: r.date, v }] : [];
  });
  if (!vals.length) return { dates, summary: "No strain recorded in this range." };
  const mean = avg(vals.map((x) => x.v)) as number;
  const { hi } = extremes(vals);
  const high = vals.filter((x) => x.v > 15).length;
  const summary =
    vals.length === 1
      ? `Strain was ${round(vals[0].v, 1)} on ${fmtDate(vals[0].date)}.`
      : `Averaged ${round(mean, 1)}. Highest ${round(hi.v, 1)} on ${fmtDate(hi.date)}` +
        (high > 0 ? `, ${count(high)} ${high === 1 ? "day" : "days"} above 15.` : ".");
  return {
    dates,
    summary,
    series: series("Strain", null, vals.map((x) => ({ date: x.date, value: round(x.v, 1) }))),
  };
}

function recoveryPiece(rows: Rec[]): Piece {
  const dates = rows.map((r) => r.date).filter(isDate);
  const vals = rows.flatMap((r) => {
    const v = num(r.recovery_score);
    return isDate(r.date) && v != null ? [{ date: r.date, v }] : [];
  });
  if (!vals.length) return { dates, summary: "No recovery scores in this range." };
  const mean = avg(vals.map((x) => x.v)) as number;
  const { lo, hi } = extremes(vals);
  let summary =
    vals.length === 1
      ? `Recovery was ${Math.round(vals[0].v)}% on ${fmtDate(vals[0].date)}.`
      : `Averaged ${Math.round(mean)}%. Lowest ${Math.round(lo.v)}% on ${fmtDate(lo.date)}, highest ${Math.round(hi.v)}% on ${fmtDate(hi.date)}.`;
  const hrv = avg(rows.flatMap((r) => num(r.hrv) ?? []));
  if (hrv != null) summary += ` HRV averaged ${Math.round(hrv)} ms.`;
  return {
    dates,
    summary,
    series: series("Recovery", "%", vals.map((x) => ({ date: x.date, value: Math.round(x.v) }))),
  };
}

function asleepMs(row: Rec): number | null {
  const parts = [num(row.light_ms), num(row.deep_ms), num(row.rem_ms)];
  if (parts.some((p) => p != null)) return parts.reduce<number>((a, b) => a + (b ?? 0), 0);
  const bed = num(row.in_bed_ms);
  const awake = num(row.awake_ms);
  return bed != null && awake != null ? Math.max(0, bed - awake) : null;
}

function sleepPiece(rows: Rec[], emptyText = "No sleep recorded in this range."): Piece {
  const dates = rows.map((r) => r.date).filter(isDate);
  const vals = rows.flatMap((r) => {
    const v = asleepMs(r);
    return isDate(r.date) && v != null && v > 0 ? [{ date: r.date, v }] : [];
  });
  if (!vals.length) return { dates, summary: emptyText };
  const mean = avg(vals.map((x) => x.v)) as number;
  const { lo } = extremes(vals);
  let summary =
    vals.length === 1
      ? `Slept ${fmtDuration(vals[0].v)} on ${fmtDate(vals[0].date)}`
      : `Averaged ${fmtDuration(mean)} asleep`;
  const perf = avg(rows.flatMap((r) => num(r.performance) ?? []));
  const eff = avg(rows.flatMap((r) => num(r.efficiency) ?? []));
  if (perf != null) summary += `, sleep performance ${Math.round(perf)}%`;
  else if (eff != null) summary += `, efficiency ${Math.round(eff)}%`;
  summary += ".";
  if (vals.length > 1) summary += ` Shortest night ${fmtDuration(lo.v)} on ${fmtDate(lo.date)}.`;
  return {
    dates,
    summary,
    series: series("Sleep", "h", vals.map((x) => ({ date: x.date, value: round(x.v / 3_600_000, 2) }))),
  };
}

const SPORT_NOUN: Record<string, string> = {
  running: "run",
  walking: "walk",
  cycling: "ride",
  hiking: "hike",
  swimming: "swim",
  rowing: "row",
};

function sportPhrase(sport: string, n: number): string {
  const key = sport.trim().toLowerCase();
  const noun = SPORT_NOUN[key];
  if (noun) return plural(n, noun);
  return `${n} ${key || "other"} ${n === 1 ? "workout" : "workouts"}`;
}

function workoutsPiece(payload: Rec | Rec[], meta?: Rec): Piece {
  const rows = Array.isArray(payload) ? payload : recs(payload.rows);
  const dates = rows.map((r) => r.date).filter(isDate);
  if (!rows.length) return { dates, summary: "No workouts in this range." };
  const bySport = new Map<string, number>();
  for (const r of rows) {
    const s = typeof r.sport === "string" && r.sport.trim() ? r.sport : "other";
    bySport.set(s, (bySport.get(s) ?? 0) + 1);
  }
  const ranked = [...bySport.entries()].sort((a, b) => b[1] - a[1]);
  const shown = ranked.slice(0, 4).map(([s, n]) => sportPhrase(s, n));
  const rest = ranked.slice(4).reduce((a, [, n]) => a + n, 0);
  if (rest > 0) shown.push(`${rest} other`);
  let summary = `${joinList(shown)}`;
  const totalSec = rows.reduce((a, r) => a + (num(r.duration_sec) ?? 0), 0);
  summary = `${summary.charAt(0).toUpperCase()}${summary.slice(1)}`;
  summary += totalSec > 0 ? `, ${fmtDuration(totalSec * 1000)} in total.` : ".";
  const scored = rows.flatMap((r) => {
    const v = num(r.strain);
    return isDate(r.date) && v != null ? [{ r, date: r.date, v }] : [];
  });
  if (scored.length) {
    const hardest = scored.reduce((a, b) => (b.v > a.v ? b : a));
    const sport = typeof hardest.r.sport === "string" ? hardest.r.sport.toLowerCase() : "workout";
    summary += ` Hardest was ${sport} at strain ${round(hardest.v, 1)} on ${fmtDate(hardest.date)}.`;
  }
  const total = meta ? num(meta.total_count) : null;
  if (total != null && total > rows.length) summary += ` Showing the latest ${rows.length} of ${total}.`;
  return { dates, summary };
}

function workoutPeriodsPiece(payload: Rec): Piece {
  const periods = recs(payload.periods);
  const meta = isRec(payload._meta) ? payload._meta : undefined;
  const total = meta ? num(meta.total_workouts) : null;
  const by = meta && typeof meta.group_by === "string" ? meta.group_by : null;
  if (!periods.length) return { dates: [], summary: "No workouts in this range." };
  const workouts = total ?? periods.reduce((a, p) => a + (num(p.workouts) ?? 0), 0);
  const unit = by === "month" ? "month" : "week";
  const distinct = new Set(periods.map((p) => p.period)).size;
  return {
    dates: [],
    summary: `${plural(workouts, "workout")} across ${plural(distinct, unit)}.`,
  };
}

function foodPiece(payload: Rec, range: { start: string; end: string } | undefined): Piece {
  const days = recs(payload.days);
  const dates = days.map((d) => d.date).filter(isDate);
  const span = dayCount(range) ?? days.length;
  const spanText = span > 0 ? `these ${span} days` : "this range";
  const logged = days.filter((d) => Array.isArray(d.meals) && d.meals.length > 0);
  const targets = days.flatMap((d) => (isRec(d.target) ? (num(d.target.kcal) ?? []) : []));
  let targetText: string | null = null;
  if (targets.length) {
    const lo = Math.min(...targets);
    const hi = Math.max(...targets);
    targetText =
      Math.round(lo) === Math.round(hi)
        ? `Target was ${fmtInt(lo)} kcal.`
        : `Targets ran ${fmtInt(lo)} to ${fmtInt(hi)} kcal with training.`;
  }
  if (!logged.length) {
    return {
      dates,
      summary: `No meals logged in ${spanText}.${targetText ? ` ${targetText}` : ""}`,
    };
  }
  const meals = logged.reduce((a, d) => a + (d.meals as unknown[]).length, 0);
  const eaten = logged.flatMap((d) => (isRec(d.totals) ? (num(d.totals.kcal) ?? []) : []));
  const loggedTargets = logged.flatMap((d) => (isRec(d.target) ? (num(d.target.kcal) ?? []) : []));
  const protein = logged.flatMap((d) => (isRec(d.totals) ? (num(d.totals.protein_g) ?? []) : []));
  const proteinGoal = logged.flatMap((d) => (isRec(d.target) ? (num(d.target.protein_g) ?? []) : []));
  let summary = `Logged ${plural(meals, "meal")} on ${logged.length} of ${span || days.length} days`;
  const eatenAvg = avg(eaten);
  const targetAvg = avg(loggedTargets);
  if (eatenAvg != null) {
    const one = logged.length === 1;
    summary += one ? `: ${fmtInt(eatenAvg)} kcal` : `, averaging ${fmtInt(eatenAvg)} kcal`;
    if (targetAvg != null) summary += ` against ${fmtInt(targetAvg)} targeted`;
  }
  summary += ".";
  const proteinAvg = avg(protein);
  if (proteinAvg != null) {
    const goal = avg(proteinGoal);
    summary += ` Protein ${logged.length === 1 ? "was" : "averaged"} ${fmtInt(proteinAvg)} g${goal != null ? ` of ${fmtInt(goal)}` : ""}.`;
  }
  const points = logged.flatMap((d): ToolDigestPoint[] => {
    const kcal = isRec(d.totals) ? num(d.totals.kcal) : null;
    if (!isDate(d.date) || kcal == null) return [];
    const target = isRec(d.target) ? num(d.target.kcal) : null;
    return [{ date: d.date, value: Math.round(kcal), ...(target != null ? { note: `of ${fmtInt(target)}` } : {}) }];
  });
  return { dates, summary, series: series("Eaten", "kcal", points) };
}

function stepsPiece(payload: Rec): Piece {
  const rows = recs(payload.rows);
  const dates = rows.map((r) => r.date).filter(isDate);
  const all = rows.flatMap((r) => {
    const v = num(r.steps);
    return isDate(r.date) && v != null ? [{ date: r.date, v, partial: r.is_partial === true }] : [];
  });
  if (!all.length) return { dates, summary: "No steps recorded in this range." };
  const complete = all.filter((x) => !x.partial);
  const basis = complete.length ? complete : all;
  const mean = avg(basis.map((x) => x.v)) as number;
  const { hi } = extremes(basis);
  const summary =
    basis.length === 1
      ? `${fmtInt(basis[0].v)} steps on ${fmtDate(basis[0].date)}.`
      : `Averaged ${fmtInt(mean)} steps a day. Most was ${fmtInt(hi.v)} on ${fmtDate(hi.date)}.`;
  return {
    dates,
    summary,
    series: series("Steps", "steps", all.map((x) => ({ date: x.date, value: Math.round(x.v) }))),
  };
}

function napsPiece(rows: Rec[]): Piece {
  const dates = rows.map((r) => r.date).filter(isDate);
  if (!rows.length) return { dates, summary: "No naps in this range." };
  const total = rows.reduce((a, r) => a + (num(r.duration_ms) ?? 0), 0);
  return {
    dates,
    summary: `${plural(rows.length, "nap")}${total > 0 ? `, ${fmtDuration(total)} in total` : ""}.`,
  };
}

function journalPiece(rows: Rec[]): Piece {
  const dates = rows.map((r) => r.date).filter(isDate);
  if (!rows.length) return { dates, summary: "No journal entries in this range." };
  return { dates, summary: `${plural(rows.length, "journal entry", "journal entries")}.` };
}

function plansPiece(plans: Rec[]): Piece {
  if (!plans.length) return { dates: [], summary: "No saved workout plans." };
  const active = plans.find((p) => p.is_active === true && typeof p.title === "string");
  return {
    dates: [],
    summary:
      `${plural(plans.length, "saved plan")}` +
      (active ? `, active: ${String(active.title).slice(0, 80)}.` : "."),
  };
}

function scheduledPiece(payload: Rec): Piece {
  const rows = recs(payload.rows);
  const dates = rows.map((r) => r.date).filter(isDate);
  if (!rows.length) return { dates, summary: "No scheduled workouts in this range." };
  return { dates, summary: `${plural(rows.length, "scheduled workout")}.` };
}

function snapshotPiece(payload: Rec): Piece {
  const recovery = recs(payload.recovery);
  const sleep = recs(payload.sleep);
  const strain = recs(payload.strain);
  const workouts = isRec(payload.workouts) ? recs(payload.workouts.rows) : [];
  const dates = [...recovery, ...sleep, ...strain, ...workouts].map((r) => r.date).filter(isDate);
  const parts: string[] = [];
  const rec = avg(recovery.flatMap((r) => num(r.recovery_score) ?? []));
  if (rec != null) parts.push(`recovery averaged ${Math.round(rec)}%`);
  const slept = avg(sleep.flatMap((r) => asleepMs(r) ?? []));
  if (slept != null) parts.push(`sleep ${fmtDuration(slept)}`);
  const str = avg(strain.flatMap((r) => num(r.strain) ?? []));
  if (str != null) parts.push(`strain ${round(str, 1)}`);
  if (workouts.length) parts.push(plural(workouts.length, "workout"));
  if (!parts.length) return { dates, summary: "No data in this range." };
  const text = parts.join(", ");
  return { dates, summary: `${text.charAt(0).toUpperCase()}${text.slice(1)}.` };
}

// ------------------------------------------------------------------- public

function build(name: string, input: unknown, response: unknown): ToolDigest | null {
  const inputRange = toolRange(input);
  const range = inputRange;
  const withRange = (digest: ToolDigest): ToolDigest | null => {
    const out: ToolDigest = { ...digest };
    if (range) out.range = range;
    return out.range || out.summary || out.series ? out : null;
  };
  if (response === undefined || response === null) return withRange({});
  if (isRec(response) && (response._truncated === true || typeof response.error === "string")) {
    return withRange({});
  }

  let piece: Piece | null = null;
  switch (name) {
    case "query_strain":
      piece = Array.isArray(response) ? strainPiece(recs(response)) : null;
      break;
    case "query_recovery":
      piece = Array.isArray(response) ? recoveryPiece(recs(response)) : null;
      break;
    case "query_sleep":
      piece = Array.isArray(response) ? sleepPiece(recs(response)) : null;
      break;
    case "query_naps":
      piece = Array.isArray(response) ? napsPiece(recs(response)) : null;
      break;
    case "query_journal":
      piece = Array.isArray(response) ? journalPiece(recs(response)) : null;
      break;
    case "query_workout_plans":
      piece = Array.isArray(response) ? plansPiece(recs(response)) : null;
      break;
    case "query_workouts":
      if (isRec(response) && Array.isArray(response.periods)) piece = workoutPeriodsPiece(response);
      else if (isRec(response) && Array.isArray(response.rows)) {
        piece = workoutsPiece(response, isRec(response._meta) ? response._meta : undefined);
      }
      break;
    case "query_food":
      piece = isRec(response) && Array.isArray(response.days) ? foodPiece(response, inputRange) : null;
      break;
    case "query_steps":
      piece = isRec(response) && Array.isArray(response.rows) ? stepsPiece(response) : null;
      break;
    case "list_scheduled_workouts":
      piece = isRec(response) && Array.isArray(response.rows) ? scheduledPiece(response) : null;
      break;
    case "query_daily_snapshot":
      piece = isRec(response) ? snapshotPiece(response) : null;
      break;
    default:
      piece = null;
  }
  if (!piece) return withRange({});
  const digest: ToolDigest = {};
  if (!range) {
    const derived = dataRange(piece.dates);
    if (derived) digest.range = derived;
  }
  if (piece.summary) digest.summary = piece.summary;
  if (piece.series) digest.series = piece.series;
  return withRange(digest);
}

export function digestTool(name: string, input: unknown, response: unknown): ToolDigest | null {
  try {
    return build(name, input, response);
  } catch {
    return null;
  }
}

/** `{ digest }` for spreading into an event or log entry; empty when there is none. */
export function digestField(
  name: string,
  input: unknown,
  response: unknown,
): { digest?: ToolDigest } {
  const digest = digestTool(name, input, response);
  return digest ? { digest } : {};
}
