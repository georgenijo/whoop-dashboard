"use client";

import ToolResponseBlock from "@/components/logs/ToolResponseBlock";
import type { CoachToolActivity } from "@/lib/coach/work-log-types";
import { readLine } from "@/lib/coach/read-summary";

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

function shortDate(date: string): string {
  const month = MONTHS[Number(date.slice(5, 7)) - 1];
  return month ? `${month} ${Number(date.slice(8, 10))}` : date;
}

/** "Nov 26 to Dec 10", or a single date when the range is one day. */
function rangeText(range: { start: string; end: string }): string {
  return range.start === range.end
    ? shortDate(range.start)
    : `${shortDate(range.start)} to ${shortDate(range.end)}`;
}

export function formatWorkDuration(durationMs: number | null): string {
  if (durationMs == null) return "";
  if (durationMs < 1000) return `${Math.round(durationMs)}ms`;
  if (durationMs < 60_000) {
    return `${(durationMs / 1000).toFixed(durationMs < 10_000 ? 1 : 0)}s`;
  }
  const minutes = Math.floor(durationMs / 60_000);
  const seconds = Math.round((durationMs % 60_000) / 1000);
  return `${minutes}m ${seconds}s`;
}

function prettyJson(value: unknown): string {
  try {
    return JSON.stringify(value, null, 2);
  } catch {
    return "[Unable to serialize input]";
  }
}

/**
 * One line per tool call: what it read, then the rows it returned and how long
 * it took (or that it failed) in ink2. Opens to the call's input and result
 * for anyone who wants the detail.
 */
export default function CoachToolCall({ tool }: { tool: CoachToolActivity }) {
  const running = tool.state === "running";
  const failed = tool.status === "error";
  const line = readLine({
    name: tool.name,
    rows: tool.rows,
    durationMs: tool.duration_ms,
    failed,
  });
  const stage = tool.stage_message ?? tool.stage?.replaceAll("_", " ");
  const note = running ? stage ?? "Running…" : line.note;
  // "124 daily snapshots": what the call returned, read inline after the
  // label. It used to sit in the 96px margin column, where a long count and
  // unit ran under the label.
  const count =
    running || line.figure === "" || line.figure === "—"
      ? null
      : [line.figure, line.unit].filter(Boolean).join(" ");

  const digestText = [
    tool.digest?.range ? rangeText(tool.digest.range) : null,
    tool.digest?.summary ?? null,
  ]
    .filter(Boolean)
    .join(". ")
    .replace(/\.\.$/, ".");

  return (
    <details className={`coach-tool-call ${running ? "running" : failed ? "error" : "complete"}`}>
      <summary>
        <span className="coach-tool-line">
          <span className="coach-tool-label">{line.label}</span>
          {count ? <span className="coach-tool-meta">{count}</span> : null}
          {note ? <span className="coach-tool-meta">{note}</span> : null}
          {digestText ? (
            <span className="coach-tool-meta coach-tool-digest">{digestText}</span>
          ) : null}
        </span>
      </summary>
      <div className="coach-tool-detail">
        <div className="coach-work-field coach-work-field-compact">
          <span>Tool</span>
          <code>{tool.name}</code>
        </div>
        <div className="coach-work-field coach-work-field-compact">
          <span>Status</span>
          <code>{running ? "running" : tool.status ?? "complete"}</code>
        </div>
        <div className="coach-work-field coach-work-field-wide">
          <span>Input</span>
          <pre>{prettyJson(tool.input)}</pre>
        </div>
        {tool.error ? (
          <div className="coach-work-field coach-work-field-wide error">
            <span>Error</span>
            <pre>{tool.error}</pre>
          </div>
        ) : null}
        {!running ? (
          <div className="coach-work-field coach-work-field-wide">
            <span>Result</span>
            <div className="coach-tool-response">
              <ToolResponseBlock toolName={tool.name} response={tool.response} />
            </div>
          </div>
        ) : null}
      </div>
    </details>
  );
}
