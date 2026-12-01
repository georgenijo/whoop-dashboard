import "server-only";
import { open, openWrite, prepareCached } from "./connection";

// Runtime feature-flag overrides (see lib/feature-flags.ts). One app_settings
// row per overridden flag: key `feature_flag:<ENV_VAR>`, value "1" (on) or
// "0" (off). No row = no override, so the env var decides.

const KEY_PREFIX = "feature_flag:";

function settingKey(envVar: string): string {
  return `${KEY_PREFIX}${envVar}`;
}

function parseOverride(value: string | null | undefined): boolean | null {
  if (value === "1") return true;
  if (value === "0") return false;
  return null;
}

/**
 * The stored override for one flag, or null when there is none (or the DB /
 * app_settings table is missing). Hot path: every flag check on every page
 * render calls this, so it is one primary-key lookup on the shared read-only
 * handle with a cached statement — no write handle, no schema bootstrap, no
 * new connection.
 */
export function readFeatureFlagOverride(envVar: string): boolean | null {
  const db = open();
  if (!db) return null;
  try {
    const row = prepareCached(db, "SELECT value FROM app_settings WHERE key = ?").get(
      settingKey(envVar),
    ) as { value: string | null } | undefined;
    return parseOverride(row?.value);
  } catch {
    // app_settings not created yet on a DB openWrite() never touched.
    return null;
  }
}

export type FeatureFlagOverrideWrite = {
  previous: boolean | null;
  next: boolean | null;
};

/**
 * Set (`true`/`false`) or clear (`null`) a flag's override. Returns the
 * previous and new override, or null when the DB is unavailable.
 */
export function writeFeatureFlagOverride(
  envVar: string,
  value: boolean | null,
): FeatureFlagOverrideWrite | null {
  const db = openWrite();
  if (!db) return null;
  const key = settingKey(envVar);
  const select = db.prepare("SELECT value FROM app_settings WHERE key = ?");
  const write = db.transaction((): FeatureFlagOverrideWrite => {
    const row = select.get(key) as { value: string | null } | undefined;
    const previous = parseOverride(row?.value);
    if (value === null) {
      db.prepare("DELETE FROM app_settings WHERE key = ?").run(key);
    } else {
      db.prepare(
        "INSERT INTO app_settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
      ).run(key, value ? "1" : "0");
    }
    return { previous, next: value };
  });
  return write.immediate();
}
