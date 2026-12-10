// The meals a food entry belongs to. Pure, so the Coach tool schemas can use
// it without the database module.
export const MEALS = ["breakfast", "lunch", "dinner", "snack"] as const;
export type Meal = (typeof MEALS)[number];
