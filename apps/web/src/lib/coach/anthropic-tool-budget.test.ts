import { describe, expect, it } from "vitest";
import type { Tool } from "@anthropic-ai/sdk/resources/messages";
import {
  ANTHROPIC_STRICT_LIMITS,
  anthropicStrictBudget,
  buildAnthropicTools,
  exceedsAnthropicStrictLimits,
  isStrictSchemaComplexityError,
} from "./anthropic-tool-budget";
import { COACH_TOOL_REGISTRY, type CoachToolEntry } from "./tool-registry";

const schema = (value: object) => ({ input_schema: value });

describe("anthropicStrictBudget counter", () => {
  it("counts nothing for a fully required flat object", () => {
    expect(anthropicStrictBudget([schema({
      type: "object",
      properties: { a: { type: "string" }, b: { type: "string" } },
      required: ["a", "b"],
    })])).toEqual({ tools: 1, optional: 0, union: 0 });
  });

  it("counts properties missing from required, including when required is absent", () => {
    expect(anthropicStrictBudget([
      schema({ type: "object", properties: { a: {}, b: {}, c: {} }, required: ["a"] }),
      schema({ type: "object", properties: { d: {} } }),
    ])).toEqual({ tools: 2, optional: 3, union: 0 });
  });

  it("counts optional properties at every nesting level, through objects and array items", () => {
    const budget = anthropicStrictBudget([schema({
      type: "object",
      properties: {
        list: {
          type: "array",
          items: {
            type: "object",
            properties: {
              id: { type: "string" },
              inner: { type: "object", properties: { x: {}, y: {} }, required: ["x"] },
            },
            required: ["id"],
          },
        },
      },
      required: ["list"],
    })]);
    expect(budget.optional).toBe(2); // inner (optional) and inner.y
  });

  it("counts anyOf schemas and type arrays as unions, wherever they sit", () => {
    const budget = anthropicStrictBudget([schema({
      type: "object",
      properties: {
        a: { anyOf: [{ type: "string" }, { type: "null" }] },
        b: { type: ["string", "null"] },
        c: { type: "array", items: { anyOf: [{ type: "string" }, { type: "number" }] } },
        d: { type: "string" },
      },
      required: ["a", "b", "c", "d"],
    })]);
    expect(budget).toEqual({ tools: 1, optional: 0, union: 3 });
  });

  it("looks for optional properties inside anyOf branches", () => {
    const budget = anthropicStrictBudget([schema({
      type: "object",
      properties: {
        a: {
          anyOf: [
            { type: "object", properties: { p: {}, q: {} }, required: ["p"] },
            { type: "null" },
          ],
        },
      },
      required: ["a"],
    })]);
    expect(budget).toEqual({ tools: 1, optional: 1, union: 1 });
  });

  it("flags a budget over any single limit", () => {
    const ok = { tools: 20, optional: 24, union: 16 };
    expect(exceedsAnthropicStrictLimits(ok)).toBe(false);
    expect(exceedsAnthropicStrictLimits({ ...ok, tools: 21 })).toBe(true);
    expect(exceedsAnthropicStrictLimits({ ...ok, optional: 25 })).toBe(true);
    expect(exceedsAnthropicStrictLimits({ ...ok, union: 17 })).toBe(true);
  });
});

function strictRegistryTools(): CoachToolEntry[] {
  const entries: readonly CoachToolEntry[] = COACH_TOOL_REGISTRY;
  return entries.filter((tool) => tool.anthropicStrict);
}

describe("Anthropic strict budget of the full registry", () => {
  it("fits Anthropic's documented limits with every tool selected (a Garmin-connected user)", () => {
    const budget = anthropicStrictBudget(strictRegistryTools());
    const message =
      `The strict Anthropic tool set (${JSON.stringify(budget)}) exceeds Anthropic's limits ` +
      `${JSON.stringify(ANTHROPIC_STRICT_LIMITS)}. Mark the newest tool anthropicStrict: false in ` +
      "src/lib/coach/tool-registry.ts (its handler must validate its input), or simplify its schema. " +
      "Every Claude Coach call fails with a 400 otherwise.";
    expect(budget.tools, message).toBeLessThanOrEqual(ANTHROPIC_STRICT_LIMITS.tools);
    expect(budget.optional, message).toBeLessThanOrEqual(ANTHROPIC_STRICT_LIMITS.optional);
    expect(budget.union, message).toBeLessThanOrEqual(ANTHROPIC_STRICT_LIMITS.union);
  });

  it("spends 14 strict tools, 0 optional parameters and 3 union parameters today", () => {
    // save_workout_plan is non-strict: its nested phases and guidelines arrays
    // overflowed Anthropic's compiled-grammar limit while every count above fit.
    // Union: query_workouts' sport and group_by, query_steps' source.
    // The three Fuel tools add strict tools only: every field they take is required.
    expect(anthropicStrictBudget(strictRegistryTools())).toEqual({ tools: 14, optional: 0, union: 3 });
  });

  it("keeps the many-optional-field Garmin tools out of the strict set", () => {
    const strictNames = strictRegistryTools().map((tool) => tool.name);
    expect(strictNames).not.toContain("schedule_garmin_workouts");
    expect(strictNames).not.toContain("remove_scheduled_workout");
    expect(strictNames).not.toContain("save_workout_plan");
  });
});

