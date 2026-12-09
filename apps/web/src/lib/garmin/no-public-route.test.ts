// @vitest-environment node
import { readdirSync, readFileSync, statSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";

// The Garmin route (GPS), series and laps are private to the signed-in owner.
// They are drawn only on the authenticated workout page and handed to the Coach
// as laps. They must never reach the share card or any unauthenticated surface.

const SRC = path.resolve(__dirname, "../..");

function walk(dir: string, acc: string[] = []): string[] {
  for (const entry of readdirSync(dir)) {
    const full = path.join(dir, entry);
    if (statSync(full).isDirectory()) walk(full, acc);
    else if (/\.(ts|tsx)$/.test(entry) && !/\.test\./.test(entry)) acc.push(full);
  }
  return acc;
}

describe("Garmin streams stay off public and share surfaces", () => {
  const FORBIDDEN = /garmin|GarminRoute|garmin_activity_streams|getGarminStreams|GarminRouteMap/i;

  it.each([
    ["share API", "app/api/share"],
    ["share card components", "components/share"],
    ["share data loaders", "lib/share"],
  ])("%s never reference Garmin data", (_label, rel) => {
    const dir = path.join(SRC, rel);
    const offenders = walk(dir).filter((f) => FORBIDDEN.test(readFileSync(f, "utf8")));
    expect(offenders.map((f) => path.relative(SRC, f))).toEqual([]);
  });

  it("only the workout detail page (authenticated) renders the route plate", () => {
    const plate = walk(SRC).filter((f) => /import\s+RoutePlate\b|function\s+RoutePlate\b|export default function RoutePlate/.test(readFileSync(f, "utf8")));
    expect(plate.map((f) => path.relative(SRC, f)).sort()).toEqual([
      "components/activity/RoutePlate.tsx",
      "components/activity/RunScreen.tsx",
    ]);
    const screen = walk(SRC).filter((f) => /\bRunScreen\b/.test(readFileSync(f, "utf8")));
    expect(screen.map((f) => path.relative(SRC, f)).sort()).toEqual([
      "app/(dashboard)/workouts/[id]/page.tsx",
      "components/activity/RunScreen.tsx",
    ]);
  });

  it("the Coach compact lap type carries no coordinates", () => {
    const tools = readFileSync(path.join(SRC, "lib/coach/tools.ts"), "utf8");
    const type = /export type CoachLap = \{[^}]*\}/.exec(tools)![0];
    expect(type).not.toMatch(/lat|lon|route|point|position/i);
  });
});
