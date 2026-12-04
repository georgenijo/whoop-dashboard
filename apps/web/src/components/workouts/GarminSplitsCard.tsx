import { paceFromSpeed, type GarminLap } from "@/lib/garmin/streams";

// Lap splits table from the Garmin FIT `lap` messages. Server-rendered; at phone
// width the table scrolls inside its own wrapper, never the page.

function clock(sec: number | null): string {
  if (sec == null) return "—";
  const total = Math.round(sec);
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  return h > 0
    ? `${h}:${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`
    : `${m}:${String(s).padStart(2, "0")}`;
}

function pace(speed: number | null): string {
  const p = paceFromSpeed(speed);
  return p == null ? "—" : clock(p);
}

export default function GarminSplitsCard({ laps }: { laps: GarminLap[] }) {
  if (laps.length === 0) return null;
  const paces = laps.map((l) => paceFromSpeed(l.avg_speed_mps));
  // The fastest lap is picked among real laps: a 190 m cool-down tail would
  // otherwise "win" on pace alone.
  const longest = Math.max(...laps.map((l) => l.distance_m ?? 0));
  const comparable = paces.filter(
    (p, i): p is number => p != null && (laps[i].distance_m ?? 0) >= longest * 0.5,
  );
  const fastest = comparable.length > 1 ? Math.min(...comparable) : null;
  const hasCad = laps.some((l) => l.avg_cadence_spm != null);
  const hasPwr = laps.some((l) => l.avg_power_w != null);

  return (
    <section className="card">
      <div className="card-head">
        <div>
          <div className="card-title">
            <span className="dot" style={{ background: "#4db8f0", color: "#4db8f0" }} />
            Splits
          </div>
          <div className="card-sub" style={{ marginTop: 4 }}>
            Garmin · {laps.length} {laps.length === 1 ? "lap" : "laps"}
          </div>
        </div>
      </div>
      <div className="splits-wrap">
        <table className="splits-table">
          <thead>
            <tr>
              <th>Lap</th>
              <th>Dist</th>
              <th>Time</th>
              <th>Pace</th>
              <th>HR</th>
              <th>Elev</th>
              {hasCad ? <th>Cad</th> : null}
              {hasPwr ? <th>Pwr</th> : null}
            </tr>
          </thead>
          <tbody>
            {laps.map((l, i) => (
              <tr key={l.index} className={fastest != null && paces[i] === fastest ? "fastest" : undefined}>
                <td>{l.index}</td>
                <td>{l.distance_m != null ? (l.distance_m / 1000).toFixed(2) : "—"}</td>
                <td>{clock(l.duration_sec)}</td>
                <td>{pace(l.avg_speed_mps)}</td>
                <td>
                  {l.avg_hr != null ? l.avg_hr : "—"}
                  {l.max_hr != null ? <span className="sub">/{l.max_hr}</span> : null}
                </td>
                <td>
                  {l.elev_gain_m != null || l.elev_loss_m != null ? (
                    <>
                      +{l.elev_gain_m ?? 0}
                      <span className="sub">/−{l.elev_loss_m ?? 0}</span>
                    </>
                  ) : (
                    "—"
                  )}
                </td>
                {hasCad ? <td>{l.avg_cadence_spm ?? "—"}</td> : null}
                {hasPwr ? <td>{l.avg_power_w ?? "—"}</td> : null}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <div className="card-sub" style={{ marginTop: 10 }}>
        Dist km · pace /km · HR avg/max bpm · elevation gain/loss m
      </div>
    </section>
  );
}
