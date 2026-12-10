import { randomUUID } from "node:crypto";
import type { CoachConversationMessage, CoachImage, CoachUserTurn } from "./image-types";

/** State shared by every tool call within exactly one Coach turn. */
export const MAX_COACH_MCP_TOOL_CALLS = 12;
/** At most this many photos go to the Fuel estimator from one turn. */
export const MAX_FUEL_PHOTOS = 3;

export type ToolTurnState = {
  syncAttempts: number;
  savedPlanHashes: Map<string, number>;
  mcpToolCalls: number;
  /** Set once trigger_whoop_sync has pulled Garmin this turn. */
  garminSynced?: boolean;
  /** Unique per turn. log_food refuses an estimate made in the same turn, so
   *  Coach has to show it and hear a yes before anything is logged. */
  turnId: string;
  /** The food photos estimate_food may read: this turn's, else the latest
   *  earlier message's. Unset on the MCP path, which has no estimator. */
  photos?: CoachImage[];
};

export function newToolTurnState(): ToolTurnState {
  return { syncAttempts: 0, savedPlanHashes: new Map(), mcpToolCalls: 0, turnId: randomUUID() };
}

/** This turn's photos, else the most recent earlier user message's. */
export function photosForTurn(
  history: CoachConversationMessage[],
  turn: CoachUserTurn,
): CoachImage[] {
  if (turn.images.length > 0) return turn.images.slice(0, MAX_FUEL_PHOTOS);
  for (let i = history.length - 1; i >= 0; i--) {
    const message = history[i];
    if (message.role === "user" && message.images.length > 0) {
      return message.images.slice(0, MAX_FUEL_PHOTOS);
    }
  }
  return [];
}
