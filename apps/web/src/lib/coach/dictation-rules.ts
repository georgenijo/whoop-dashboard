/**
 * Voice input's rules, as the app has them (`DictationRules` in
 * apps/ios/Sources/Dictation): how long a clip runs, how the waveform reads
 * the microphone, and where the words go in the draft.
 */

/** A clip is at most five minutes; dictation stops itself there. */
export const RECORDING_LIMIT_MS = 5 * 60 * 1000;
/** Samples the waveform keeps, newest last. */
export const SAMPLE_COUNT = 64;
export const METERING_INTERVAL_MS = 80;
const NOISE_FLOOR_DB = -60;

export const SILENCE: readonly number[] = Array.from({ length: SAMPLE_COUNT }, () => 0);

/**
 * A meter reading in dBFS as 0...1: amplitude above a -60 dB floor, on a
 * square-root curve so quiet speech still moves the bars.
 */
export function meterLevel(decibels: number | null): number {
  if (decibels === null || !Number.isFinite(decibels)) return 0;
  if (decibels <= NOISE_FLOOR_DB) return 0;
  if (decibels >= 0) return 1;
  const floor = 10 ** (NOISE_FLOOR_DB / 20);
  const amplitude = 10 ** (decibels / 20);
  return Math.min(1, Math.max(0, Math.sqrt((amplitude - floor) / (1 - floor))));
}

/** The loudness of one window of samples (-1...1), in dBFS. */
export function rmsDecibels(samples: ArrayLike<number>): number | null {
  if (samples.length === 0) return null;
  let sum = 0;
  for (let index = 0; index < samples.length; index += 1) sum += samples[index] * samples[index];
  const rms = Math.sqrt(sum / samples.length);
  return rms > 0 ? 20 * Math.log10(rms) : null;
}

/** The ring buffer after one more sample: the oldest falls off the front. */
export function appendLevel(levels: readonly number[], level: number): number[] {
  const next = levels.length === SAMPLE_COUNT ? levels.slice(1) : SILENCE.slice(1);
  next.push(level);
  return next;
}

export function elapsedLabel(seconds: number): string {
  const clamped = Math.max(0, Math.floor(seconds));
  return `${Math.floor(clamped / 60)}:${String(clamped % 60).padStart(2, "0")}`;
}

/** The draft as dictation found it. `revision` counts edits, so a draft typed away and back still counts as changed. */
export type DraftSnapshot = { text: string; revision: number };

export type DictationCommit =
  | { kind: "commit"; text: string }
  /** The draft changed while recording; the words are dropped rather than written over what was typed. */
  | { kind: "stale" }
  | { kind: "empty" };

/** Languages written without spaces between words. */
const UNSPACED = new Set(["ja", "zh", "th", "lo", "km", "my"]);

/**
 * Where a transcript goes: after the draft, with a space between them when the
 * language spaces its words and the draft does not end in one.
 */
export function commitDictation({
  transcript,
  captured,
  current,
  lang,
}: {
  transcript: string;
  captured: DraftSnapshot;
  current: DraftSnapshot;
  lang: string;
}): DictationCommit {
  if (current.text !== captured.text || current.revision !== captured.revision) return { kind: "stale" };
  const words = transcript.trim();
  if (!words) return { kind: "empty" };
  return { kind: "commit", text: appendWords(words, captured.text, lang) };
}

export function appendWords(words: string, draft: string, lang: string): string {
  const last = draft.at(-1);
  if (last === undefined) return words;
  const spaced = !UNSPACED.has(lang.toLowerCase().split("-")[0]);
  if (!spaced || /\s/.test(last) || !/[\p{L}\p{N}.!?,:;)\]}'"]/u.test(last)) return draft + words;
  return `${draft} ${words}`;
}
