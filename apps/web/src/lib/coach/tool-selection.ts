import "server-only";
import { garminConnectWebAdapter } from "@/lib/garmin/connect-web";
import {
  coachToolEntry,
  COACH_TOOL_REGISTRY,
  type CoachToolEntry,
  type CoachToolRequirement,
} from "./tool-registry";

// Per-user tool selection: the registry says what exists, the user's
// connections say what they get this turn. Every provider adapter and the
// executeTool dispatcher read the same answer, scoped by user_id.

function requirementMet(userId: number, requires: CoachToolRequirement): boolean {
  if (requires === "garmin_connect") {
    // needs_reconnect keeps the tools so the Coach can tell the user to reconnect.
    return garminConnectWebAdapter.state(userId) !== "disconnected";
  }
  return false;
}

/** The registry tools this user gets this turn, in registry order. */
export function selectCoachTools(userId: number): CoachToolEntry[] {
  const entries: readonly CoachToolEntry[] = COACH_TOOL_REGISTRY;
  const met = new Map<CoachToolRequirement, boolean>();
  return entries.filter((tool) => {
    if (!tool.requires) return true;
    if (!met.has(tool.requires)) met.set(tool.requires, requirementMet(userId, tool.requires));
    return met.get(tool.requires)!;
  });
}

/** Dispatch-time check: does this user get the named tool? */
export function isCoachToolAvailable(userId: number, name: string): boolean {
  const entry = coachToolEntry(name);
  if (!entry) return false;
  return !entry.requires || requirementMet(userId, entry.requires);
}
