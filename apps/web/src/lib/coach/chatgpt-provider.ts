import "server-only";

import type { TextBlockParam, ToolUseBlock } from "@anthropic-ai/sdk/resources/messages";
import { getUserSettings, type ChatMessageInsert } from "@/lib/db";
import { getDailySource } from "@/lib/db/daily-source";
import { buildAnthropicConversation } from "./conversation";
import { apiObject, ChatGptRequestError, streamChatGptResponse } from "./chatgpt-client";
import { resolveDistanceUnit } from "./distance-unit";
import { MAX_TOOL_ITERATIONS, synthesizePreamble, type Usage } from "./loop";
import { buildSystemPrompt } from "./prompts";
import type { CoachProviderTurnInput, CoachProviderTurnResult } from "./provider-runner";
import { COACH_TOOL_REGISTRY, COACH_WRITE_TOOL_NAMES, hasGarminWorkoutTools, type CoachToolEntry } from "./tool-registry";
import { selectCoachTools } from "./tool-selection";
import { executeToolResult, newToolTurnState } from "./tools";
import { photosForTurn } from "./tool-turn-state";


const toolNamespace = "whoop";
// Every tool the registry knows, for replaying earlier turns' tool calls.
const toolNames: ReadonlySet<string> = new Set(COACH_TOOL_REGISTRY.map((tool) => tool.name));

// Chosen per request from the registry selection (the user's connections decide
// which tools exist), then presented in the Responses API's function format.
function buildResponsesTools(tools: readonly CoachToolEntry[]) {
  return [{
    type: "namespace",
    name: toolNamespace,
    description: "The user's health data and coaching tools in Whoop Dashboard.",
    tools: tools.map((tool) => ({
      type: "function",
      name: tool.name,
      description: tool.description,
      parameters: tool.input_schema,
      // Some Coach tools have optional fields. Our existing dispatcher validates
      // their inputs and enforces the same user scope for every provider.
      strict: false,
    })),
  }];
}

type InputItem = Record<string, unknown>;

// The Responses API takes `instructions` as one string. Coach's system prompt
// is built as Anthropic text blocks (for prompt caching); sending that array
// made every ChatGPT request fail with a 400 `invalid_type` on `instructions`.
export function responsesInstructions(blocks: readonly TextBlockParam[]): string {
  return blocks.map((block) => block.text.trim()).filter(Boolean).join("\n\n");
}

function textOutput(content: unknown): string {
  return typeof content === "string" ? content : JSON.stringify(content ?? "");
}

function buildResponsesInput(input: CoachProviderTurnInput): InputItem[] {
  const conversation = buildAnthropicConversation(input.conversation, input.turn);
  const items: InputItem[] = [];
  const calls = new Set<string>();
  for (const message of conversation) {
    if (typeof message.content === "string") {
      items.push({ role: message.role, content: message.content });
      continue;
    }
    let content: InputItem[] = [];
    const flushContent = () => {
      if (content.length > 0) {
        // Saved assistant replies use the Responses API's text message form.
        const messageContent = message.role === "assistant"
          ? content.map((block) => block.text).join("")
          : content;
        items.push({ role: message.role, content: messageContent });
      }
      content = [];
    };
    for (const block of message.content) {
      if (block.type === "text" && block.text) {
        content.push({ type: "input_text", text: block.text });
      } else if (block.type === "image" && message.role === "user" && block.source.type === "base64") {
        content.push({
          type: "input_image",
          image_url: `data:${block.source.media_type};base64,${block.source.data}`,
          detail: "auto",
        });
      } else if (block.type === "tool_use" && toolNames.has(block.name)) {
        flushContent();
        calls.add(block.id);
        items.push({
          type: "function_call", call_id: block.id, name: block.name,
          namespace: toolNamespace, arguments: JSON.stringify(block.input),
        });
      } else if (block.type === "tool_result" && calls.delete(block.tool_use_id)) {
        flushContent();
        items.push({ type: "function_call_output", call_id: block.tool_use_id, output: textOutput(block.content) });
      }
    }
    flushContent();
  }
  return items;
}

function responseText(output: InputItem[]): string {
  return output.flatMap((item) => {
    if (item.type !== "message" || !Array.isArray(item.content)) return [];
    return item.content.map((block) => {
      const { type, text, refusal } = apiObject(block);
      if (type === "output_text" && typeof text === "string") return text;
      return type === "refusal" && typeof refusal === "string" ? refusal : "";
    });
  }).join("");
}

function invalidResponse(message: string): ChatGptRequestError {
  return new ChatGptRequestError("unavailable", { stage: "response", message });
}

function responseToolUses(output: InputItem[], usedIds: Set<unknown>, allowed: ReadonlySet<string>): ToolUseBlock[] {
  const calls = output.filter((item) => item.type === "function_call");
  if (calls.length > allowed.size) throw invalidResponse("more tool calls than tools offered");
  return calls.map(({ call_id, name, namespace, arguments: args, status }) => {
    if (
      typeof call_id !== "string" || !call_id || usedIds.has(call_id) ||
      (namespace != null && namespace !== toolNamespace) || (status != null && status !== "completed") ||
      typeof name !== "string" || !allowed.has(name) || typeof args !== "string"
    ) {
      throw invalidResponse("tool call was not one Coach offered");
    }
    let input: unknown;
    try {
      input = JSON.parse(args);
    } catch {
      throw invalidResponse("tool call arguments were not JSON");
    }
    if (!input || typeof input !== "object" || Array.isArray(input)) throw invalidResponse("tool call arguments were not an object");
    usedIds.add(call_id);
    return { type: "tool_use", id: call_id, name, input, caller: { type: "direct" } };
  });
}

