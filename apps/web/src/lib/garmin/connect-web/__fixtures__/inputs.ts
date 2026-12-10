// Coach-tool-shaped workout inputs used by the conversion tests. Invented
// workouts: no real person's data.

export const EASY_RUN_INPUT = {
  sport: "running",
  description: "Easy aerobic run",
  steps: [
    { kind: "warmup", end: { type: "time", seconds: 300 }, target: { type: "none" } },
    { kind: "interval", end: { type: "time", seconds: 2400 }, target: { type: "hr_zone", zone: 2 }, note: "Conversational" },
    { kind: "cooldown", end: { type: "lap_button" } },
  ],
};

/** 3 x 1 mile at 7:10-7:30 per mile with 2 minute jog recoveries, in miles. */
export const THREE_MILE_REPEATS_INPUT = {
  sport: "running",
  description: "Threshold repeats",
  steps: [
    { kind: "warmup", end: { type: "time", seconds: 600 } },
    {
      kind: "repeat",
      iterations: 3,
      steps: [
        {
          kind: "interval",
          end: { type: "distance", distance: 1, distance_unit: "mi" },
          target: { type: "pace", pace_fast: "7:10", pace_slow: "7:30", pace_unit: "mi" },
        },
        { kind: "recovery", end: { type: "time", seconds: 120 } },
      ],
    },
    { kind: "cooldown", end: { type: "time", seconds: 600 } },
  ],
};

/** Two repeat blocks in one workout, kilometres by default, one HR-range target. */
export const TWO_BLOCKS_INPUT = {
  sport: "running",
  steps: [
    { kind: "warmup", end: { type: "distance", distance: 2, distance_unit: "km" } },
    {
      kind: "repeat",
      iterations: 4,
      steps: [
        { kind: "interval", end: { type: "distance", distance: 400, distance_unit: "m" }, target: { type: "pace", pace_fast: "4:00", pace_slow: "4:10" } },
        { kind: "recovery", end: { type: "distance", distance: 200, distance_unit: "m" } },
      ],
    },
    { kind: "rest", end: { type: "lap_button" } },
    {
      kind: "repeat",
      iterations: 2,
      steps: [
        { kind: "interval", end: { type: "time", seconds: 300 }, target: { type: "hr_range", hr_min: 160, hr_max: 172 } },
        { kind: "rest", end: { type: "time", seconds: 60 } },
      ],
    },
    { kind: "cooldown", end: { type: "distance", distance: 1.5, distance_unit: "km" } },
  ],
};
