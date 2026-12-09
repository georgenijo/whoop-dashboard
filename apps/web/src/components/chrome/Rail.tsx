"use client";

import Link from "next/link";
import { usePathname, useSearchParams } from "next/navigation";
import type { ReactNode } from "react";
import SyncButton from "./SyncButton";
import { PRIMARY, hrefWithRange, isCurrent, moreItems, type NavFlags } from "./nav-model";
import styles from "./chrome.module.css";

/**
 * The quiet rail on wide screens: the five places of the iOS tab bar as words,
 * the current one semibold ink and the rest ink2. Everything else sits under
 * one "More" group. No icons, no brand mark, no profile block, no background.
 * The `sidebar` class is a hook for the print and Coach rules that hide it.
 */
export default function Rail({
  palette,
  ...flags
}: NavFlags & {
  /** The quick-jump trigger, when COMMAND_PALETTE=1. */
  palette?: ReactNode;
} = {}) {
  const pathname = usePathname();
  const range = useSearchParams().get("range");
  const more = moreItems(flags);
  const moreCurrent = more.some((m) => isCurrent(m, pathname));
  const alertCount = flags.alerts?.count ?? 0;

  return (
    <aside className={`sidebar ${styles.rail}`}>
      <nav aria-label="Primary navigation" className={styles.railNav}>
        <ul className={styles.list}>
          {PRIMARY.map((item) => {
            const current = isCurrent(item, pathname);
            return (
              <li key={item.href}>
                <Link
                  href={hrefWithRange(item.href, range)}
                  className={`${styles.railLink} ${current ? styles.current : ""}`}
                  aria-current={current ? "page" : undefined}
                  data-track={`nav:${item.href}`}
                >
                  {item.label}
                </Link>
              </li>
            );
          })}
        </ul>

        <details className={styles.more} open={moreCurrent || undefined}>
          <summary className={styles.moreSummary}>
            More
            {alertCount > 0 ? <span className={styles.moreDot} aria-hidden="true" /> : null}
          </summary>
          <ul className={styles.list}>
            {more.map((item) => {
              const current = isCurrent(item, pathname);
              return (
                <li key={item.href}>
                  <Link
                    href={hrefWithRange(item.href, range)}
                    className={`${styles.railLink} ${styles.railLinkQuiet} ${current ? styles.current : ""}`}
                    aria-current={current ? "page" : undefined}
                    data-track={`nav:${item.href}`}
                  >
                    {item.label}
                    {item.badge ? (
                      <span className="sb-badge" aria-label={`${item.badge} alert${item.badge === 1 ? "" : "s"}`}>
                        {item.badge}
                      </span>
                    ) : null}
                  </Link>
                </li>
              );
            })}
          </ul>
        </details>
      </nav>

      <div className={styles.tools}>
        {palette}
        <SyncButton />
      </div>
    </aside>
  );
}
