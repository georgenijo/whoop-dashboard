// Per-user distance unit for Coach prose (and the unit-aware workout tool
// fields). Pure and dependency-free so the DB layer, the prompt builders and
// the tools can all import it without creating an import cycle.

export type DistanceUnit = "km" | "mi";

export const DEFAULT_DISTANCE_UNIT: DistanceUnit = "km";

const METERS_PER_KM = 1000;
const METERS_PER_MILE = 1609.344;

export function isDistanceUnit(value: unknown): value is DistanceUnit {
  return value === "km" || value === "mi";
}

/** Unknown / unset / corrupt values resolve to the default (km). */
export function resolveDistanceUnit(value: unknown): DistanceUnit {
  return isDistanceUnit(value) ? value : DEFAULT_DISTANCE_UNIT;
}

export function metersToUnit(meters: number, unit: DistanceUnit): number {
  return meters / (unit === "mi" ? METERS_PER_MILE : METERS_PER_KM);
}

/**
 * Per-user directive appended as an UNCACHED prompt block. Stated for every
 * user (km included) so behaviour is explicit rather than model-dependent, and
 * so the cached DEFAULT_SYSTEM_PROMPT block stays byte-identical across users.
 */
export function distanceUnitDirective(unit: DistanceUnit): string {
  const [long, short, pace, other, otherPace] =
    unit === "mi"
      ? ["miles", "mi", "min/mi", "kilometers", "min/km"]
      : ["kilometers", "km", "min/km", "miles", "min/mi"];
  return `## Distance units
The user's distance unit is ${long} (${short}). Always express every distance in ${long} and every pace in ${pace}, converting from meters where needed (tool data reports meters). Never use ${other} or ${otherPace}, and never mix units. Keep using ${long} even if earlier messages in this conversation used ${other}.`;
}
