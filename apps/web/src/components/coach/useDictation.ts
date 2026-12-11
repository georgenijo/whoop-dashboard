"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import {
  METERING_INTERVAL_MS,
  RECORDING_LIMIT_MS,
  SILENCE,
  appendLevel,
  commitDictation,
  meterLevel,
  rmsDecibels,
  type DraftSnapshot,
} from "@/lib/coach/dictation-rules";

/**
 * Voice input for the composer, as the app has it (`DictationController`):
 * listen while the waveform moves, then put the words after the draft once
 * the check is pressed. idle -> preparing -> recording -> transcribing -> idle,
 * or error.
 *
 * Offered only where the browser transcribes on the device (the Web Speech
 * API's `processLocally`), as the app transcribes on the phone: what is said
 * never leaves the computer. A browser without on-device recognition shows no
 * microphone.
 */

export type DictationPhase = "idle" | "preparing" | "recording" | "transcribing" | "error";

export type DictationError = { message: string; retry: boolean };

type Availability = "available" | "downloadable" | "downloading" | "unavailable";

type RecognitionOptions = { langs: string[]; processLocally: boolean };

type RecognitionResultList = ArrayLike<{ isFinal: boolean; 0: { transcript: string } }>;

type Recognition = {
  lang: string;
  continuous: boolean;
  interimResults: boolean;
  processLocally: boolean;
  onstart: (() => void) | null;
  onresult: ((event: { resultIndex: number; results: RecognitionResultList }) => void) | null;
  onerror: ((event: { error: string }) => void) | null;
  onend: (() => void) | null;
  start: () => void;
  stop: () => void;
  abort: () => void;
};

type RecognitionConstructor = {
  new (): Recognition;
  prototype: object;
  available?: (options: RecognitionOptions) => Promise<Availability>;
  install?: (options: RecognitionOptions) => Promise<boolean>;
};

const MIC_DENIED = "Coach needs microphone access to dictate. Allow it in your browser’s site settings.";
const NO_LANGUAGE = "Dictation isn’t available in this language.";
const NOT_READY = "Dictation couldn’t get ready. Try again.";
const NO_RECORDING = "Couldn’t start recording.";
const STOPPED = "Recording stopped unexpectedly.";
const NOT_TRANSCRIBED = "Couldn’t transcribe that recording.";

/** How long to wait for the last words once the check is pressed. */
const FINISH_PATIENCE_MS = 10_000;
/** A session shorter than this that ends on its own is a failure, not the browser's time limit. */
const MIN_SESSION_MS = 1_000;

function recognitionConstructor(): RecognitionConstructor | null {
  if (typeof window === "undefined") return null;
  const scope = window as unknown as {
    SpeechRecognition?: RecognitionConstructor;
    webkitSpeechRecognition?: RecognitionConstructor;
  };
  const Constructor = scope.SpeechRecognition ?? scope.webkitSpeechRecognition ?? null;
  if (!Constructor || typeof Constructor.available !== "function" || typeof Constructor.install !== "function") return null;
  return "processLocally" in Constructor.prototype ? Constructor : null;
}

function dictationLanguage(): string {
  return (typeof navigator !== "undefined" && navigator.language) || "en-US";
}

/** Whether this browser can transcribe the reader's language on the device, now or after a download. */
export async function onDeviceDictation(lang: string = dictationLanguage()): Promise<Availability> {
  const Constructor = recognitionConstructor();
  if (!Constructor?.available) return "unavailable";
  try {
    return await Constructor.available({ langs: [lang], processLocally: true });
  } catch {
    return "unavailable";
  }
}

