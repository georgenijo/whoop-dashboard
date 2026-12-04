import { describe, expect, it } from "vitest";
import { emptyRunExtras, hasRunExtras, humanizeGarminKey, parseRunExtras } from "./run-metrics";
import { feelLabel } from "./streams";

// Field names and values as the activity-list item carries them for a real
// lactate-threshold run (numbers only; nothing identifying).
const RAW = {
  aerobicTrainingEffect: 4.6,
  anaerobicTrainingEffect: 2.1,
  trainingEffectLabel: "LACTATE_THRESHOLD",
  aerobicTrainingEffectMessage: "HIGHLY_IMPROVING_LACTATE_THRESHOLD_13",
  anaerobicTrainingEffectMessage: "MAINTAINING_ANAEROBIC_POWER_6",
  activityTrainingLoad: 157.5,
  avgStrideLength: 86.9,
  steps: 10132,
  fastestSplit_1000: 331.2,
  fastestSplit_1609: 540.5,
  fastestSplit_5000: 1720.9,
  movingDuration: 3590.1,
  elapsedDuration: 3720.4,
  differenceBodyBattery: -20,
  waterEstimated: 380,
  vO2MaxValue: 44,
};

describe("parseRunExtras", () => {
  it("reads every extra from the stored list item (string or object)", () => {
    const expected = {
      aerobic_te: 4.6,
      anaerobic_te: 2.1,
      te_label: "Lactate threshold",
      aerobic_te_message: "Highly improving lactate threshold",
      anaerobic_te_message: "Maintaining anaerobic power",
      training_load: 157.5,
      avg_stride_length_cm: 86.9,
      steps: 10132,
      fastest_1k_s: 331.2,
      fastest_mile_s: 540.5,
      fastest_5k_s: 1720.9,
      moving_duration_s: 3590.1,
      elapsed_duration_s: 3720.4,
      body_battery_delta: -20,
      water_ml: 380,
      vo2max: 44,
    };
    expect(parseRunExtras(JSON.stringify(RAW))).toEqual(expected);
    expect(parseRunExtras(RAW)).toEqual(expected);
  });

  it("leaves absent fields null instead of inventing values", () => {
    const e = parseRunExtras({ aerobicTrainingEffect: 3.2, activityTrainingLoad: 80 });
    expect(e.aerobic_te).toBe(3.2);
    expect(e.training_load).toBe(80);
    expect(e.fastest_5k_s).toBeNull();
    expect(e.vo2max).toBeNull();
    expect(e.body_battery_delta).toBeNull();
    expect(hasRunExtras(e)).toBe(true);
  });

  it("treats zero / negative / non-numeric values as absent, except a Body Battery change", () => {
    const e = parseRunExtras({
      aerobicTrainingEffect: 0,
      activityTrainingLoad: -1,
      steps: "10132",
      waterEstimated: null,
      vO2MaxValue: 0,
      differenceBodyBattery: 0,
    });
    expect(e).toEqual({ ...emptyRunExtras(), body_battery_delta: 0 });
  });

  it("never throws on a missing or malformed payload", () => {
    for (const bad of [null, undefined, "", "not json", "[1,2]", 7, [], "null"]) {
      expect(parseRunExtras(bad)).toEqual(emptyRunExtras());
    }
    expect(hasRunExtras(emptyRunExtras())).toBe(false);
  });
});

describe("humanizeGarminKey", () => {
  it("drops the trailing message id and sentence-cases the rest", () => {
    expect(humanizeGarminKey("HIGHLY_IMPROVING_LACTATE_THRESHOLD_13")).toBe(
      "Highly improving lactate threshold",
    );
    expect(humanizeGarminKey("LACTATE_THRESHOLD")).toBe("Lactate threshold");
    expect(humanizeGarminKey("BASE_2")).toBe("Base");
  });

  it("keeps digits that are part of the name and rejects non-strings", () => {
    expect(humanizeGarminKey("VO2_MAX_BOOST")).toBe("Vo2 max boost");
    expect(humanizeGarminKey("")).toBeNull();
    expect(humanizeGarminKey("_12")).toBeNull();
    expect(humanizeGarminKey(null)).toBeNull();
    expect(humanizeGarminKey(5)).toBeNull();
  });
});

describe("feelLabel", () => {
  it("maps Garmin's 0-100 feel to its five labels", () => {
    expect([0, 25, 50, 75, 100].map(feelLabel)).toEqual([
      "Very weak",
      "Weak",
      "Normal",
      "Strong",
      "Very strong",
    ]);
    expect(feelLabel(null)).toBeNull();
    expect(feelLabel(140)).toBeNull();
  });
});
