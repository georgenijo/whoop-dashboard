import { requireAuth } from "@/lib/auth";
import { getFuelProfile, isFuelGoal, saveFuelProfile } from "@/lib/db/fuel";
import { loadSuggestion, targetForDay } from "@/lib/fuel/day";
import { fuelClock, noStore } from "@/lib/fuel/request";
import { validateProfileNumbers } from "@/lib/fuel/targets";

export const dynamic = "force-dynamic";

/**
 * GET /api/fuel/profile?goal=train|lose|gain|track: the saved answers and the
 * starting numbers for a goal, so the first-run questions can show them.
 */
export async function GET(req: Request) {
  try {
    const { user } = await requireAuth(req);
    const { tz, today } = fuelClock(user);
    const goalParam = new URL(req.url).searchParams.get("goal");
    const profile = getFuelProfile(user.id);
    const goal = isFuelGoal(goalParam) ? goalParam : profile?.goal ?? "train";
    return noStore({ profile, suggestion: loadSuggestion(user.id, today, tz, goal) });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}

/**
 * PUT /api/fuel/profile: save the first-run answers (or later edits).
 * Body: { goal, base_kcal, protein_g, fat_g, weight_kg?, training_for?, base_source? }.
 */
export async function PUT(req: Request) {
  try {
    const { user } = await requireAuth(req);
    let body: Record<string, unknown>;
    try {
      const parsed = await req.json();
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) throw new Error("not an object");
      body = parsed as Record<string, unknown>;
    } catch {
      return noStore({ error: "invalid_json" }, { status: 400 });
    }
    if (!isFuelGoal(body.goal)) return noStore({ error: "goal must be train, lose, gain or track" }, { status: 400 });
    const invalid = validateProfileNumbers(body);
    if (invalid) return noStore({ error: invalid }, { status: 400 });
    const trainingFor =
      typeof body.training_for === "string" && body.training_for.trim()
        ? body.training_for.trim().replace(/\s+/g, " ").slice(0, 120)
        : null;
    const baseSource =
      typeof body.base_source === "string" && body.base_source.trim()
        ? body.base_source.trim().slice(0, 80)
        : null;
    const profile = saveFuelProfile(user.id, {
      goal: body.goal,
      weight_kg: typeof body.weight_kg === "number" ? Math.round(body.weight_kg * 10) / 10 : null,
      training_for: trainingFor,
      base_kcal: Math.round(body.base_kcal as number),
      base_source: baseSource,
      protein_g: Math.round(body.protein_g as number),
      fat_g: Math.round(body.fat_g as number),
    });
    if (!profile) return noStore({ error: "unavailable" }, { status: 503 });
    const { tz, today } = fuelClock(user);
    return noStore({ profile, target: targetForDay(user.id, profile, today, tz) });
  } catch (err) {
    if (err instanceof Response) return err;
    throw err;
  }
}
