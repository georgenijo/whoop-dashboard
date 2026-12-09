/**
 * Sign-in page. No interactivity — the "Sign in with Apple" button is just
 * a link to /api/auth/apple-web/start. That route generates state, sets the
 * one-shot state cookie, and 302s to Apple. No client JS required.
 *
 * Server component so we can read query params (?error, ?from) at render
 * time and surface friendly messages without hydration cost.
 *
 * If the visitor already has a valid `__Host-coach_session` cookie, skip the
 * render and 307 to `/` (or a safe `?from=`). Pure SSR — no flicker.
 */
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { COACH_SESSION_COOKIE } from "@/lib/auth/cookies";
import { getSessionUser } from "@/lib/auth";
import styles from "@/components/entry/entry.module.css";

type SignInPageProps = {
  searchParams?: Promise<{ error?: string; from?: string }>;
};

const ERROR_LABELS: Record<string, string> = {
  state_mismatch: "Sign-in security check failed. Please try again.",
  state_cookie_missing: "Your browser blocked a required cookie. Please retry.",
  missing_code: "Apple did not return an authorization code. Please retry.",
  missing_state: "Apple did not return a state value. Please retry.",
  invalid_request: "Apple sent an invalid response. Please retry.",
  apple_not_configured: "Sign in with Apple is not configured on this server.",
  token_exchange_failed: "Apple rejected the exchange. Please retry.",
  id_token_invalid: "Apple identity token failed verification.",
};

function errorMessage(code: string | undefined): string | null {
  if (!code) return null;
  return (
    ERROR_LABELS[code] ??
    `Sign-in failed (${code}). Please retry, or contact support.`
  );
}

// Server-side allowlist for the post-signin return path, mirroring the
// validator used by the callback. Reject anything that isn't a same-origin
// path so a hand-crafted /signin URL with `?from=https://evil/` cannot
// trick us into forwarding off-site after sign-in.
function safeFromParam(value: string | undefined): string | null {
  if (!value) return null;
  if (!value.startsWith("/")) return null;
  if (value.startsWith("//")) return null;
  if (value.startsWith("/\\")) return null;
  if (value.length > 2048) return null;
  return value;
}

export default async function SignInPage({ searchParams }: SignInPageProps) {
  const params = (await searchParams) ?? {};
  const errorText = errorMessage(params.error);
  const safeFrom = safeFromParam(params.from);

  const sessionToken = (await cookies()).get(COACH_SESSION_COOKIE)?.value;
  if (sessionToken) {
    const user = await getSessionUser(sessionToken);
    if (user) {
      redirect(safeFrom ?? "/");
    }
  }

  const startHref = safeFrom
    ? `/api/auth/apple-web/start?from=${encodeURIComponent(safeFrom)}`
    : "/api/auth/apple-web/start";

  return (
    <main className={styles.screen}>
      <h1 className={styles.title}>Coach</h1>
      <p className={styles.lead}>
        Sign in with your Apple ID to access your dashboard, coach, and connected services.
      </p>
      <a href={startHref} className={styles.capsule}>
        Sign in with Apple
      </a>
      <p className={styles.note}>New here? Signing in creates your account automatically.</p>
      {errorText && (
        <p role="alert" className={styles.error}>
          {errorText}
        </p>
      )}
      {safeFrom && (
        <p className={styles.note}>
          You will be returned to <code>{safeFrom}</code> after signing in.
        </p>
      )}
    </main>
  );
}
