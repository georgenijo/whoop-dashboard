import { describe, expect, it } from "vitest";
import { describeCursorExit, isCursorPlanLimitReply } from "./cursor-errors";

describe("describeCursorExit", () => {
  it("names the signal for a signal death", () => {
    expect(describeCursorExit({ code: null, signal: "SIGKILL" })).toBe("killed by SIGKILL");
  });
  it("keeps the numeric code for an ordinary exit", () => {
    expect(describeCursorExit({ code: 1, signal: null })).toBe("exited 1");
  });
  it("still reads 'exited null' only when Node reports neither", () => {
    expect(describeCursorExit({ code: null, signal: null })).toBe("exited null");
  });
});

describe("isCursorPlanLimitReply", () => {
  it.each([
    "Upgrade your plan to continue",
    "  Upgrade your plan to continue.\n",
    "You've hit your usage limit for this month.",
    "You have reached your plan limit",
  ])("recognizes %j", (reply) => {
    expect(isCursorPlanLimitReply(reply)).toBe(true);
  });

  it.each([
    "",
    "Recovery is 81%.",
    "If Cursor says \"Upgrade your plan to continue\", switch models.",
    "Upgrade your plan to continue\n\nRecovery is 81% and HRV is up.",
  ])("leaves a real answer alone: %j", (reply) => {
    expect(isCursorPlanLimitReply(reply)).toBe(false);
  });
});
