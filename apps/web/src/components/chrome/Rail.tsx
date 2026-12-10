"use client";

import Link from "next/link";
import { usePathname, useSearchParams } from "next/navigation";
import SyncButton from "./SyncButton";
import { PRIMARY, hrefWithRange, isCurrent, moreItems } from "./nav-model";
import styles from "./chrome.module.css";

/**
 * The quiet rail on wide screens: the five places of the iOS tab bar as words,
 * the current one semibold ink and the rest ink2. Everything else sits under
 * one "More" group. No icons, no brand mark, no profile block, no background.
 * The `sidebar` class is a hook for the print and Coach rules that hide it.
 */
export default function Rail() {
  const pathname = usePathname();
  const range = useSearchParams().get("range");
  const more = moreItems();
  const moreCurrent = more.some((m) => isCurrent(m, pathname));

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
                  </Link>
                </li>
              );
            })}
          </ul>
        </details>
      </nav>

      <div className={styles.tools}>
        <SyncButton />
      </div>
    </aside>
  );
}
