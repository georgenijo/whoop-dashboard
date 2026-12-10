import { MEALS } from "@/lib/fuel/meals";

// Input schemas and descriptions of Coach's Fuel tools. Pure data (no database
// or server-only imports) so the tool registry can be read anywhere; the
// handlers that run them live in fuel-tools.ts.

export const ESTIMATE_FOOD_DESCRIPTION =
  "Read a meal the person ate from the food photo they attached in this conversation and/or their description, " +
  "and look up the restaurant's own published nutrition. Runs on the person's own model. It does NOT log anything. " +
  "Returns an estimate_id, the items (quantity, per-unit and total kcal/protein/carbs/fat, where each number came from), " +
  "and the day's totals before and after logging. Then show the items and what they do to the day, and ASK whether to " +
  "log them and whether anything is off. Call log_food only after the person agrees in their next message. " +
  "If they correct a count or portion, pass it to log_food as a change; if they correct what the food was, call estimate_food again.";

export const ESTIMATE_FOOD_SCHEMA = {
  type: "object" as const,
  additionalProperties: false,
  required: ["description", "meal", "date", "use_photos"],
  properties: {
    description: {
      type: "string",
      description: "What the person said they had, in their words, with counts and portions (\"2 hot sliders, ate half the fries\"). Empty if they only sent a photo.",
    },
    meal: {
      type: "string",
      enum: [...MEALS, ""],
      description: "The meal, if the person said or it is obvious; empty to use the time of day.",
    },
    date: { type: "string", description: "YYYY-MM-DD the food was eaten; empty for today." },
    use_photos: { type: "boolean", description: "true when the person attached a photo of this food." },
  },
};

export const LOG_FOOD_DESCRIPTION =
  "Log an estimate from estimate_food to the person's Fuel log. This is a WRITE. Call it only after the person said " +
  "yes in a message AFTER you showed the estimate; an estimate made in the same turn is refused. Pass the estimate_id, " +
  "and in changes any counts the person corrected (item index from estimate_food and the new quantity; 0 takes the item out). " +
  "Logging the same estimate twice is a no-op. Returns what was logged and the day's new totals against the target.";

export const LOG_FOOD_SCHEMA = {
  type: "object" as const,
  additionalProperties: false,
  required: ["estimate_id", "changes"],
  properties: {
    estimate_id: { type: "string", description: "The estimate_id estimate_food returned." },
    changes: {
      type: "array",
      description: "Corrections the person made. Empty when they just said yes.",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["item", "quantity"],
        properties: {
          item: { type: "integer", description: "The item's index from estimate_food." },
          quantity: { type: "number", description: "The new quantity; 0 removes the item." },
        },
      },
    },
  },
};

export const QUERY_FOOD_DESCRIPTION =
  "Query the person's Fuel food log for a date range (at most 31 days): per day, the calorie and macro target " +
  "(their base plus that day's workout energy), what they logged by meal, and the totals. Also returns their Fuel " +
  "profile (goal, what they're training for). Null profile means they haven't set up Fuel.";
