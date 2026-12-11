"use client";

import { Check, LoaderCircle, X } from "lucide-react";
import { useEffect, useRef } from "react";
import { elapsedLabel } from "@/lib/coach/dictation-rules";
import type { DictationPhase } from "./useDictation";

/** Bars across the waveform's width: the newest on the right, the oldest clipped away on the left. */
const BAR_MAX = 28;
const BAR_MIN = 2;

/**
 * What the composer's row turns into while dictating, as in the app: Cancel,
 * the live waveform, the elapsed time, and the check that puts the words in.
 */
export default function DictationRow({
  phase,
  levels,
  elapsedSeconds,
  onCancel,
  onConfirm,
}: {
  phase: DictationPhase;
  levels: readonly number[];
  elapsedSeconds: number;
  onCancel: () => void;
  onConfirm: () => void;
}) {
  const cancelRef = useRef<HTMLButtonElement>(null);
  const confirmRef = useRef<HTMLButtonElement>(null);
  const busy = phase === "preparing" || phase === "transcribing";

  // The microphone that opened this row is gone: focus Cancel while it gets
  // ready, then the check once it listens, so Enter puts the words in.
  useEffect(() => {
    if (phase === "preparing") cancelRef.current?.focus();
    if (phase === "recording") confirmRef.current?.focus();
  }, [phase]);

  return (
    <div className="coach-dictation" role="group" aria-label="Dictation">
      <button
        ref={cancelRef}
        type="button"
        className="coach-dictation-cancel"
        aria-label="Cancel dictation"
        onClick={onCancel}
      >
        <X size={17} strokeWidth={2.2} aria-hidden />
      </button>
      <div className="coach-dictation-wave" aria-hidden>
        {levels.map((level, index) => (
          <span
            // A ring buffer of fixed length: the position is the identity.
            key={index}
            style={{ height: `${BAR_MIN + level * (BAR_MAX - BAR_MIN)}px`, opacity: 0.22 + 0.78 * level }}
          />
        ))}
      </div>
      <span className="coach-dictation-elapsed">{elapsedLabel(elapsedSeconds)}</span>
      <button
        ref={confirmRef}
        type="button"
        className="coach-send coach-dictation-confirm"
        aria-label={busy ? (phase === "preparing" ? "Getting dictation ready" : "Transcribing") : "Insert dictation"}
        disabled={phase !== "recording"}
        onClick={onConfirm}
      >
        {busy ? (
          <LoaderCircle className="coach-dictation-spinner" size={17} strokeWidth={2.4} aria-hidden />
        ) : (
          <Check size={17} strokeWidth={2.6} aria-hidden />
        )}
      </button>
    </div>
  );
}
