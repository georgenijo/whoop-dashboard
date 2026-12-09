// @vitest-environment node
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));

const getUserSettingsMock = vi.fn();
const listCursorModelsForKeyMock = vi.fn();

vi.mock("@/lib/db", () => ({
  getUserSettings: (...args: unknown[]) => getUserSettingsMock(...args),
}));
// User 7 is the operator (ADMIN_APPLE_SUB); user 8 is someone else.
vi.mock("@/lib/db/auth", () => ({
  getUserById: (id: number) => ({ id, apple_sub: id === 7 ? "admin-sub" : "other-sub" }),
}));
vi.mock("./cursor-models", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./cursor-models")>();
  return {
    ...actual,
    listCursorModelsForKey: (...args: unknown[]) =>
      listCursorModelsForKeyMock(...args),
  };
});

import {
  MissingCursorKeyError,
  probeCursorKey,
  resolveCursorKey,
} from "./cursor-key";

const originalEnvKey = process.env.CURSOR_API_KEY;

beforeEach(() => {
  getUserSettingsMock.mockReset();
  listCursorModelsForKeyMock.mockReset();
  delete process.env.CURSOR_API_KEY;
  vi.stubEnv("ADMIN_APPLE_SUB", "admin-sub");
});

afterEach(() => {
  vi.unstubAllEnvs();
  if (originalEnvKey === undefined) delete process.env.CURSOR_API_KEY;
  else process.env.CURSOR_API_KEY = originalEnvKey;
});

describe("resolveCursorKey", () => {
  it("prefers the user's decrypted key", () => {
    getUserSettingsMock.mockReturnValue({ cursor_key: "crsr_personal" });
    process.env.CURSOR_API_KEY = "crsr_shared";
    expect(resolveCursorKey(7)).toEqual({
      key: "crsr_personal",
      origin: "user",
    });
    expect(getUserSettingsMock).toHaveBeenCalledWith(7);
  });

  it("falls back to the shared environment key", () => {
    getUserSettingsMock.mockReturnValue({ cursor_key: null });
    process.env.CURSOR_API_KEY = "crsr_shared";
    expect(resolveCursorKey(7)).toEqual({
      key: "crsr_shared",
      origin: "env",
    });
  });

  it("withholds the shared key from anyone but the operator by default", () => {
    getUserSettingsMock.mockReturnValue({ cursor_key: null });
    process.env.CURSOR_API_KEY = "crsr_shared";
    expect(() => resolveCursorKey(8)).toThrow(MissingCursorKeyError);
  });

  it("throws when neither key exists", () => {
    getUserSettingsMock.mockReturnValue(null);
    expect(() => resolveCursorKey(7)).toThrow(MissingCursorKeyError);
  });
});

describe("probeCursorKey", () => {
  it("uses the model catalog with the candidate key", async () => {
    listCursorModelsForKeyMock.mockResolvedValue([
      {
        id: "composer-2.5",
        display_name: "Composer 2.5",
        description: null,
      },
    ]);
    await expect(probeCursorKey("crsr_candidate")).resolves.toBe("ok");
    expect(listCursorModelsForKeyMock).toHaveBeenCalledWith("crsr_candidate", undefined, { fresh: true });
  });

  it("classifies a catalog authentication failure", async () => {
    const { CursorModelCatalogError } = await import("./cursor-models");
    listCursorModelsForKeyMock.mockRejectedValue(
      new CursorModelCatalogError("invalid_key", "rejected"),
    );
    await expect(probeCursorKey("crsr_bad")).resolves.toBe("invalid_key");
  });

  it("classifies catalog network failures as probe failures", async () => {
    const { CursorModelCatalogError } = await import("./cursor-models");
    listCursorModelsForKeyMock.mockRejectedValue(
      new CursorModelCatalogError("unavailable", "network"),
    );
    await expect(probeCursorKey("crsr_candidate")).resolves.toBe(
      "probe_failed",
    );
  });
});
