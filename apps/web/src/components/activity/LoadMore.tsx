"use client";

import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { useCallback, useEffect, useRef, useTransition } from "react";
import styles from "@/components/coach-ds/screen.module.css";

/**
 * The end of the loaded history. When it scrolls into view the next page of
 * weeks is asked for (the page's `weeks` grows by one page), and a button does
 * the same for a keyboard or a browser with no observer. The log itself stays
 * server-rendered: the URL holds how far back it reaches.
 */
export default function LoadMore({ weeks, pageSize, more }: { weeks: number; pageSize: number; more: boolean }) {
  const router = useRouter();
  const pathname = usePathname();
  const search = useSearchParams();
  const [pending, startTransition] = useTransition();
  const asked = useRef(0);

  const next = useCallback(() => {
    if (!more || asked.current >= weeks + pageSize) return;
    asked.current = weeks + pageSize;
    const params = new URLSearchParams(search.toString());
    params.set("weeks", String(weeks + pageSize));
    startTransition(() => router.replace(`${pathname}?${params.toString()}`, { scroll: false }));
  }, [more, weeks, pageSize, search, pathname, router]);

  const observe = useCallback(
    (el: HTMLDivElement | null) => {
      if (!el || typeof IntersectionObserver === "undefined") return;
      const observer = new IntersectionObserver((entries) => {
        if (entries.some((e) => e.isIntersecting)) next();
      });
      observer.observe(el);
      return () => observer.disconnect();
    },
    [next],
  );

  // A new page has arrived: the next ask is allowed.
  useEffect(() => {
    asked.current = 0;
  }, [weeks]);

  if (!more) {
    return <p className={styles.sentinel}>That is every week on record.</p>;
  }
  return (
    <div ref={observe} className={styles.sentinel} aria-busy={pending}>
      <button type="button" className={styles.sentinelButton} onClick={next}>
        {pending ? "Loading earlier weeks" : "Earlier weeks"}
      </button>
    </div>
  );
}
