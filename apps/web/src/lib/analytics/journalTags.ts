/**
 * Parse a journal `tags` cell. The optional, externally populated `journal`
 * table stores tags either as a JSON array (`["run","outdoor"]`) or as a
 * comma-separated string (`run, outdoor`). Returns trimmed, non-empty tags in
 * their original order and case; callers decide on case-folding.
 */
export function parseJournalTags(tags: string | null | undefined): string[] {
  if (typeof tags !== "string" || !tags) return [];
  const trimmed = tags.trim();
  if (trimmed.startsWith("[")) {
    try {
      const arr = JSON.parse(trimmed);
      if (Array.isArray(arr)) return arr.map(String).map((t) => t.trim()).filter(Boolean);
    } catch {
      // fall through to comma split
    }
  }
  return trimmed.split(",").map((t) => t.trim()).filter(Boolean);
}
