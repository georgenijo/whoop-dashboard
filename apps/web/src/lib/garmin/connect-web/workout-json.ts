import {
  estimateDurationSeconds,
  type EndCondition,
  type FlatStep,
  type StepTarget,
  type StructuredWorkout,
  type WorkoutSport,
} from "./workout-model";

// StructuredWorkout -> the JSON Garmin Connect's workout-service accepts on
// `POST /workout-service/workout`. Shapes and ids follow what python-garminconnect
// and garminconnect-js send, which mirror the Garmin Connect web editor.
//
// NOT VERIFIED LIVE (no Garmin account was available when this was written):
// the pace-zone value order (slow bound first) is the one most likely to need a
// flip; it is isolated in `paceValues`.

const SPORT: Record<WorkoutSport, { sportTypeId: number; sportTypeKey: string; displayOrder: number }> = {
  running: { sportTypeId: 1, sportTypeKey: "running", displayOrder: 1 },
  cycling: { sportTypeId: 2, sportTypeKey: "cycling", displayOrder: 2 },
};

const STEP_TYPE = {
  warmup: { stepTypeId: 1, stepTypeKey: "warmup", displayOrder: 1 },
  cooldown: { stepTypeId: 2, stepTypeKey: "cooldown", displayOrder: 2 },
  interval: { stepTypeId: 3, stepTypeKey: "interval", displayOrder: 3 },
  recovery: { stepTypeId: 4, stepTypeKey: "recovery", displayOrder: 4 },
  rest: { stepTypeId: 5, stepTypeKey: "rest", displayOrder: 5 },
  repeat: { stepTypeId: 6, stepTypeKey: "repeat", displayOrder: 6 },
} as const;

const END_CONDITION = {
  lap_button: { conditionTypeId: 1, conditionTypeKey: "lap.button", displayOrder: 1, displayable: true },
  time: { conditionTypeId: 2, conditionTypeKey: "time", displayOrder: 2, displayable: true },
  distance: { conditionTypeId: 3, conditionTypeKey: "distance", displayOrder: 3, displayable: true },
  iterations: { conditionTypeId: 7, conditionTypeKey: "iterations", displayOrder: 7, displayable: false },
} as const;

const TARGET_TYPE = {
  none: { workoutTargetTypeId: 1, workoutTargetTypeKey: "no.target", displayOrder: 1 },
  heart: { workoutTargetTypeId: 4, workoutTargetTypeKey: "heart.rate.zone", displayOrder: 4 },
  pace: { workoutTargetTypeId: 6, workoutTargetTypeKey: "pace.zone", displayOrder: 6 },
} as const;

/** Garmin stores a pace range as speeds in m/s. Slow bound first. */
function paceValues(t: Extract<StepTarget, { type: "pace" }>): [number, number] {
  return [t.min_mps, t.max_mps];
}

function endCondition(end: EndCondition): { condition: object; value: number | null } {
  switch (end.type) {
    case "time":
      return { condition: END_CONDITION.time, value: end.seconds };
    case "distance":
      return { condition: END_CONDITION.distance, value: end.meters };
    case "lap_button":
      return { condition: END_CONDITION.lap_button, value: null };
  }
}

function target(t: StepTarget | undefined): {
  targetType: object;
  targetValueOne: number | null;
  targetValueTwo: number | null;
  zoneNumber: number | null;
} {
  if (!t) return { targetType: TARGET_TYPE.none, targetValueOne: null, targetValueTwo: null, zoneNumber: null };
  switch (t.type) {
    case "pace": {
      const [one, two] = paceValues(t);
      return { targetType: TARGET_TYPE.pace, targetValueOne: one, targetValueTwo: two, zoneNumber: null };
    }
    case "hr_range":
      return { targetType: TARGET_TYPE.heart, targetValueOne: t.min_bpm, targetValueTwo: t.max_bpm, zoneNumber: null };
    case "hr_zone":
      return { targetType: TARGET_TYPE.heart, targetValueOne: null, targetValueTwo: null, zoneNumber: t.zone };
  }
}

function executableStep(step: FlatStep, stepOrder: number, childStepId: number | null) {
  const { condition, value } = endCondition(step.end);
  return {
    type: "ExecutableStepDTO",
    stepId: null,
    stepOrder,
    stepType: STEP_TYPE[step.kind],
    childStepId,
    description: step.note ?? null,
    endCondition: condition,
    endConditionValue: value,
    preferredEndConditionUnit: null,
    ...target(step.target),
    strokeType: { strokeTypeId: 0, strokeTypeKey: null, displayOrder: 0 },
    equipmentType: { equipmentTypeId: 0, equipmentTypeKey: null, displayOrder: 0 },
  };
}

/** The `workout-service` payload for one workout. */
export function toGarminWorkoutJson(name: string, workout: StructuredWorkout): Record<string, unknown> {
  const sport = SPORT[workout.sport];
  let order = 0;
  let groupId = 0;
  const steps = workout.steps.map((s) => {
    if (s.kind !== "repeat") {
      order += 1;
      return executableStep(s, order, null);
    }
    order += 1;
    groupId += 1;
    const groupOrder = order;
    const children = s.steps.map((c) => {
      order += 1;
      return executableStep(c, order, groupId);
    });
    return {
      type: "RepeatGroupDTO",
      stepId: null,
      stepOrder: groupOrder,
      stepType: STEP_TYPE.repeat,
      childStepId: groupId,
      numberOfIterations: s.iterations,
      workoutSteps: children,
      endCondition: END_CONDITION.iterations,
      endConditionValue: s.iterations,
      preferredEndConditionUnit: null,
      smartRepeat: false,
    };
  });

  const estimated = estimateDurationSeconds(workout);
  return {
    workoutName: name,
    description: workout.description ?? null,
    sportType: sport,
    ...(estimated != null ? { estimatedDurationInSecs: estimated } : {}),
    workoutSegments: [{ segmentOrder: 1, sportType: sport, workoutSteps: steps }],
  };
}
