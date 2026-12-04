// @vitest-environment node
import { describe, expect, it, vi } from "vitest";
import { buildSyntheticFit, SYNTH_CENTER } from "./__fixtures__/synthetic-activity";
import { FitParseError, parseFitActivity } from "./fit";

vi.mock("server-only", () => ({}));

describe("parseFitActivity (synthetic FIT built with Garmin's encoder)", () => {
  const parsed = parseFitActivity(buildSyntheticFit());

  it("reads the activity header", () => {
    expect(parsed.record_count).toBe(1200);
    expect(parsed.sport).toBe("running");
    expect(parsed.start_utc).toBe("2026-11-30T22:51:40.000Z");
    expect(parsed.duration_sec).toBe(1199);
  });

  it("downsamples 1 Hz records to a 5 s grid with every channel", () => {
    const s = parsed.series!;
    expect(s.step_sec).toBe(5);
    expect(s.hr).toHaveLength(240); // 1199 s / 5 s + 1
    for (const k of ["hr", "speed", "alt", "cad", "pwr", "dist"] as const) {
      expect(s[k], k).toHaveLength(240);
    }
    expect(s.hr![0]).toBe(120);
    expect(s.hr![239]).toBeGreaterThan(155);
    // Running cadence is stored per leg: (82 + 0.5) * 2 steps per minute.
    expect(s.cad![10]).toBe(165);
    expect(s.pwr![10]).toBe(230);
    // Cumulative distance, last sample of each bucket.
    expect(s.dist![1]).toBe(27); // t=9 s -> 9 * 3 m
    expect(s.speed![0]).toBeGreaterThan(2.4);
  });

  it("keeps a simplified route in degrees with a bbox from the full track", () => {
    const r = parsed.route!;
    expect(r.points.length).toBeGreaterThan(8);
    expect(r.points.length).toBeLessThanOrEqual(2000);
    expect(r.points.length).toBeLessThan(1200); // simplified, not copied
    const [minLat, minLon, maxLat, maxLon] = r.bbox;
    expect(minLat).toBeCloseTo(SYNTH_CENTER.lat - 0.0027, 3);
    expect(maxLat).toBeCloseTo(SYNTH_CENTER.lat + 0.0027, 3);
    expect(minLon).toBeCloseTo(SYNTH_CENTER.lon - 0.0027, 3);
    expect(maxLon).toBeCloseTo(SYNTH_CENTER.lon + 0.0027, 3);
    for (const [lat, lon] of r.points) {
      expect(lat).toBeGreaterThanOrEqual(minLat - 1e-6);
      expect(lat).toBeLessThanOrEqual(maxLat + 1e-6);
      expect(lon).toBeGreaterThanOrEqual(minLon - 1e-6);
      expect(lon).toBeLessThanOrEqual(maxLon + 1e-6);
    }
    // A closed loop: it ends where it started.
    expect(r.points[0][0]).toBeCloseTo(r.points[r.points.length - 1][0], 3);
  });

  it("reads laps with pace inputs, elevation and per-leg cadence doubled", () => {
    expect(parsed.laps).toHaveLength(4);
    expect(parsed.laps[0]).toEqual({
      index: 1,
      start_sec: 0,
      duration_sec: 300,
      distance_m: 900,
      avg_hr: 130,
      max_hr: 135,
      avg_speed_mps: 3,
      elev_gain_m: 10,
      elev_loss_m: 8,
      avg_cadence_spm: 165,
      avg_power_w: 230,
    });
    expect(parsed.laps[2].start_sec).toBe(600);
    expect(parsed.laps[3].avg_hr).toBe(145);
  });

  it("does not double cadence for cycling", () => {
    const bike = parseFitActivity(buildSyntheticFit({ sport: "cycling", seconds: 60 }));
    expect(bike.sport).toBe("cycling");
    // 82 + 0.5 fractional, not doubled (rounded to a whole rpm).
    expect(bike.series!.cad![2]).toBe(83);
  });

  it("has no route when the file carries no GPS (treadmill), and no hr channel when absent", () => {
    const indoor = parseFitActivity(buildSyntheticFit({ gps: false, hr: false, seconds: 120 }));
    expect(indoor.route).toBeNull();
    expect(indoor.series!.hr).toBeNull();
    expect(indoor.series!.speed).not.toBeNull();
  });

  it("reads the feel and RPE the athlete entered (RPE is stored x10), and the stride series", () => {
    const run = parseFitActivity(
      buildSyntheticFit({ seconds: 120, stepLengthMm: 870, workoutFeel: 75, workoutRpe: 70 }),
    );
    expect(run.session).toEqual({ feel: 75, rpe: 7 });
    // Millimetres per step, bucket-averaged like the other channels.
    expect(run.series!.stride).toHaveLength(run.series!.hr!.length);
    expect(run.series!.stride![3]).toBe(870);
  });

  it("has no session effort or stride channel when the watch recorded none", () => {
    expect(parsed.session).toBeNull();
    expect(parsed.series!.stride).toBeNull();
  });

  it("keeps feel when only feel was answered, and RPE when only RPE was", () => {
    expect(parseFitActivity(buildSyntheticFit({ seconds: 30, workoutFeel: 25 })).session).toEqual({
      feel: 25,
      rpe: null,
    });
    expect(parseFitActivity(buildSyntheticFit({ seconds: 30, workoutRpe: 85 })).session).toEqual({
      feel: null,
      rpe: 8.5,
    });
  });

  it("rejects bytes that are not a FIT file", () => {
    expect(() => parseFitActivity(new Uint8Array([1, 2, 3, 4, 5]))).toThrow(FitParseError);
    expect(() => parseFitActivity(new Uint8Array(0))).toThrow(FitParseError);
    expect(() => parseFitActivity(Buffer.from("PK\x03\x04 not a fit file at all"))).toThrow(FitParseError);
  });

  it("rejects a FIT file without records", () => {
    // Header-only FIT (14-byte header, 0 data bytes, CRC): decodes, but has nothing to plot.
    const bytes = buildSyntheticFit({ seconds: 1 }).slice(0, 14);
    expect(() => parseFitActivity(bytes)).toThrow(FitParseError);
  });
});