export function useDictation({
  read,
  write,
}: {
  /** The draft now. */
  read: () => string;
  /** Replace the draft with the words added. */
  write: (text: string) => void;
}) {
  const [available, setAvailable] = useState(false);
  const [phase, setPhase] = useState<DictationPhase>("idle");
  const [error, setError] = useState<DictationError | null>(null);
  const [levels, setLevels] = useState<readonly number[]>(SILENCE);
  const [elapsedSeconds, setElapsedSeconds] = useState(0);

  const readRef = useRef(read);
  const writeRef = useRef(write);
  useEffect(() => {
    readRef.current = read;
    writeRef.current = write;
  });

  const phaseRef = useRef<DictationPhase>("idle");
  const operationRef = useRef(0);
  const revisionRef = useRef(0);
  const capturedRef = useRef<DraftSnapshot | null>(null);
  const transcriptRef = useRef<string[]>([]);
  const recognitionRef = useRef<Recognition | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const audioRef = useRef<AudioContext | null>(null);
  const timersRef = useRef<number[]>([]);
  const finishTimerRef = useRef<number | null>(null);
  const langRef = useRef("en-US");

  const moveTo = useCallback((next: DictationPhase) => {
    phaseRef.current = next;
    setPhase(next);
  }, []);

  useEffect(() => {
    let active = true;
    void onDeviceDictation().then((status) => {
      if (active) setAvailable(status !== "unavailable");
    });
    return () => {
      active = false;
    };
  }, []);

  const tearDown = useCallback(() => {
    for (const timer of timersRef.current) window.clearInterval(timer);
    timersRef.current = [];
    if (finishTimerRef.current !== null) window.clearTimeout(finishTimerRef.current);
    finishTimerRef.current = null;
    const recognition = recognitionRef.current;
    recognitionRef.current = null;
    if (recognition) {
      recognition.onstart = recognition.onresult = recognition.onerror = recognition.onend = null;
      try { recognition.abort(); } catch { /* already ended */ }
    }
    streamRef.current?.getTracks().forEach((track) => track.stop());
    streamRef.current = null;
    void audioRef.current?.close().catch(() => {});
    audioRef.current = null;
  }, []);

  const fail = useCallback((message: string, retry: boolean) => {
    operationRef.current += 1;
    tearDown();
    setError({ message, retry });
    moveTo("error");
  }, [moveTo, tearDown]);

  /** The words, after the draft as it was when dictation began, unless it has changed since. */
  const finish = useCallback((token: number) => {
    if (token !== operationRef.current) return;
    operationRef.current += 1;
    tearDown();
    const captured = capturedRef.current;
    const transcript = transcriptRef.current.join(" ");
    moveTo("idle");
    if (!captured) return;
    const result = commitDictation({
      transcript,
      captured,
      current: { text: readRef.current(), revision: revisionRef.current },
      lang: langRef.current,
    });
    if (result.kind === "commit") writeRef.current(result.text);
  }, [moveTo, tearDown]);

  const confirm = useCallback(() => {
    if (phaseRef.current !== "recording") return;
    const token = operationRef.current;
    moveTo("transcribing");
    for (const timer of timersRef.current) window.clearInterval(timer);
    timersRef.current = [];
    const recognition = recognitionRef.current;
    if (!recognition) {
      finish(token);
      return;
    }
    finishTimerRef.current = window.setTimeout(() => finish(token), FINISH_PATIENCE_MS);
    try {
      recognition.stop();
    } catch {
      finish(token);
    }
  }, [finish, moveTo]);

  const meter = useCallback((stream: MediaStream) => {
    const Context = typeof window !== "undefined" ? window.AudioContext : undefined;
    if (!Context) return;
    try {
      const context = new Context();
      const analyser = context.createAnalyser();
      analyser.fftSize = 1024;
      context.createMediaStreamSource(stream).connect(analyser);
      audioRef.current = context;
      const samples = new Float32Array(analyser.fftSize);
      timersRef.current.push(window.setInterval(() => {
        analyser.getFloatTimeDomainData(samples);
        setLevels((previous) => appendLevel(previous, meterLevel(rmsDecibels(samples))));
      }, METERING_INTERVAL_MS));
    } catch {
      // No waveform; dictation still works.
    }
  }, []);

  /** Listening, in one recognition session after another: the browser may end a long one. */
  const listen = useCallback((token: number, Constructor: RecognitionConstructor) => {
    const session = () => {
      const recognition = new Constructor();
      recognition.lang = langRef.current;
      recognition.continuous = true;
      recognition.interimResults = false;
      recognition.processLocally = true;
      let startedAt = Date.now();
      recognition.onstart = () => {
        if (token !== operationRef.current) return;
        startedAt = Date.now();
        if (phaseRef.current !== "preparing") return;
        moveTo("recording");
        const began = Date.now();
        timersRef.current.push(window.setInterval(() => {
          const elapsed = Date.now() - began;
          setElapsedSeconds(Math.floor(elapsed / 1000));
          if (elapsed >= RECORDING_LIMIT_MS) confirm();
        }, 250));
      };
      recognition.onresult = (event) => {
        if (token !== operationRef.current) return;
        for (let index = event.resultIndex; index < event.results.length; index += 1) {
          const result = event.results[index];
          if (result.isFinal) transcriptRef.current.push(result[0].transcript.trim());
        }
      };
      recognition.onerror = (event) => {
        if (token !== operationRef.current) return;
        switch (event.error) {
          case "aborted":
          case "no-speech":
            return;
          case "not-allowed":
            fail(MIC_DENIED, false);
            return;
          case "language-not-supported":
            fail(NO_LANGUAGE, false);
            return;
          case "audio-capture":
            fail(NO_RECORDING, true);
            return;
          default:
            fail(phaseRef.current === "transcribing" ? NOT_TRANSCRIBED : phaseRef.current === "recording" ? STOPPED : NOT_READY, true);
        }
      };
      recognition.onend = () => {
        if (token !== operationRef.current) return;
        if (phaseRef.current === "transcribing") {
          finish(token);
        } else if (phaseRef.current === "recording" && Date.now() - startedAt >= MIN_SESSION_MS) {
          session();
        } else {
          fail(phaseRef.current === "recording" ? STOPPED : NOT_READY, true);
        }
      };
      recognitionRef.current = recognition;
      recognition.start();
    };
    session();
  }, [confirm, fail, finish, moveTo]);

  const start = useCallback(async () => {
    if (phaseRef.current !== "idle" && phaseRef.current !== "error") return;
    const Constructor = recognitionConstructor();
    if (!Constructor?.available || !Constructor.install) return;
    operationRef.current += 1;
    const token = operationRef.current;
    const lang = dictationLanguage();
    langRef.current = lang;
    capturedRef.current = { text: readRef.current(), revision: revisionRef.current };
    transcriptRef.current = [];
    setError(null);
    setLevels(SILENCE);
    setElapsedSeconds(0);
    moveTo("preparing");

    // The language's on-device model, fetched once by the browser if it hasn't it yet.
    try {
      const options = { langs: [lang], processLocally: true };
      const status = await Constructor.available(options);
      if (token !== operationRef.current) return;
      if (status === "unavailable") return fail(NO_LANGUAGE, false);
      if (status !== "available" && !(await Constructor.install(options))) return fail(NOT_READY, true);
    } catch {
      return fail(NOT_READY, true);
    }
    if (token !== operationRef.current) return;

    // The microphone, for the waveform; asking for it here asks once, before listening starts.
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      if (token !== operationRef.current) {
        stream.getTracks().forEach((track) => track.stop());
        return;
      }
      streamRef.current = stream;
      meter(stream);
    } catch (reason) {
      const denied = reason instanceof DOMException &&
        (reason.name === "NotAllowedError" || reason.name === "SecurityError");
      return fail(denied ? MIC_DENIED : NO_RECORDING, !denied);
    }

    try {
      listen(token, Constructor);
    } catch {
      fail(NO_RECORDING, true);
    }
  }, [fail, listen, meter, moveTo]);

  /** The cross: nothing reaches the draft. */
  const cancel = useCallback(() => {
    operationRef.current += 1;
    tearDown();
    moveTo("idle");
  }, [moveTo, tearDown]);

  const dismissError = useCallback(() => {
    if (phaseRef.current !== "error") return;
    setError(null);
    moveTo("idle");
  }, [moveTo]);

  /** The composer calls this on every edit to the draft. */
  const draftChanged = useCallback(() => {
    revisionRef.current += 1;
  }, []);

  // Leaving the page or the conversation drops whatever was being said.
  useEffect(() => () => {
    operationRef.current += 1;
    tearDown();
  }, [tearDown]);

  return {
    available,
    phase,
    /** The dictation row replaces the composer's own. */
    active: phase === "preparing" || phase === "recording" || phase === "transcribing",
    error,
    levels,
    elapsedSeconds,
    start: () => void start(),
    retry: () => void start(),
    confirm,
    cancel,
    dismissError,
    draftChanged,
  };
}
