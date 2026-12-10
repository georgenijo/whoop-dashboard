/**
 * What Coach read, as the sentence under the question and the lines it opens
 * to. A port of `CoachReadSummary.swift`: pure, so every phrasing is testable.
 *
 * "Read 30 days of recovery, 7 nights of sleep and 2 workouts."
 */

export type ReadCall = {
  name: string;
  rows: number | null;
  durationMs?: number | null;
  failed?: boolean;
};

/** One line of the opened sentence: what a single tool call returned. */
export type ReadLine = {
  figure: string;
  unit: string | null;
  label: string;
  note: string | null;
};

/** How many items the sentence names before it says "and N more". */
export const SENTENCE_LIMIT = 3;

type Topic = {
  one: string;
  many: string;
  /** What the rows are of ("recovery"); null when the unit is the topic ("workouts"). */
  of: string | null;
  /** The heading of the opened line. */
  title: string;
};

const TOPICS: Record<string, Topic> = {
  query_recovery: { one: "day", many: "days", of: "recovery", title: "Recovery" },
  query_sleep: { one: "night", many: "nights", of: "sleep", title: "Sleep" },
  query_strain: { one: "day", many: "days", of: "strain", title: "Strain" },
  query_workouts: { one: "workout", many: "workouts", of: null, title: "Workouts" },
  query_naps: { one: "nap", many: "naps", of: null, title: "Naps" },
  query_journal: { one: "journal entry", many: "journal entries", of: null, title: "Journal" },
  query_daily_snapshot: { one: "daily snapshot", many: "daily snapshots", of: null, title: "Daily snapshot" },
  query_workout_plans: { one: "workout plan", many: "workout plans", of: null, title: "Workout plans" },
  list_scheduled_workouts: { one: "scheduled workout", many: "scheduled workouts", of: null, title: "Scheduled workouts" },
  query_food: { one: "day", many: "days", of: "food", title: "Food" },
};

/** Tools that change something rather than read it. */
const ACTIONS: Record<string, { done: string; doing: string; title: string }> = {
  save_workout_plan: { done: "Saved a workout plan", doing: "Saving a workout plan", title: "Saving workout plan" },
  schedule_garmin_workouts: {
    done: "Scheduled Garmin workouts",
    doing: "Scheduling Garmin workouts",
    title: "Scheduling Garmin workouts",
  },
  remove_scheduled_workout: {
    done: "Removed a scheduled workout",
    doing: "Removing a scheduled workout",
    title: "Removing scheduled workout",
  },
  trigger_whoop_sync: { done: "Synced Whoop", doing: "Syncing Whoop", title: "Syncing Whoop" },
  estimate_food: { done: "Estimated the food", doing: "Estimating the food", title: "Estimating food" },
  log_food: { done: "Logged food to Fuel", doing: "Logging food", title: "Logging food" },
};

export function isRead(name: string): boolean {
  return ACTIONS[name] === undefined;
}

function topicFor(name: string): Topic {
  const known = TOPICS[name];
  if (known) return known;
  const words = name.replace(/^query_/, "").replaceAll("_", " ");
  return { one: "row", many: "rows", of: words, title: words.charAt(0).toUpperCase() + words.slice(1) };
}

function bare(topic: Topic): string {
  return topic.of ?? topic.many;
}

/** "30 days of recovery", "1 workout", or "no recovery" for none. */
function phrase(topic: Topic, rows: number): string {
  if (rows === 0) return `no ${bare(topic)}`;
  const unit = rows === 1 ? topic.one : topic.many;
  return topic.of ? `${rows} ${unit} of ${topic.of}` : `${rows} ${unit}`;
}

/** "A", "A and B", "A, B and C", and "A, B, C and 2 more" past `limit`. */
export function joinItems(items: string[], limit: number): string {
  if (items.length > limit && limit > 0) {
    return `${items.slice(0, limit).join(", ")} and ${items.length - limit} more`;
  }
  if (items.length === 0) return "";
  if (items.length === 1) return items[0];
  return `${items.slice(0, -1).join(", ")} and ${items[items.length - 1]}`;
}

/**
 * The ink2 sentence: what Coach read, then what it did. Null when the turn
 * used no tools.
 */
export function readSentence(calls: readonly ReadCall[], limit = SENTENCE_LIMIT): string | null {
  const reads = calls.filter((call) => isRead(call.name) && !call.failed);
  const parts: string[] = [];

  // Calls of one tool add up, in the order the tools first appeared.
  const totals: { name: string; rows: number | null }[] = [];
  for (const call of reads) {
    const existing = totals.find((total) => total.name === call.name);
    if (existing) {
      if (call.rows !== null) existing.rows = (existing.rows ?? 0) + call.rows;
    } else {
      totals.push({ name: call.name, rows: call.rows });
    }
  }
  const phrases = totals.map((total) => {
    const topic = topicFor(total.name);
    return total.rows === null ? bare(topic) : phrase(topic, total.rows);
  });
  if (phrases.length > 0) parts.push(`Read ${joinItems(phrases, limit)}.`);

  const seenActions = new Set<string>();
  for (const call of calls) {
    const action = ACTIONS[call.name];
    if (!call.failed && action && !seenActions.has(call.name)) {
      seenActions.add(call.name);
      parts.push(`${action.done}.`);
    }
  }

  const failedReads: string[] = [];
  for (const call of calls) {
    if (!call.failed) continue;
    const action = ACTIONS[call.name];
    if (action) {
      parts.push(`${action.doing} failed.`);
    } else {
      const name = bare(topicFor(call.name));
      if (!failedReads.includes(name)) failedReads.push(name);
    }
  }
  if (failedReads.length > 0) parts.push(`Couldn’t read ${joinItems(failedReads, limit)}.`);

  return parts.length > 0 ? parts.join(" ") : null;
}

/** "0.4s", "12s", "1m 5s". */
export function readDuration(milliseconds: number): string {
  if (milliseconds < 1000) return `${Math.round(milliseconds)}ms`;
  if (milliseconds < 60_000) {
    const seconds = milliseconds / 1000;
    return seconds < 10 ? `${seconds.toFixed(1)}s` : `${Math.round(seconds)}s`;
  }
  return `${Math.floor(milliseconds / 60_000)}m ${Math.round((milliseconds % 60_000) / 1000)}s`;
}

/** One line per tool call: what a single call returned. */
export function readLine(call: ReadCall): ReadLine {
  const action = ACTIONS[call.name];
  const parts: string[] = [];
  if (call.failed) parts.push("Failed");
  if (call.durationMs !== null && call.durationMs !== undefined && call.durationMs >= 0) {
    parts.push(readDuration(call.durationMs));
  }
  const note = parts.length > 0 ? parts.join(". ") : null;
  if (action) return { figure: "", unit: null, label: action.title, note };
  const topic = topicFor(call.name);
  return {
    figure: call.rows === null ? "—" : String(call.rows),
    unit: call.rows === null ? null : call.rows === 1 ? topic.one : topic.many,
    label: topic.title,
    note,
  };
}

/** The line for the step still running: "Reading workouts…". */
export function runningText(name: string): string {
  const action = ACTIONS[name];
  if (action) return `${action.doing}…`;
  return `Reading ${bare(topicFor(name))}…`;
}
