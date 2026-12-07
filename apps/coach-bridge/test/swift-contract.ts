import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
export const CHAT_MODELS_SWIFT = join(here, "../../ios/Sources/ChatModels.swift");

export function swiftSourceAvailable(): boolean {
  return existsSync(CHAT_MODELS_SWIFT);
}

export interface SwiftField {
  property: string;
  key: string;
  optional: boolean;
}

/**
 * Reads a top-level Decodable struct from ChatModels.swift and returns its
 * stored properties with the JSON key each one decodes from (via CodingKeys)
 * and whether the property type is optional. Nested structs are skipped.
 */
export function swiftStructFields(structName: string): SwiftField[] {
  const source = readFileSync(CHAT_MODELS_SWIFT, "utf8");
  const lines = source.split("\n");
  const startIndex = lines.findIndex((line) => new RegExp(`^struct ${structName}\\b`).test(line));
  if (startIndex < 0) throw new Error(`struct ${structName} not found in ChatModels.swift`);
  let endIndex = startIndex + 1;
  while (endIndex < lines.length && lines[endIndex] !== "}") endIndex++;
  const body = lines.slice(startIndex + 1, endIndex);

  const rawKeys = new Map<string, string>();
  for (const line of body) {
    const mapped = /^\s+case (\w+) = "([^"]+)"/.exec(line);
    if (mapped) rawKeys.set(mapped[1], mapped[2]);
  }
  // Only CodingKeys cases that are declared "case a, b = "x"" on one line are handled;
  // the structs checked here use that style.
  for (const line of body) {
    const mapped = /^\s+case ([\w, ]+), (\w+) = "([^"]+)"/.exec(line);
    if (mapped) rawKeys.set(mapped[2], mapped[3]);
  }

  const fields: SwiftField[] = [];
  for (const line of body) {
    const property = /^ {4}let (\w+): ([^=\n{]+?)\s*$/.exec(line);
    if (!property) continue;
    fields.push({
      property: property[1],
      key: rawKeys.get(property[1]) ?? property[1],
      optional: property[2].trim().endsWith("?"),
    });
  }
  if (fields.length === 0) throw new Error(`no stored properties parsed for ${structName}`);
  return fields;
}

/** Keys the Swift decoder requires (non-optional) for `structName`. */
export function requiredSwiftKeys(structName: string): string[] {
  return swiftStructFields(structName)
    .filter((field) => !field.optional)
    .map((field) => field.key);
}
