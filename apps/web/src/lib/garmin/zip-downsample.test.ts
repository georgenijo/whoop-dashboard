// @vitest-environment node
import { describe, expect, it } from "vitest";
import { buildSyntheticFit, buildZip } from "./__fixtures__/synthetic-activity";
import {
  downsampleSeries,
  MAX_SERIES_POINTS,
  routeBbox,
  simplifyRoute,
  type RawSample,
} from "./downsample";
import { ArchiveError, extractFirstFitFromZip, MAX_FIT_BYTES, unpackActivityFile } from "./zip";

describe("zip", () => {
  const fit = Buffer.from(buildSyntheticFit({ seconds: 30 }));

  it("extracts the .fit entry from a deflated zip (what Garmin's download is)", () => {
    const zip = buildZip("25251408343_ACTIVITY.fit", fit);
    expect(zip.length).toBeLessThan(fit.length);
    expect(extractFirstFitFromZip(zip).equals(fit)).toBe(true);
    expect(unpackActivityFile(zip)).toMatchObject({ format: "zip" });
  });

  it("extracts a stored (uncompressed) entry", () => {
    expect(extractFirstFitFromZip(buildZip("a.fit", fit, "store")).equals(fit)).toBe(true);
  });

  it("passes a bare FIT file through", () => {
    const out = unpackActivityFile(fit);
    expect(out.format).toBe("fit");
    expect(out.fit.equals(fit)).toBe(true);
  });

  it("rejects non-archives, archives without a .fit entry, and truncated ones", () => {
    expect(() => unpackActivityFile(Buffer.from("<html>nope</html>"))).toThrow(ArchiveError);
    expect(() => extractFirstFitFromZip(buildZip("readme.txt", fit))).toThrow(/no \.fit entry/);
    const zip = buildZip("a.fit", fit);
    expect(() => extractFirstFitFromZip(zip.subarray(0, zip.length - 30))).toThrow(ArchiveError);
  });

  it("refuses an entry that declares an absurd size, and a corrupt deflate stream", () => {
    const zip = buildZip("a.fit", fit);
    const cd = zip.indexOf(Buffer.from([0x50, 0x4b, 0x01, 0x02]));
    const huge = Buffer.from(zip);
    huge.writeUInt32LE(MAX_FIT_BYTES + 1, cd + 24);
    expect(() => extractFirstFitFromZip(huge)).toThrow(/too large/);

    const corrupt = Buffer.from(zip);
    corrupt.fill(0xff, 40, 60); // inside the deflate body
    expect(() => extractFirstFitFromZip(corrupt)).toThrow(ArchiveError);
  });
});

function samples(seconds: number, over: Partial<RawSample> = {}): RawSample[] {
  return Array.from({ length: seconds + 1 }, (_, t) => ({
    t,
    hr: 100 + (t % 10),
    speed: 3,
    alt: 50,
    cad: 160,
    pwr: null,
    dist: t * 3,
    ...over,
  }));
}

describe("downsampleSeries", () => {
  it("averages into 5 s buckets and takes the last cumulative distance", () => {
    const s = downsampleSeries(samples(19))!;
    expect(s.step_sec).toBe(5);
    expect(s.hr).toHaveLength(4);
    // bucket 0 holds t=0..4 -> hr 100..104
    expect(s.hr![0]).toBe(102);
    expect(s.dist![0]).toBe(12); // t=4 -> 12 m
    expect(s.pwr).toBeNull(); // a channel with no data at all is dropped
  });

  it("never exceeds the point budget, even for a 24 hour activity", () => {
    const s = downsampleSeries(samples(86_400))!;
    expect(s.hr!.length).toBeLessThanOrEqual(MAX_SERIES_POINTS);
    expect(s.step_sec).toBeGreaterThan(5);
    const typical = downsampleSeries(samples(7_674))!;
    expect(typical.step_sec).toBe(6); // 7,674 s -> ~1,280 points
    expect(typical.hr!.length).toBeLessThanOrEqual(MAX_SERIES_POINTS);
  });

  it("leaves nulls where the timer was paused or a sensor dropped", () => {
    const all = samples(60).filter((x) => x.t < 20 || x.t >= 40);
    const s = downsampleSeries(all)!;
    expect(s.hr!.slice(4, 8)).toEqual([null, null, null, null]);
    expect(s.hr![3]).not.toBeNull();
    expect(s.hr![8]).not.toBeNull();
  });

  it("returns null with no samples or no channels", () => {
    expect(downsampleSeries([])).toBeNull();
    expect(
      downsampleSeries(samples(10, { hr: null, speed: null, alt: null, cad: null, dist: null })),
    ).toBeNull();
  });
});

describe("simplifyRoute", () => {
  it("collapses a straight line to its endpoints", () => {
    const line: [number, number][] = Array.from({ length: 500 }, (_, i) => [10 + i * 1e-5, 20 + i * 1e-5]);
    expect(simplifyRoute(line)).toHaveLength(2);
  });

  it("keeps the shape of a corner", () => {
    const pts: [number, number][] = [];
    for (let i = 0; i <= 100; i++) pts.push([10, 20 + i * 1e-4]);
    for (let i = 1; i <= 100; i++) pts.push([10 + i * 1e-4, 20.01]);
    const out = simplifyRoute(pts);
    expect(out).toHaveLength(3);
    expect(out[1]).toEqual([10, 20.01]);
  });

  it("stays within the budget on noisy input and keeps both endpoints", () => {
    let seed = 7;
    const rnd = () => ((seed = (seed * 16807) % 2147483647) / 2147483647);
    const noise: [number, number][] = Array.from({ length: 9000 }, () => [
      10 + rnd() * 0.01,
      20 + rnd() * 0.01,
    ]);
    const out = simplifyRoute(noise, 2000);
    expect(out.length).toBeLessThanOrEqual(2000);
    expect(out[0][0]).toBeCloseTo(noise[0][0], 5);
    expect(out[out.length - 1][1]).toBeCloseTo(noise[noise.length - 1][1], 5);
  });

  it("computes a [minLat, minLon, maxLat, maxLon] bbox", () => {
    expect(routeBbox([[1, 5], [3, 2], [2, 9]])).toEqual([1, 2, 3, 9]);
  });
});
