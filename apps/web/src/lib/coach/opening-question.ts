/**
 * A question asked by a button elsewhere ("Review with Coach" on Today), for
 * the Coach page to send as it opens, once, as the app does
 * (`ChatOpeningSend`). It is handed over in memory, which a client-side
 * navigation keeps, and never in the address: a link that made Coach ask
 * something would let any page spend the reader's model on a question of its
 * own. A full reload drops it, so nothing is asked twice.
 */

type Offered = { text: string; at: number };

/** Long enough for Coach to load; short enough that an abandoned offer never surfaces later. */
export const OPENING_QUESTION_PATIENCE_MS = 15_000;

let offered: Offered | null = null;

export function offerOpeningQuestion(text: string, now: number = Date.now()): void {
  const trimmed = text.trim();
  offered = trimmed ? { text: trimmed, at: now } : null;
}

/** The question waiting for Coach, taken so it is asked once; null when none is fresh. */
export function takeOpeningQuestion(now: number = Date.now()): string | null {
  const current = offered;
  offered = null;
  if (!current || now - current.at > OPENING_QUESTION_PATIENCE_MS) return null;
  return current.text;
}
