// @vitest-environment node
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const requireAuthMock = vi.fn();
const listMock = vi.fn();
vi.mock("@/lib/auth", () => ({ requireAuth: (...a: unknown[]) => requireAuthMock(...a) }));
vi.mock("@/lib/db", () => ({ getUserSettings: () => ({ tz: "UTC" }) }));
vi.mock("@/lib/garmin/workout-delivery", () => ({ listScheduledWorkouts: (...a: unknown[]) => listMock(...a) }));

import { GET } from "./route";

const get = (qs = "") => GET(new Request(`http://localhost/api/scheduled-workouts${qs}`));

describe("GET /api/scheduled-workouts", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    requireAuthMock.mockResolvedValue({ user: { id: 7 } });
    listMock.mockReturnValue([]);
  });

  it("lists the caller's workouts for the requested range", async () => {
    listMock.mockReturnValue([
      {
        id: 3,
        date: "2026-12-12",
        name: "Tempo",
        sport: "running",
        plan_id: null,
        delivery_state: "sent",
        sent_at: "2026-12-10T12:00:00Z",
        last_error: null,
        workout: { sport: "running", steps: [] },
        garmin_workout_id: "99",
        garmin_schedule_id: "98",
      },
    ]);
    const res = await get("?from=2026-12-10&to=2026-12-20");
    expect(listMock).toHaveBeenCalledWith(7, "2026-12-10", "2026-12-20");
    const body = await res.json();
    expect(body.rows).toHaveLength(1);
    expect(body.rows[0]).toMatchObject({ id: 3, delivery_state: "sent", sent_to_device: true });
    // Garmin's internal ids are not part of the response.
    expect(JSON.stringify(body)).not.toContain("garmin_workout_id");
  });

  it("rejects a bad or oversized range", async () => {
    expect((await get("?from=nope&to=2026-12-20")).status).toBe(400);
    expect((await get("?from=2026-12-20&to=2026-12-10")).status).toBe(400);
    expect((await get("?from=2024-01-01&to=2026-12-20")).status).toBe(400);
    expect(listMock).not.toHaveBeenCalled();
  });

  it("requires authentication", async () => {
    requireAuthMock.mockRejectedValue(new Response("no", { status: 401 }));
    await expect(get()).rejects.toBeInstanceOf(Response);
  });
});
