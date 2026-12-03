// Dependency-free bridge that lets pure modules (lib/analytics/*, which must
// not import the DB) honor Settings → Features overrides.
//
// lib/feature-flags.ts registers the real, DB-backed reader on import, and
// src/instrumentation.ts imports it at server start, so every server request
// sees the reader no matter which module graph a route was bundled into (the
// reader lives on globalThis, not in module state). Where nothing registered
// it — browser bundles, pure unit tests — the lookup returns null and callers
// fall back to their env check.

type OverrideReader = (key: string) => boolean | null;

const READER = Symbol.for("whoop-dashboard.featureFlagOverrideReader");

type Slot = { [READER]?: OverrideReader | null };

export function setFeatureFlagOverrideReader(reader: OverrideReader | null): void {
  (globalThis as Slot)[READER] = reader;
}

/** The stored override for `key`, or null when none is set or no reader is registered. */
export function runtimeFeatureFlagOverride(key: string): boolean | null {
  const reader = (globalThis as Slot)[READER];
  if (typeof reader !== "function") return null;
  try {
    return reader(key);
  } catch {
    return null;
  }
}
