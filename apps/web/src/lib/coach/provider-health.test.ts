import { describe, expect, it } from "vitest";
import {
  chatGPTHealth,
  healthAction,
  healthDetail,
  healthIsProblem,
  parseTurnFailure,
  providerHealth,
} from "./provider-health";

describe("providerHealth", () => {
  it("reads the catalog and the latest turn as the app does", () => {
    expect(providerHealth("loading", null)).toBeNull();
    expect(providerHealth("ready", null)).toBe("ready");
    expect(providerHealth("invalid_key", null)).toBe("keyRejected");
    expect(providerHealth("ready", { reason: "invalid_key" })).toBe("keyRejected");
    expect(providerHealth("not_configured", { reason: "quota" })).toBe("notConfigured");
    // Usage is known only from a turn; the catalog still lists models.
    expect(providerHealth("ready", { reason: "quota" })).toBe("outOfUsage");
    expect(providerHealth("unavailable", { reason: "quota" })).toBe("outOfUsage");
    expect(providerHealth("unavailable", null)).toBe("unavailable");
  });

  it("reads ChatGPT's access, an unknown answer as unreachable", () => {
    expect(chatGPTHealth("loading")).toBeNull();
    expect(chatGPTHealth("ready")).toBe("ready");
    expect(chatGPTHealth("reauthorization_required")).toBe("reauthorizationRequired");
    expect(chatGPTHealth("not_configured")).toBe("notConfigured");
    expect(chatGPTHealth("unknown")).toBe("unavailable");
  });
});

describe("what each state says and offers", () => {
  it("names the fix: a key for Anthropic and Cursor, a sign-in for ChatGPT", () => {
    expect(healthAction("notConfigured", "Anthropic")).toBe("Add key");
    expect(healthAction("keyRejected", "Cursor")).toBe("Update key");
    expect(healthAction("outOfUsage", "Cursor")).toBe("Change key");
    expect(healthAction("unavailable", "Cursor")).toBeNull();
    expect(healthAction("notConfigured", "ChatGPT")).toBe("Connect ChatGPT");
    expect(healthAction("reauthorizationRequired", "ChatGPT")).toBe("Reconnect ChatGPT");
    expect(healthAction("unavailable", "ChatGPT")).toBeNull();
  });

  it("says one sentence per state", () => {
    expect(healthDetail("notConfigured", "Anthropic")).toBe("Add an Anthropic API key to use its models.");
    expect(healthDetail("notConfigured", "Cursor")).toBe("Add a Cursor API key to use its models.");
    expect(healthDetail("outOfUsage", "Cursor")).toBe(
      "Your Cursor plan is out of usage. Pick another model, or add a key with usage left.",
    );
    expect(healthDetail("keyRejected", "Anthropic")).toBe("Anthropic rejected the key. Update it to use Anthropic models.");
  });

  it("badges only what the person must fix", () => {
    expect(healthIsProblem("outOfUsage")).toBe(true);
    expect(healthIsProblem("keyRejected")).toBe(true);
    expect(healthIsProblem("notConfigured")).toBe(true);
    expect(healthIsProblem("reauthorizationRequired")).toBe(true);
    expect(healthIsProblem("unavailable")).toBe(false);
    expect(healthIsProblem("ready")).toBe(false);
    expect(healthIsProblem(null)).toBe(false);
  });

  it("ignores a malformed recent failure", () => {
    expect(parseTurnFailure({ reason: "quota", at: "2026-12-09T15:00:00.000Z" }))
      .toEqual({ reason: "quota", at: "2026-12-09T15:00:00.000Z" });
    expect(parseTurnFailure({ reason: "teapot" })).toBeNull();
    expect(parseTurnFailure("quota")).toBeNull();
    expect(parseTurnFailure(null)).toBeNull();
  });
});
