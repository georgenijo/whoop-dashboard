import type { ScheduledWorkout } from "@/lib/db/scheduled-workouts";

// Rows for the Plans page's "On your watch" list: the Garmin workouts the Coach
// scheduled, with an honest delivery line. Pure, so it is easy to test.

export type ScheduledWorkoutRow = {
  id: number;
  /** "Dec 12" */
  dateLabel: string;
  name: string;
  /** Always says how far delivery got; never claims the workout is on the watch. */
  note: string;
  tone: "ok" | "pending" | "problem";
};

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

function dateLabel(iso: string): string {
  const [, m, d] = iso.split("-").map(Number);
  return `${MONTHS[(m ?? 1) - 1] ?? ""} ${d ?? ""}`.trim();
}

export function scheduledWorkoutRows(rows: ScheduledWorkout[]): ScheduledWorkoutRow[] {
  return rows.map((r) => {
    let note: string;
    let tone: ScheduledWorkoutRow["tone"];
    if (r.sent_at && !r.last_error) {
      note = "Sent to your watch. It shows up on its next sync.";
      tone = "ok";
    } else if (r.garmin_schedule_id) {
      note = r.last_error
        ? "On your Garmin calendar. Sending it to the watch didn't work yet; it retries daily."
        : "On your Garmin calendar. Sent to the watch once it is within a week.";
      tone = r.last_error ? "problem" : "pending";
    } else {
      note = "Not on your Garmin calendar yet. Ask Coach to try again.";
      tone = "problem";
    }
    return { id: r.id, dateLabel: dateLabel(r.date), name: r.name, note, tone };
  });
}
