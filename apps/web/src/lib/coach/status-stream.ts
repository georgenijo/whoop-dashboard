/**
 * Splits a turn's streamed text into status lines and answer.
 *
 * What a model says before it calls a tool ("Pulling this week's recovery
 * first.") is a status note, not the start of the answer, but nothing says so
 * until the tool starts. So each segment of text (everything since the last
 * tool started) is held and sent as `status`, the whole segment so far, which
 * the clients show as one transient 13 pt line. The segment becomes answer
 * text (`text`, sent once in full and then passed straight through) as soon as
 * it is clearly an answer:
 *
 * - it starts a second line or paragraph, a list, a heading, a table, a
 *   quote or a code block, or
 * - it runs past `STATUS_MAX_CHARS`, longer than any status line, or
 * - the turn ends without another tool (`finish`).
 *
 * A tool starting (`toolStarted`) ends the segment: whatever was held stays a
 * note (the work-log collector already records it), and the clients fold it
 * into the work log. A segment already promoted to answer is folded the old
 * way by the clients when a tool follows.
 *
 * Old clients ignore the `status` event, so they show "Thinking…" until the
 * tool starts or the answer arrives, and the stored work log is unchanged.
 */
export const STATUS_MAX_CHARS = 200;

const ANSWER_START = /^(#{1,6}\s|[-*+]\s|\d+[.)]\s|\||>|```)/;

export type StatusStreamSink = {
  text: (text: string) => void;
  status: (text: string) => void;
};

export function isAnswerText(held: string): boolean {
  const text = held.replace(/^\s+/, "");
  if (!text) return false;
  if (ANSWER_START.test(text)) return true;
  if (text.length > STATUS_MAX_CHARS) return true;
  // A second line with words on it. A trailing break alone is how a status
  // note ends ("Checking your runs.\n\n").
  return /\n\s*\S/.test(text);
}

export class CoachStatusStream {
  private held = "";
  private answering = false;
  private lastStatus = "";

  constructor(private readonly sink: StatusStreamSink) {}

  push(delta: string): void {
    if (!delta) return;
    if (this.answering) {
      this.sink.text(delta);
      return;
    }
    this.held += delta;
    if (isAnswerText(this.held)) {
      this.answering = true;
      const text = this.held;
      this.held = "";
      this.lastStatus = "";
      this.sink.text(text);
      return;
    }
    const status = this.held.trim();
    if (status && status !== this.lastStatus) {
      this.lastStatus = status;
      this.sink.status(status);
    }
  }

  /** A tool started: the held text was a status note. */
  toolStarted(): void {
    this.held = "";
    this.answering = false;
    this.lastStatus = "";
  }

  /** The turn ended: a short answer that never looked like one is still the answer. */
  finish(): void {
    if (this.held && !this.answering) {
      const text = this.held;
      this.held = "";
      this.answering = true;
      if (text.trim()) this.sink.text(text);
    }
  }
}
