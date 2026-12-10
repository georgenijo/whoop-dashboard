"use client";

import type {
  CoachToolActivity,
  CoachWorkLog,
} from "@/lib/coach/work-log-types";
import { readSentence, runningText, type ReadCall } from "@/lib/coach/read-summary";
import { useEffect, useRef } from "react";
import CoachToolCall, { formatWorkDuration } from "./CoachToolCall";
import { workPhaseLabel } from "./useChatSend";

/** How many finished calls show before the older ones fold into "N earlier calls". */
const VISIBLE_COMPLETED = 6;

function toCall(tool: CoachToolActivity): ReadCall {
  return {
    name: tool.name,
    rows: tool.rows,
    durationMs: tool.duration_ms,
    failed: tool.status === "error",
  };
}

/** "Worked for 12s", "Stopped after 4s": a finished turn's clock. */
function clockLabel(workLog: CoachWorkLog): string | null {
  if (workLog.duration_ms == null) return null;
  const formatted = formatWorkDuration(workLog.duration_ms) || "0s";
  return workLog.status === "complete" ? `Worked for ${formatted}` : `Stopped after ${formatted}`;
}

/**
 * The one ink2 sentence under the question. While the turn runs it names the
 * step in progress ("Reading sleep…", "Thinking…", "Analyzing results…") and
 * shimmers; there is no ticking clock. Once done it says what Coach read
 * ("Read 30 days of recovery, 7 nights of sleep and 2 workouts."), or, for a
 * turn that read nothing, how long it worked.
 */
function summaryLabel(workLog: CoachWorkLog, phase: string | null, status?: string): string {
  const running = [...workLog.tools].reverse().find((tool) => tool.state === "running");
  if (workLog.status === "running") {
    // What Coach says it is doing replaces the last line, one at a time.
    if (status) return status;
    return running ? runningText(running.name) : phase ?? "Thinking…";
  }
  const sentence = readSentence(workLog.tools.filter((tool) => tool.state === "complete").map(toCall));
  const stopped = workLog.status === "aborted" ? " Stopped." : workLog.status === "error" ? " Stopped with an error." : "";
  return sentence ? `${sentence}${stopped}` : clockLabel(workLog) ?? (stopped.trim() || "Done");
}

function partitionTools(tools: CoachToolActivity[]) {
  const completedIndexes = tools
    .map((tool, index) => ({ tool, index }))
    .filter(({ tool }) => tool.state === "complete")
    .map(({ index }) => index);
  const visibleCompleted = new Set(completedIndexes.slice(-VISIBLE_COMPLETED));
  return {
    previous: tools.filter(
      (tool, index) => tool.state === "complete" && !visibleCompleted.has(index),
    ),
    visible: tools.filter(
      (tool, index) => tool.state === "running" || visibleCompleted.has(index),
    ),
  };
}

export default function CoachWorkDisclosure({
  workLog,
  hasVisibleText = false,
  status,
}: {
  workLog: CoachWorkLog;
  hasVisibleText?: boolean;
  /** The live status line (`status` event); shown in place of the phase. */
  status?: string;
}) {
  const detailsRef = useRef<HTMLDetailsElement>(null);
  const previousStatus = useRef(workLog.status);

  useEffect(() => {
    if (detailsRef.current) {
      detailsRef.current.open = workLog.status === "running";
    }
    // The initial state is applied once. Subsequent live re-renders must not
    // override a user's manual collapse.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    const prior = previousStatus.current;
    if (prior === "running" && workLog.status === "complete" && detailsRef.current) {
      detailsRef.current.open = false;
    } else if (
      prior === "running" &&
      (workLog.status === "error" || workLog.status === "aborted") &&
      detailsRef.current
    ) {
      detailsRef.current.open = true;
    }
    previousStatus.current = workLog.status;
  }, [workLog.status]);

  const { previous, visible } = partitionTools(workLog.tools);
  const phase = workPhaseLabel(workLog, hasVisibleText);
  const summary = summaryLabel(workLog, phase, status);
  // The body repeats the phase only when it adds detail to the summary: a
  // running tool's stage ("Fetching 30 days"), not "Thinking…" twice.
  const toolRunning = workLog.tools.some((tool) => tool.state === "running");
  const bodyPhase = phase && toolRunning && phase !== summary ? phase : null;
  // The turn's time, once it is done, lives inside the disclosure.
  const timing = workLog.status !== "running" && workLog.tools.length > 0 ? clockLabel(workLog) : null;

  return (
    <details
      ref={detailsRef}
      className={`coach-work-disclosure ${workLog.status}`}
    >
      <summary>
        <span className="coach-work-summary-label">{summary}</span>
        <span className="coach-work-caret" aria-hidden="true" />
      </summary>
      <div className="coach-work-body">
        {workLog.notes.map((note, index) => (
          <p className="coach-work-note" key={`${index}:${note}`}>
            {note}
          </p>
        ))}
        {bodyPhase ? <div className="coach-work-phase">{bodyPhase}</div> : null}
        {workLog.tools.length === 0 ? (
          workLog.status === "running" ? null : (
            <div className="coach-work-empty">No tool calls</div>
          )
        ) : (
          <div className="coach-tool-list">
            {previous.length > 0 ? (
              <details className="coach-previous-tools">
                <summary>
                  {previous.length === 1 ? "1 earlier call" : `${previous.length} earlier calls`}
                </summary>
                <div className="coach-tool-list">
                  {previous.map((tool) => (
                    <CoachToolCall key={tool.id} tool={tool} />
                  ))}
                </div>
              </details>
            ) : null}
            {visible.map((tool) => (
              <CoachToolCall key={tool.id} tool={tool} />
            ))}
          </div>
        )}
        {timing ? <div className="coach-work-timing">{timing}</div> : null}
      </div>
    </details>
  );
}
