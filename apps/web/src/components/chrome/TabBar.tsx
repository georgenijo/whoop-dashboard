"use client";

import Link from "next/link";
import { usePathname, useSearchParams } from "next/navigation";
import { useState } from "react";
import { PRIMARY, hrefWithRange, isCurrent, moreItems } from "./nav-model";
import styles from "./chrome.module.css";

/**
 * The phone's bottom bar: the same five places as the rail, as words, and a
 * "More" button that opens the rest as a plain list. The `bottom-nav` class is
 * a hook for the print and Coach rules that hide it.
 */
export default function TabBar() {
  const pathname = usePathname();
  const range = useSearchParams().get("range");
  const more = moreItems();
  const moreCurrent = more.some((m) => isCurrent(m, pathname));
  const [open, setOpen] = useState(false);
  // Close the sheet on navigation: adjust state during render (the documented
  // "store prev prop, compare, adjust" pattern) rather than in an effect.
  const [prevPathname, setPrevPathname] = useState(pathname);
  if (pathname !== prevPathname) {
    setPrevPathname(pathname);
    setOpen(false);
  }

  return (
    <>
      {open ? (
        <>
          <div className={styles.backdrop} onClick={() => setOpen(false)} aria-hidden="true" />
          <div className={styles.sheet} role="dialog" aria-label="More">
            <ul className={styles.list}>
              {more.map((item) => {
                const current = isCurrent(item, pathname);
                return (
                  <li key={item.href}>
                    <Link
                      href={hrefWithRange(item.href, range)}
                      className={`${styles.sheetLink} ${current ? styles.current : ""}`}
                      aria-current={current ? "page" : undefined}
                      onClick={() => setOpen(false)}
                    >
                      {item.label}
                    </Link>
                  </li>
                );
              })}
            </ul>
          </div>
        </>
      ) : null}

      <nav className={`bottom-nav ${styles.tabBar}`} aria-label="Primary navigation">
        {PRIMARY.map((item) => {
          const current = isCurrent(item, pathname);
          return (
            <Link
              key={item.href}
              href={hrefWithRange(item.href, range)}
              className={`${styles.tab} ${current ? styles.current : ""}`}
              aria-current={current ? "page" : undefined}
            >
              {item.label}
            </Link>
          );
        })}
        <button
          type="button"
          className={`${styles.tab} ${moreCurrent || open ? styles.current : ""}`}
          aria-expanded={open}
          aria-haspopup="dialog"
          onClick={() => setOpen((v) => !v)}
        >
          More
        </button>
      </nav>
    </>
  );
}
