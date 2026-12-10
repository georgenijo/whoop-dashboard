// @vitest-environment node
import { describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

import { canPreviewOnboarding } from "./onboarding-preview";

const env = { ADMIN_APPLE_SUB: "admin-sub" };

describe("canPreviewOnboarding", () => {
  it("allows the admin with preview=1", () => {
    expect(canPreviewOnboarding({ apple_sub: "admin-sub" }, "1", env)).toBe(true);
  });

  it("never allows a non-admin", () => {
    expect(canPreviewOnboarding({ apple_sub: "someone-else" }, "1", env)).toBe(false);
    expect(canPreviewOnboarding({ apple_sub: null }, "1", env)).toBe(false);
  });

  it("fails closed when ADMIN_APPLE_SUB is unset or blank", () => {
    expect(canPreviewOnboarding({ apple_sub: "admin-sub" }, "1", {})).toBe(false);
    expect(canPreviewOnboarding({ apple_sub: "" }, "1", { ADMIN_APPLE_SUB: " " })).toBe(false);
  });

  it("needs the exact preview=1 param", () => {
    expect(canPreviewOnboarding({ apple_sub: "admin-sub" }, undefined, env)).toBe(false);
    expect(canPreviewOnboarding({ apple_sub: "admin-sub" }, "true", env)).toBe(false);
    expect(canPreviewOnboarding({ apple_sub: "admin-sub" }, "0", env)).toBe(false);
  });
});
