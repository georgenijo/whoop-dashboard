"use client";

/**
 * Coach-page banner surfaced when the Anthropic API call returns 401
 * (either through the SSE `error` event with `kind: "bad_api_key"` or a
 * non-stream JSON 401 with the same kind). Dismissal is ephemeral — local
 * React state in useCoachThread; resets to false at the top of every send.
 *
 * Link target uses /settings#coach-byok so the BYOK section scrolls into
 * view; the anchor is informational and the page works without it.
 */
type Props = {
  onDismiss: () => void;
};

export default function BadApiKeyBanner({ onDismiss }: Props) {
  return (
    <div role="alert" className="coach-banner">
      <span>
        Your Anthropic key was rejected. Update it in{" "}
        <a href="/settings#coach-byok">Settings, Coach</a>.
      </span>
      <button type="button" aria-label="Dismiss" onClick={onDismiss}>
        ×
      </button>
    </div>
  );
}
