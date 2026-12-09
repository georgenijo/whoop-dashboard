// @vitest-environment node
import { beforeEach, describe, expect, it } from "vitest";
import { currentTurnFailure, recordKeyAccepted, resetKeyAcceptance } from "./key-acceptance";

const rejected = { reason: "invalid_key" as const, at: "2026-12-06T20:08:37.136Z" };
const failedAt = Date.parse(rejected.at);

beforeEach(() => resetKeyAcceptance());

describe("currentTurnFailure", () => {
  it("keeps a rejection nothing has contradicted", () => {
    expect(currentTurnFailure(rejected, "anthropic", "key")).toEqual(rejected);
  });

  it("drops a rejection once the same key has been accepted since", () => {
    recordKeyAccepted("anthropic", "key", failedAt + 1);
    expect(currentTurnFailure(rejected, "anthropic", "key")).toBeNull();
  });

  it("keeps a rejection newer than the last acceptance", () => {
    recordKeyAccepted("anthropic", "key", failedAt - 1);
    expect(currentTurnFailure(rejected, "anthropic", "key")).toEqual(rejected);
  });

  it("does not let an earlier call overwrite a later acceptance", () => {
    recordKeyAccepted("anthropic", "key", failedAt + 1);
    recordKeyAccepted("anthropic", "key", failedAt - 1);
    expect(currentTurnFailure(rejected, "anthropic", "key")).toBeNull();
  });

  it("only counts the same provider and the same key", () => {
    recordKeyAccepted("cursor", "key", failedAt + 1);
    recordKeyAccepted("anthropic", "other-key", failedAt + 1);
    expect(currentTurnFailure(rejected, "anthropic", "key")).toEqual(rejected);
  });

  it("keeps quota failures, which a working catalog does not disprove", () => {
    const quota = { reason: "quota" as const, at: rejected.at };
    recordKeyAccepted("anthropic", "key", failedAt + 1);
    expect(currentTurnFailure(quota, "anthropic", "key")).toEqual(quota);
    expect(currentTurnFailure(null, "anthropic", "key")).toBeNull();
  });
});
