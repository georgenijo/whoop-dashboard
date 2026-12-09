export type CursorKeyOrigin = "user" | "env";
export type CursorFailureReason = "auth" | "timeout" | "agent" | "quota";

/**
 * How the cursor-agent subprocess ended, as Node's `close` event reports it.
 * Exactly one of `code` / `signal` is non-null for a real exit: a process
 * killed by a signal closes with `code === null` and the signal name. Before
 * issue #475-C only `code` was kept, so every signal death (SIGKILL from a
 * memory-pressured cgroup, SIGSEGV from a crash) logged as "exited null".
 */
export interface CursorExitInfo {
  code: number | null;
  signal: NodeJS.Signals | null;
}

export class MissingCursorKeyError extends Error {
  constructor() {
    super("No Cursor API key configured");
    this.name = "MissingCursorKeyError";
  }
}

export class CursorAgentError extends Error {
  constructor(
    public readonly reason: CursorFailureReason,
    message: string,
    public readonly origin?: CursorKeyOrigin,
    public readonly exit?: CursorExitInfo,
  ) {
    super(message);
    this.name = "CursorAgentError";
  }
}

/** Human-readable process-exit description for logs and error messages. */
export function describeCursorExit(exit: CursorExitInfo): string {
  if (exit.signal) {
    return exit.code === null
      ? `killed by ${exit.signal}`
      : `exited ${exit.code} (signal ${exit.signal})`;
  }
  return `exited ${exit.code}`;
}

// When the Cursor account is out of usage, cursor-agent ends the turn
// normally with this as the whole reply (seen live: "Upgrade your plan to
// continue", either ~0.6 s into a turn or as the answer after several tool
// calls). Saving it as the Coach's answer hides the real problem, so it is
// raised as a quota error instead.
const PLAN_LIMIT_REPLY =
  /^(?:upgrade your plan to continue|you(?:'ve| have) (?:hit|reached) your (?:usage|plan) limit)\b[^\n]{0,160}$/i;

/** True when a finished Cursor turn's entire reply is the plan-limit notice. */
export function isCursorPlanLimitReply(reply: string): boolean {
  return PLAN_LIMIT_REPLY.test(reply.trim());
}
