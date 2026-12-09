"use client";

import type {
  CoachToolActivity,
  CoachWorkLog,
} from "@/lib/coach/work-log-types";
import { readSentence, runningText, type ReadCall } from "@/lib/coach/read-summary";
import { useEffect, useRef, useState } from "react";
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

/** "Working for 3s", "Worked for 12s", "Stopped after 4s": the turn's clock, for a turn that read nothing. */
function clockLabel(workLog: CoachWorkLog, elapsedMs: number): string {
  const formatted = formatWorkDuration(workLog.duration_ms ?? elapsedMs) || "0s";
  if (workLog.status === "running") return `Working for ${formatted}`;
  if (workLog.status === "complete") return `Worked for ${formatted}`;
  return `Stopped after ${formatted}`;
}

/**
 * The one ink2 sentence under the question: what Coach read ("Read 30 days of
 * recovery, 7 nights of sleep and 2 workouts."). While the turn runs it says
 * what the running step is doing; without tools it falls back to the clock.
 */
function summaryLabel(workLog: CoachWorkLog, elapsedMs: number): string {
  const running = [...workLog.tools].reverse().find((tool) => tool.state === "running");
  if (workLog.status === "running") {
    return running ? runningText(running.name) : clockLabel(workLog, elapsedMs);
  }
  const sentence = readSentence(workLog.tools.filter((tool) => tool.state === "complete").map(toCall));
  const stopped = workLog.status === "aborted" ? " Stopped." : workLog.status === "error" ? " Stopped with an error." : "";
  return sentence ? `${sentence}${stopped}` : clockLabel(workLog, elapsedMs);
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
  startedAt,
  hasVisibleText = false,
}: {
  workLog: CoachWorkLog;
  startedAt?: number;
  hasVisibleText?: boolean;
}) {
  const detailsRef = useRef<HTMLDetailsElement>(null);
  const previousStatus = useRef(workLog.status);
  const [elapsedMs, setElapsedMs] = useState(() =>
    startedAt == null ? 0 : Date.now() - startedAt,
  );

  useEffect(() => {
    if (detailsRef.current) {
      detailsRef.current.open = workLog.status === "running";
    }
    // The initial state is applied once. Subsequent live re-renders must not
    // override a user's manual collapse.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    if (workLog.status !== "running" || startedAt == null) return;
    const tick = () => setElapsedMs(Date.now() - startedAt);
    tick();
    const timer = window.setInterval(tick, 250);
    return () => window.clearInterval(timer);
  }, [startedAt, workLog.status]);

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
  const hasActivity = workLog.notes.length > 0 || workLog.tools.length > 0;

  return (
    <details
      ref={detailsRef}
      className={`coach-work-disclosure ${workLog.status}`}
    >
      <summary>
        <span className="coach-work-summary-label">
          {summaryLabel(workLog, elapsedMs)}
        </span>
        {phase && !hasActivity ? (
          <span className="coach-work-summary-phase">{phase}</span>
        ) : null}
        <span className="coach-work-caret" aria-hidden="true" />
      </summary>
      <div className="coach-work-body">
        {workLog.notes.map((note, index) => (
          <p className="coach-work-note" key={`${index}:${note}`}>
            {note}
          </p>
        ))}
        {phase && hasActivity ? (
          <div className="coach-work-phase">{phase}</div>
        ) : null}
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
      </div>
    </details>
  );
}
