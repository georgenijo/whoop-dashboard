import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const getUserSettingsMock = vi.fn();

const getUserByIdMock = vi.fn();

vi.mock("@/lib/db", () => ({
  getUserSettings: (...args: unknown[]) => getUserSettingsMock(...args),
}));
vi.mock("@/lib/db/auth", () => ({
  getUserById: (...args: unknown[]) => getUserByIdMock(...args),
}));

import {
  MissingApiKeyError,
  resolveApiKeyForUser,
} from "./api-key";

describe("resolveApiKeyForUser", () => {
  let originalEnv: string | undefined;

  beforeEach(() => {
    originalEnv = process.env.ANTHROPIC_API_KEY;
    getUserSettingsMock.mockReset();
    // User 1 is the operator (ADMIN_APPLE_SUB); user 2 is someone else.
    getUserByIdMock.mockImplementation((id: number) => ({ id, apple_sub: id === 1 ? "admin-sub" : "other-sub" }));
    vi.stubEnv("ADMIN_APPLE_SUB", "admin-sub");
  });

  afterEach(() => {
    vi.unstubAllEnvs();
    if (originalEnv === undefined) delete process.env.ANTHROPIC_API_KEY;
    else process.env.ANTHROPIC_API_KEY = originalEnv;
  });

  it("returns BYOK key with origin=user when user_settings has a key", () => {
    getUserSettingsMock.mockReturnValue({ anthropic_key: "sk-ant-byok-XYZ" });
    process.env.ANTHROPIC_API_KEY = "sk-ant-env-IGNORED";
    expect(resolveApiKeyForUser(1)).toEqual({
      key: "sk-ant-byok-XYZ",
      origin: "user",
    });
  });

  it("falls back to env key with origin=env when user_settings has no key", () => {
    getUserSettingsMock.mockReturnValue({ anthropic_key: null });
    process.env.ANTHROPIC_API_KEY = "sk-ant-env-ABC";
    expect(resolveApiKeyForUser(1)).toEqual({
      key: "sk-ant-env-ABC",
      origin: "env",
    });
  });

  it("falls back to env key when user has no settings row at all", () => {
    getUserSettingsMock.mockReturnValue(null);
    process.env.ANTHROPIC_API_KEY = "sk-ant-env-DEF";
    expect(resolveApiKeyForUser(1)).toEqual({
      key: "sk-ant-env-DEF",
      origin: "env",
    });
  });

  it("throws MissingApiKeyError when neither source has a key", () => {
    getUserSettingsMock.mockReturnValue(null);
    delete process.env.ANTHROPIC_API_KEY;
    expect(() => resolveApiKeyForUser(1)).toThrow(MissingApiKeyError);
  });

  it("after BYOK clear (anthropic_key=null), env wins instead of throwing if env is set", () => {
    // Regression guard: a user who has a settings row with a non-key field
    // (e.g., model_pref) but no anthropic_key must still fall through to env.
    getUserSettingsMock.mockReturnValue({
      anthropic_key: null,
      model_pref: "claude-sonnet-4-6",
    });
    process.env.ANTHROPIC_API_KEY = "sk-ant-env-GHI";
    expect(resolveApiKeyForUser(1).origin).toBe("env");
  });

  it("withholds the server key from anyone but the operator by default", () => {
    getUserSettingsMock.mockReturnValue(null);
    process.env.ANTHROPIC_API_KEY = "sk-ant-env-JKL";
    expect(() => resolveApiKeyForUser(2)).toThrow(MissingApiKeyError);
  });

  it("still uses another user's own key", () => {
    getUserSettingsMock.mockReturnValue({ anthropic_key: "sk-ant-byok-MNO" });
    process.env.ANTHROPIC_API_KEY = "sk-ant-env-JKL";
    expect(resolveApiKeyForUser(2)).toEqual({ key: "sk-ant-byok-MNO", origin: "user" });
  });

  it("serves every user with COACH_SHARED_KEYS=all", () => {
    getUserSettingsMock.mockReturnValue(null);
    process.env.ANTHROPIC_API_KEY = "sk-ant-env-JKL";
    vi.stubEnv("COACH_SHARED_KEYS", "all");
    expect(resolveApiKeyForUser(2).origin).toBe("env");
  });

  it("serves nobody when ADMIN_APPLE_SUB is unset", () => {
    getUserSettingsMock.mockReturnValue(null);
    process.env.ANTHROPIC_API_KEY = "sk-ant-env-JKL";
    vi.stubEnv("ADMIN_APPLE_SUB", "");
    expect(() => resolveApiKeyForUser(1)).toThrow(MissingApiKeyError);
  });
});