function addUsage(usage: Usage, counts: InputItem) {
  const inputTokens = typeof counts.input_tokens === "number" ? counts.input_tokens : 0;
  const outputTokens = typeof counts.output_tokens === "number" ? counts.output_tokens : 0;
  const cached = apiObject(counts.input_tokens_details).cached_tokens;
  const cachedTokens = typeof cached === "number" ? Math.min(cached, inputTokens) : 0;
  usage.calls += 1;
  usage.input_tokens_total += inputTokens - cachedTokens;
  usage.output_tokens_total += outputTokens;
  usage.cache_read_input_tokens_total += cachedTokens;
  if (inputTokens > 0) usage.context_tokens = inputTokens;
}

export async function runChatGptProviderTurn(input: CoachProviderTurnInput): Promise<CoachProviderTurnResult> {
  const { userId, threadId, selection, turn, toolDetails, usage, detailState, options } = input;
  options.signal?.throwIfAborted();
  const startedAt = Date.now();
  const turnState = newToolTurnState();
  turnState.photos = photosForTurn(input.conversation, turn);
  const settings = getUserSettings(userId);
  const selected = selectCoachTools(userId);
  const responsesTools = buildResponsesTools(selected);
  const allowedNames: ReadonlySet<string> = new Set(selected.map((tool) => tool.name));
  const instructions = responsesInstructions(buildSystemPrompt(
    new Date(), settings?.coach_goals ?? null, settings?.system_prompt ?? null,
    resolveDistanceUnit(settings?.distance_unit), settings?.tz ?? null, getDailySource(userId),
    hasGarminWorkoutTools(selected),
  ));
  const conversation = buildResponsesInput(input);
  const usedIds = new Set(conversation.filter((item) => item.type === "function_call").map((item) => item.call_id));
  const messages = input.accumulator ?? [];
  messages.push({
    role: "user",
    content: turn.displayText,
    blocks: turn.displayText ? [{ type: "text", text: turn.displayText }] : [],
    attachments: turn.images,
  });

  let iterations = 0;
  for (;;) {
    const assistant: ChatMessageInsert = { role: "assistant", content: "", blocks: [] };
    messages.push(assistant);
    const onText = (text: string) => {
      detailState.first_text_ms ??= Date.now() - startedAt;
      assistant.content += text;
      options.onTextDelta?.(text);
    };
    const response = await streamChatGptResponse(userId, {
      model: selection.model,
      input: conversation,
      instructions,
      tools: responsesTools,
    }, onText, options.signal);
    options.signal?.throwIfAborted();
    addUsage(usage, response.usage);

    const text = responseText(response.output) || assistant.content;
    if (!assistant.content && text) onText(text);
    assistant.content = text.trim();
    const toolUses = responseToolUses(response.output, usedIds, allowedNames);
    assistant.blocks = [...(assistant.content ? [{ type: "text", text: assistant.content }] : []), ...toolUses];
    if (toolUses.length === 0) {
      if (!assistant.content) throw invalidResponse("completed response had no text and no tool calls");
      return { reply: assistant.content, iterations, messages };
    }
    if (iterations >= MAX_TOOL_ITERATIONS) throw new Error(`Tool-use iteration limit exceeded (${MAX_TOOL_ITERATIONS})`);
    iterations += 1;
    detailState.iterations = iterations;
    if (!assistant.content) options.onTextDelta?.(`${synthesizePreamble(toolUses)}\n\n`);

    // Replay the exact response items within this turn, including any opaque
    // reasoning state. Only Coach's portable text and tool blocks reach SQLite.
    conversation.push(...response.output);
    const opts = { userId, turnState, signal: options.signal, progress: options };
    const serial = toolUses.filter((tool) => COACH_WRITE_TOOL_NAMES.has(tool.name));
    const results = new Map<string, Awaited<ReturnType<typeof executeToolResult>>>();
    const execute = async (tool: ToolUseBlock) => {
      options.signal?.throwIfAborted();
      results.set(tool.id, await executeToolResult(threadId, tool, toolDetails, opts));
    };
    // Writes finish before reads, so a later query sees the refreshed rows or plan.
    for (const tool of serial) await execute(tool);
    await Promise.all(toolUses.filter((tool) => !results.has(tool.id)).map(execute));
    options.signal?.throwIfAborted();
    const ordered = toolUses.map((tool) => results.get(tool.id)!);
    messages.push({ role: "user", content: "[tool_result]", blocks: ordered });
    conversation.push(...ordered.map((result) => ({
      type: "function_call_output", call_id: result.tool_use_id, output: textOutput(result.content),
    })));
  }
}
