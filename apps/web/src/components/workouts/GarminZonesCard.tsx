// Time in Garmin's heart-rate zones (zones 1-5, seconds) for a Garmin-linked
// run. Garmin sets the zone boundaries on the watch, so no bpm ranges are shown.
// Same look as the Whoop zones card; the page picks which one to render.

const GARMIN_ZONES = [
  { label: "Z1", color: "#2563eb" },
  { label: "Z2", color: "#06b6d4" },
  { label: "Z3", color: "#facc15" },
  { label: "Z4", color: "#f97316" },
  { label: "Z5", color: "#b91c1c" },
];

function clock(sec: number): string {
  const total = Math.max(0, Math.round(sec));
  const m = Math.floor(total / 60);
  const s = total % 60;
  return `${m}:${s < 10 ? "0" : ""}${s}`;
}

/** True when the seconds array has the five zones and some time in them. */
export function hasGarminZones(seconds: number[] | null | undefined): seconds is number[] {
  return (
    Array.isArray(seconds) &&
    seconds.length >= 5 &&
    seconds.slice(0, 5).reduce((sum, v) => sum + (v > 0 ? v : 0), 0) > 0
  );
}

export default function GarminZonesCard({ seconds }: { seconds: number[] }) {
  if (!hasGarminZones(seconds)) return null;
  const zones = seconds.slice(0, 5).map((v) => Math.max(0, v));
  const total = zones.reduce((a, b) => a + b, 0);
  return (
    <section className="card" data-testid="garmin-zones">
      <div className="card-head">
        <div className="card-title">
          <span className="dot" style={{ background: "#06b6d4", color: "#06b6d4" }} />
          HR Zones
        </div>
        <span className="card-sub">from Garmin · {clock(total)} in zones</span>
      </div>
      <div className="zone-bar">
        {zones.map((s, i) =>
          s > 0 ? (
            <span
              key={GARMIN_ZONES[i].label}
              title={`${GARMIN_ZONES[i].label}: ${clock(s)}`}
              style={{ width: `${(s / total) * 100}%`, background: GARMIN_ZONES[i].color }}
            />
          ) : null,
        )}
      </div>
      <div className="zone-legend zone-legend-5">
        {zones.map((s, i) => (
          <div className="zc" key={GARMIN_ZONES[i].label}>
            <span className="top">
              <i style={{ background: GARMIN_ZONES[i].color }} />
              {GARMIN_ZONES[i].label}
            </span>
            <span className="min">{clock(s)}</span>
            <span className="pct">{Math.round((s / total) * 100)}%</span>
          </div>
        ))}
      </div>
    </section>
  );
}
