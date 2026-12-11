import type { Tool } from "@anthropic-ai/sdk/resources/messages";

// Input schemas shared by the Coach tool registry (tool-registry.ts). Pure data:
// no server-only import, no database access.

export const INTENSITY_VALUES = ["hard", "moderate", "reduced", "rest"] as const;

export const SAVE_WORKOUT_PLAN_SCHEMA: Tool["input_schema"] = {
  type: "object",
  properties: {
    title: {
      type: "string",
      description: "Short plan name, e.g. 'Push / Pull / Legs'.",
    },
    tag: {
      type: "string",
      description:
        "Optional one-word category shown as a chip, e.g. 'Recovery-tuned', 'Strength', 'Aerobic'.",
    },
    description: {
      type: "string",
      description: "Optional one-line summary of the plan.",
    },
    why: {
      type: "string",
      description:
        "Optional rationale tying the prescription to the user's recovery / HRV trend. Surfaced as a 'Why this prescription' note on the Plans page.",
    },
    goal: {
      type: "string",
      description:
        "Optional target the plan builds to, in one line with its numbers, e.g. 'Half marathon at 10:00/mi (2:11) in April'. Shown at the top of the plan.",
    },
    end_date: {
      type: "string",
      description: "Optional race day or last day of the plan, YYYY-MM-DD. The last phase runs to it.",
    },
    make_active: {
      type: "boolean",
      description:
        "When true, this plan becomes the user's single active plan and any other active plan is deactivated. Default false.",
    },
    days: {
      type: "array",
      description: "Ordered training days. At least one day is required.",
      items: {
        type: "object",
        properties: {
          name: {
            type: "string",
            description: "Day name, e.g. 'Push', 'Pull', 'Legs', 'Rest'.",
          },
          focus: {
            type: "string",
            description:
              "Optional muscle-group focus, e.g. 'Chest · Shoulders · Triceps'.",
          },
          intensity: {
            type: "string",
            enum: INTENSITY_VALUES as unknown as string[],
            description:
              "Recovery-scaled intensity for the day. One of: hard, moderate, reduced, rest.",
          },
          exercises: {
            type: "array",
            description:
              "Exercises for the day. Required and non-empty for non-rest days; may be empty for a pure rest day.",
            items: {
              type: "object",
              properties: {
                name: {
                  type: "string",
                  description: "Exercise name, e.g. 'Barbell Bench Press'.",
                },
                scheme: {
                  type: "string",
                  description: "Sets × reps scheme, e.g. '4 × 5' or '3 × 12'.",
                },
                note: {
                  type: "string",
                  description: "Optional cue, e.g. '↓load' or 'tempo 3-1-1'.",
                },
              },
              required: ["name", "scheme"],
              additionalProperties: false,
            },
          },
        },
        required: ["name", "intensity", "exercises"],
        additionalProperties: false,
      },
    },
    phases: {
      type: "array",
      description:
        "Optional blocks the plan moves through, in start order, when sessions progress over weeks (base, build, race pace, taper). Use these instead of writing each phase as an exercise. A phase runs from its start_date until the next phase starts; the last runs to end_date.",
      items: {
        type: "object",
        properties: {
          name: { type: "string", description: "Phase name, e.g. 'Base' or 'Race pace'." },
          start_date: { type: "string", description: "First day of the phase, YYYY-MM-DD." },
          sessions: {
            type: "array",
            description: "How days change in this phase: one entry per day that changes.",
            items: {
              type: "object",
              properties: {
                day: {
                  type: "string",
                  description: "The name of a day in days, copied exactly, e.g. 'Wednesday – Quality'.",
                },
                detail: {
                  type: "string",
                  description: "That day during this phase, with paces and distances, e.g. '4 × 6 min @ 10:45–11:15/mi, 2 min jog between'.",
                },
              },
              required: ["day", "detail"],
              additionalProperties: false,
            },
          },
        },
        required: ["name", "start_date", "sessions"],
        additionalProperties: false,
      },
    },
    guidelines: {
      type: "array",
      description:
        "Optional standing rules and check-ins that go with the plan, one per entry: weekly volume and cutback weeks, strength, taper, time trials, recovery or HRV rules, sleep.",
      items: {
        type: "object",
        properties: {
          title: { type: "string", description: "Short name, e.g. 'Weekly miles', 'Taper', '5K time trial'." },
          detail: {
            type: "string",
            description: "What to do, with the numbers, e.g. '18–20 now, up to 25–28 by March. Every 4th week, cut back about 25%.'",
          },
        },
        required: ["title", "detail"],
        additionalProperties: false,
      },
    },
  },
  required: ["title", "days"],
  additionalProperties: false,
};

export const DATE_RANGE_SCHEMA: Tool["input_schema"] & { properties: { start_date: object; end_date: object } } = {
  type: "object",
  properties: {
    start_date: {
      type: "string",
      description: "Start date for the query, inclusive, in YYYY-MM-DD format.",
    },
    end_date: {
      type: "string",
      description: "End date for the query, inclusive, in YYYY-MM-DD format.",
    },
  },
  required: ["start_date", "end_date"],
  additionalProperties: false,
};

// query_workouts adds two nullable filters. Strict tools need every property
// listed as required, so "not set" is an explicit null (same as query_steps).
export const WORKOUTS_SCHEMA = {
  ...DATE_RANGE_SCHEMA,
  properties: {
    ...DATE_RANGE_SCHEMA.properties,
    sport: {
      anyOf: [{ type: "string" }, { type: "null" }],
      description:
        "Only workouts whose sport contains this text, case-insensitive (\"run\" matches running). Null for every sport.",
    },
    group_by: {
      anyOf: [
        { type: "string", enum: ["week", "month"] },
        { type: "null" },
      ],
      description:
        "\"week\" or \"month\" returns one summary per period and sport for the whole range instead of individual workouts. Null for workout rows.",
    },
  },
  required: ["start_date", "end_date", "sport", "group_by"],
};

export const EMPTY_INPUT_SCHEMA: Tool["input_schema"] = {
  type: "object",
  properties: {},
  required: [],
  additionalProperties: false,
};

export const STEPS_SCHEMA: Tool["input_schema"] = {
  ...DATE_RANGE_SCHEMA,
  properties: {
    ...DATE_RANGE_SCHEMA.properties,
    source: {
      // Anthropic strict tools reject enums whose declared type is an
      // array. Keep the nullable default in its own schema alternative.
      anyOf: [
        { type: "string", enum: ["whoop", "apple_health"] },
        { type: "null" },
      ],
      description: "Null reads the user's main device. Name a source only when the user asks for that one.",
    },
  },
  required: ["start_date", "end_date", "source"],
};