function fakeEntry(name: string, optionalCount: number, strict = true): CoachToolEntry {
  const properties = Object.fromEntries(Array.from({ length: optionalCount }, (_, i) => [`p${i}`, { type: "string" }]));
  return {
    name,
    description: name,
    input_schema: { type: "object", properties, required: [] },
    kit: "health_data",
    access: "read",
    anthropicStrict: strict,
  };
}

describe("buildAnthropicTools runtime guard", () => {
  const strictOf = (tools: Tool[]) => tools.filter((tool) => tool.strict);

  it("sends the registry's strict choices unchanged when they fit", () => {
    const built = buildAnthropicTools(
      [fakeEntry("a", 2), fakeEntry("b", 2, false), fakeEntry("c", 0)],
      { strictSupported: true },
    );
    expect(built.tools.map((tool) => [tool.name, tool.strict === true])).toEqual([["a", true], ["b", false], ["c", true]]);
    expect(built.demoted).toEqual([]);
  });

  it("sends nothing strict to a model without strict tool support", () => {
    const built = buildAnthropicTools([fakeEntry("a", 1)], { strictSupported: false });
    expect(strictOf(built.tools)).toEqual([]);
    expect(built.tools[0]).not.toHaveProperty("strict");
  });

  it("demotes the last tools in registry order until the optional-parameter limit holds", () => {
    const built = buildAnthropicTools(
      [fakeEntry("a", 10), fakeEntry("b", 10), fakeEntry("c", 10), fakeEntry("d", 3)],
      { strictSupported: true },
    );
    expect(built.demoted).toEqual(["d", "c"]);
    expect(strictOf(built.tools).map((tool) => tool.name)).toEqual(["a", "b"]);
    expect(built.tools.map((tool) => tool.name)).toEqual(["a", "b", "c", "d"]);
    expect(exceedsAnthropicStrictLimits(built.budget)).toBe(false);
    expect(built.budget.optional).toBeLessThanOrEqual(ANTHROPIC_STRICT_LIMITS.optional);
  });

  it("enforces the strict tool count and the union limit too", () => {
    const many = Array.from({ length: 25 }, (_, i) => fakeEntry(`t${i}`, 0));
    const built = buildAnthropicTools(many, { strictSupported: true });
    expect(strictOf(built.tools)).toHaveLength(ANTHROPIC_STRICT_LIMITS.tools);
    expect(built.tools).toHaveLength(25);

    const unionTool = (name: string): CoachToolEntry => ({
      ...fakeEntry(name, 0),
      input_schema: {
        type: "object",
        properties: Object.fromEntries(Array.from({ length: 6 }, (_, i) => [`u${i}`, { anyOf: [{ type: "string" }, { type: "null" }] }])),
        required: Array.from({ length: 6 }, (_, i) => `u${i}`),
      },
    });
    const unions = buildAnthropicTools([unionTool("x"), unionTool("y"), unionTool("z")], { strictSupported: true });
    expect(strictOf(unions.tools).map((tool) => tool.name)).toEqual(["x", "y"]);
    expect(unions.budget.union).toBe(12);
  });

  it("never sends an over-limit strict set, even for an artificially huge registry", () => {
    const huge = Array.from({ length: 40 }, (_, i) => fakeEntry(`t${i}`, 5));
    const built = buildAnthropicTools(huge, { strictSupported: true });
    expect(exceedsAnthropicStrictLimits(anthropicStrictBudget(strictOf(built.tools)))).toBe(false);
    expect(built.demoted.length + strictOf(built.tools).length).toBe(40);
  });

  it("can send every tool non-strict, and keeps cache_control", () => {
    const withCache: CoachToolEntry = { ...fakeEntry("a", 0), cache_control: { type: "ephemeral", ttl: "1h" } };
    const built = buildAnthropicTools([withCache, fakeEntry("b", 0)], { strictSupported: true, allNonStrict: true });
    expect(strictOf(built.tools)).toEqual([]);
    expect(built.tools[0].cache_control).toEqual({ type: "ephemeral", ttl: "1h" });
  });

  it("sends the full registry within limits, with the 1h cache breakpoint on query_daily_snapshot", () => {
    const built = buildAnthropicTools(COACH_TOOL_REGISTRY, { strictSupported: true });
    expect(built.demoted).toEqual([]);
    expect(built.tools).toHaveLength(COACH_TOOL_REGISTRY.length);
    const cached = built.tools.filter((tool) => tool.cache_control).map((tool) => tool.name);
    expect(cached).toEqual(["query_daily_snapshot"]);
  });
});

describe("isStrictSchemaComplexityError", () => {
  it.each([
    "Schemas contains too many optional parameters (36) across all strict tools (limit: 24)",
    "Schemas contains too many parameters with union types (20) (limit: 16)",
    "Too many strict tools (21). The maximum number of strict tools is 20.",
    "Schema is too complex for compilation.",
    "Grammar compilation failed for the tool schemas",
    "The compiled grammar is too large, which would cause performance issues. Simplify your tool schemas or reduce the number of strict tools.",
  ])("matches %s", (message) => {
    expect(isStrictSchemaComplexityError(message)).toBe(true);
  });

  it.each([
    "messages.0.content: Input should be a valid list",
    "Your credit balance is too low to access the Anthropic API",
    "max_tokens: 99999 > 64000",
    "tools.3.input_schema: invalid JSON schema",
  ])("does not match %s", (message) => {
    expect(isStrictSchemaComplexityError(message)).toBe(false);
  });
});
