// @vitest-environment node
import { describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

import type { ScheduledWorkout } from "@/lib/db/scheduled-workouts";
import { scheduledWorkoutRows } from "./scheduled-rows";

const base: ScheduledWorkout = {
  id: 1,
  plan_id: null,
  date: "2026-12-12",
  name: "Tempo",
  sport: "running",
  workout: null,
  content_hash: "h",
  garmin_workout_id: "10",
  garmin_schedule_id: "11",
  delivery_state: "scheduled",
  last_error: null,
  send_attempts: 0,
  last_attempt_at: null,
  sent_at: null,
  created_at: "2026-12-10T00:00:00Z",
  updated_at: "2026-12-10T00:00:00Z",
};

describe("scheduledWorkoutRows", () => {
  it("says how far delivery got and never claims the workout is on the watch", () => {
    const rows = scheduledWorkoutRows([
      { ...base, id: 1, sent_at: "2026-12-10T12:00:00Z", delivery_state: "sent" },
      { ...base, id: 2, name: "Long" },
      { ...base, id: 3, name: "Retry", last_error: "Garmin is down" },
      { ...base, id: 4, name: "Nope", garmin_schedule_id: null, delivery_state: "failed", last_error: "x" },
    ]);
    expect(rows.map((r) => r.tone)).toEqual(["ok", "pending", "problem", "problem"]);
    expect(rows[0]).toMatchObject({ dateLabel: "Dec 12", name: "Tempo" });
    expect(rows[0].note).toBe("Sent to your watch. It shows up on its next sync.");
    expect(rows[1].note).toMatch(/On your Garmin calendar/);
    expect(rows[2].note).toMatch(/Sending it to the watch didn't work yet/);
    expect(rows[3].note).toMatch(/Not on your Garmin calendar yet/);
    for (const r of rows) expect(r.note).not.toMatch(/is on your watch|already on/i);
  });
});
