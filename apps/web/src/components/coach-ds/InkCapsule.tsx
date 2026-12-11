import Link from "next/link";
import type { MouseEvent } from "react";
import styles from "./coach-ds.module.css";

type ActionProps = {
  title: string;
  /** A link target; without it the capsule is a button. */
  href?: string;
  /** Runs before a link navigates, too. */
  onClick?: (event: MouseEvent<HTMLElement>) => void;
  className?: string;
  /** A button whose action is running: it stays in place and takes no clicks. */
  busy?: boolean;
};

/**
 * The one primary action per screen: 50px tall, fully rounded, filled
 * `--button` with `--button-ink` text. Never a second capsule on a page.
 */
export function InkCapsule({ title, href, onClick, className, busy = false }: ActionProps) {
  const cls = [styles.capsule, className ?? ""].filter(Boolean).join(" ");
  if (href) {
    return (
      <Link href={href} className={cls} onClick={onClick}>
        {title}
      </Link>
    );
  }
  return (
    <button
      type="button"
      className={cls}
      aria-disabled={busy || undefined}
      aria-busy={busy || undefined}
      onClick={(event) => {
        if (!busy) onClick?.(event);
      }}
    >
      {title}
    </button>
  );
}

/**
 * A quiet ink2 text link that may sit under an `InkCapsule` ("Previous
 * analysis, Dec 3 ›"). Never a second capsule.
 */
export function InkLink({ title, href, onClick, className }: ActionProps) {
  const cls = [styles.inkLink, className ?? ""].filter(Boolean).join(" ");
  const content = (
    <>
      {title}
      <span className={styles.inkLinkChevron} aria-hidden="true">
        ›
      </span>
    </>
  );
  if (href) {
    return (
      <Link href={href} className={cls} onClick={onClick}>
        {content}
      </Link>
    );
  }
  return (
    <button type="button" className={cls} onClick={onClick}>
      {content}
    </button>
  );
}

export default InkCapsule;
