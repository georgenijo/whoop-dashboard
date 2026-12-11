import { describe, expect, it } from "vitest";
import {
  SAMPLE_COUNT,
  SILENCE,
  appendLevel,
  appendWords,
  commitDictation,
  elapsedLabel,
  meterLevel,
  rmsDecibels,
} from "./dictation-rules";

describe("the waveform", () => {
  it("reads loudness above a -60 dB floor on a square-root curve", () => {
    expect(meterLevel(null)).toBe(0);
    expect(meterLevel(-80)).toBe(0);
    expect(meterLevel(-60)).toBe(0);
    expect(meterLevel(0)).toBe(1);
    expect(meterLevel(-20)).toBeCloseTo(Math.sqrt((0.1 - 0.001) / 0.999), 6);
    // Quiet speech still moves the bars.
    expect(meterLevel(-40)).toBeGreaterThan(0.09);
  });

  it("measures a window of samples in dBFS, silence as nothing", () => {
    expect(rmsDecibels([])).toBeNull();
    expect(rmsDecibels([0, 0, 0])).toBeNull();
    expect(rmsDecibels([1, -1, 1, -1])).toBeCloseTo(0, 6);
    expect(rmsDecibels([0.1, -0.1])).toBeCloseTo(-20, 6);
  });

  it("keeps the newest samples, the oldest falling off the front", () => {
    const once = appendLevel(SILENCE, 0.5);
    expect(once).toHaveLength(SAMPLE_COUNT);
    expect(once.at(-1)).toBe(0.5);
    const twice = appendLevel(once, 0.8);
    expect(twice.slice(-2)).toEqual([0.5, 0.8]);
    expect(appendLevel([0.3], 0.4)).toHaveLength(SAMPLE_COUNT);
  });

  it("counts minutes and seconds", () => {
    expect(elapsedLabel(0)).toBe("0:00");
    expect(elapsedLabel(9)).toBe("0:09");
    expect(elapsedLabel(75)).toBe("1:15");
    expect(elapsedLabel(-3)).toBe("0:00");
  });
});

describe("where the words go", () => {
  const captured = { text: "How did I sleep?", revision: 2 };

  it("follows the draft, with a space where the language spaces its words", () => {
    expect(commitDictation({ transcript: "  and my HRV ", captured, current: captured, lang: "en-US" }))
      .toEqual({ kind: "commit", text: "How did I sleep? and my HRV" });
    expect(appendWords("bonjour", "Salut,", "fr-FR")).toBe("Salut, bonjour");
    expect(appendWords("今日", "睡眠は", "ja-JP")).toBe("睡眠は今日");
    expect(appendWords("words", "", "en-US")).toBe("words");
    expect(appendWords("words", "draft ", "en-US")).toBe("draft words");
    expect(appendWords("words", "list -", "en-US")).toBe("list -words");
  });

  it("drops the words when the draft changed while listening, and says nothing heard", () => {
    expect(commitDictation({ transcript: "hi", captured, current: { ...captured, revision: 3 }, lang: "en" }))
      .toEqual({ kind: "stale" });
    expect(commitDictation({ transcript: "hi", captured, current: { text: "Other", revision: 2 }, lang: "en" }))
      .toEqual({ kind: "stale" });
    expect(commitDictation({ transcript: "   ", captured, current: captured, lang: "en" })).toEqual({ kind: "empty" });
  });
});
