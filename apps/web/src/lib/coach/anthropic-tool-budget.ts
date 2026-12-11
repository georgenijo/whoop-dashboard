import type { Tool } from "@anthropic-ai/sdk/resources/messages";

// Anthropic's documented limits on strict tool schemas, combined across every
// strict tool in one request (platform.claude.com, structured outputs). Tools
// sent without `strict` do not count. A further internal "Schema is too complex
// for compilation" limit exists and cannot be predicted from these numbers.
export const ANTHROPIC_STRICT_LIMITS = {
  tools: 20,
  optional: 24,
  union: 16,
} as const;

export type AnthropicStrictBudget = {
  /** Strict tools in the request. */
  tools: number;
  /** Properties not listed in their object's `required`, at every nesting level. */
  optional: number;
  /** Schemas using `anyOf` or a type array such as ["string", "null"]. */
  union: number;
};

type SchemaNode = Record<string, unknown>;

function isNode(value: unknown): value is SchemaNode {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function countSchema(node: unknown, acc: { optional: number; union: number }): void {
  if (!isNode(node)) return;
  if (Array.isArray(node.anyOf) || Array.isArray(node.type)) acc.union += 1;
  if (isNode(node.properties)) {
    const required = new Set(Array.isArray(node.required) ? (node.required as unknown[]) : []);
    for (const [key, child] of Object.entries(node.properties)) {
      if (!required.has(key)) acc.optional += 1;
      countSchema(child, acc);
    }
  }
  countSchema(node.items, acc);
  for (const key of ["anyOf", "oneOf", "allOf"] as const) {
    const branches = node[key];
    if (Array.isArray(branches)) for (const branch of branches) countSchema(branch, acc);
  }
}

/** What the given tools would cost if all of them were sent with `strict: true`. */
export function anthropicStrictBudget(
  tools: readonly { input_schema: unknown }[],
): AnthropicStrictBudget {
  const acc = { optional: 0, union: 0 };
  for (const tool of tools) countSchema(tool.input_schema, acc);
  return { tools: tools.length, ...acc };
}

export function exceedsAnthropicStrictLimits(budget: AnthropicStrictBudget): boolean {
  return (
    budget.tools > ANTHROPIC_STRICT_LIMITS.tools ||
    budget.optional > ANTHROPIC_STRICT_LIMITS.optional ||
    budget.union > ANTHROPIC_STRICT_LIMITS.union
  );
}

type BudgetedTool = {
  name: string;
  description: string;
  input_schema: Tool["input_schema"];
  anthropicStrict: boolean;
  cache_control?: Tool["cache_control"];
};

export type AnthropicToolRequest = {
  tools: Tool[];
  /** Strict-eligible tools sent non-strict because the strict set was over budget. */
  demoted: string[];
  budget: AnthropicStrictBudget;
};

/**
 * The Anthropic `tools` parameter for a selection. A tool is strict only when
 * the model supports strict tools, the registry entry asks for it, and the
 * strict set as a whole fits Anthropic's limits. When it does not fit, strict
 * tools are demoted to non-strict, last in registry order first, until it does:
 * the request never carries an over-limit strict set.
 */
export function buildAnthropicTools(
  selection: readonly BudgetedTool[],
  options: { strictSupported: boolean; allNonStrict?: boolean },
): AnthropicToolRequest {
  const strict = new Set<string>();
  if (options.strictSupported && !options.allNonStrict) {
    for (const tool of selection) if (tool.anthropicStrict) strict.add(tool.name);
  }
  const demoted: string[] = [];
  const strictTools = () => selection.filter((tool) => strict.has(tool.name));
  while (strict.size > 0 && exceedsAnthropicStrictLimits(anthropicStrictBudget(strictTools()))) {
    const last = strictTools().at(-1)!;
    strict.delete(last.name);
    demoted.push(last.name);
  }
  const tools = selection.map((tool): Tool => {
    const out: Tool = {
      name: tool.name,
      description: tool.description,
      input_schema: tool.input_schema,
    };
    if (strict.has(tool.name)) out.strict = true;
    if (tool.cache_control) out.cache_control = tool.cache_control;
    return out;
  });
  return { tools, demoted, budget: anthropicStrictBudget(strictTools()) };
}

/**
 * True for the 400 Anthropic returns when strict tool schemas exceed its
 * limits or fail grammar compilation. Deliberately narrow: other 400s are real
 * request errors and must not be retried.
 */
export function isStrictSchemaComplexityError(message: string): boolean {
  return (
    /too many optional parameters/i.test(message) ||
    /parameters with union types/i.test(message) ||
    /too many union types/i.test(message) ||
    /too many strict tools/i.test(message) ||
    (/strict tools/i.test(message) && /\blimit\b/i.test(message)) ||
    /schema is too complex for compilation/i.test(message) ||
    /grammar compilation/i.test(message) ||
    /compiled grammar is too large/i.test(message)
  );
}
