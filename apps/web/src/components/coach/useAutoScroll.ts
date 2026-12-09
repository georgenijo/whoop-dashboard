"use client";

import { useCallback, useLayoutEffect, useRef, useState } from "react";

/** How close to the bottom (px) still counts as "reading the latest". */
export const NEAR_BOTTOM_PX = 80;

/** How long a glide to the latest message owns the scroller. */
export const GLIDE_MS = 700;

export function isNearBottom(element: HTMLElement): boolean {
  return (
    element.scrollHeight - element.scrollTop - element.clientHeight <=
    NEAR_BOTTOM_PX
  );
}

function prefersReducedMotion(): boolean {
  return (
    typeof window !== "undefined" &&
    typeof window.matchMedia === "function" &&
    window.matchMedia("(prefers-reduced-motion: reduce)").matches
  );
}

/**
 * Follows new content only while the reader is already at the bottom of the
 * transcript. Once they scroll up, streamed deltas leave their position alone
 * and `showJump` offers a way back instead.
 *
 * Following a streamed delta is instant: a smooth scroll per delta both janks
 * and emits intermediate scroll events that would read as the user leaving
 * the bottom. An explicit jump (sending, or "Jump to latest") glides instead,
 * and for GLIDE_MS it owns the scroller: the glide's own scroll events don't
 * unpin, and content arriving mid-glide re-aims the glide rather than
 * snapping.
 */
export function useAutoScroll<T>(content: T, resetKey: unknown) {
  const containerRef = useRef<HTMLDivElement>(null);
  const pinnedRef = useRef(true);
  const glideUntilRef = useRef(0);
  const [showJump, setShowJump] = useState(false);

  const scrollToEnd = useCallback((smooth: boolean) => {
    const element = containerRef.current;
    if (!element) return;
    if (smooth && typeof element.scrollTo === "function") {
      element.scrollTo({ top: element.scrollHeight, behavior: "smooth" });
    } else {
      element.scrollTop = element.scrollHeight;
    }
  }, []);

  const onScroll = useCallback(() => {
    const element = containerRef.current;
    if (!element) return;
    // Mid-glide the scroller is between where it was and the bottom; that is
    // the glide, not the reader leaving.
    if (performance.now() < glideUntilRef.current) return;
    const pinned = isNearBottom(element);
    pinnedRef.current = pinned;
    setShowJump(!pinned);
  }, []);

  /** Re-pin to the bottom, e.g. when the user sends or taps "Jump to latest". */
  const jumpToLatest = useCallback(() => {
    pinnedRef.current = true;
    setShowJump(false);
    const smooth = !prefersReducedMotion();
    glideUntilRef.current = smooth ? performance.now() + GLIDE_MS : 0;
    scrollToEnd(smooth);
  }, [scrollToEnd]);

  // A different thread always opens at its newest message. The flag resets
  // during render (React's "adjust state on prop change" pattern); the pin
  // itself is a ref, so it resets in the layout effect below.
  const [shownKey, setShownKey] = useState(resetKey);
  if (shownKey !== resetKey) {
    setShownKey(resetKey);
    setShowJump(false);
  }
  const pinnedKeyRef = useRef(resetKey);

  useLayoutEffect(() => {
    if (pinnedKeyRef.current !== resetKey) {
      pinnedKeyRef.current = resetKey;
      pinnedRef.current = true;
      glideUntilRef.current = 0;
    }
    // Content landing mid-glide (the sent question, the first delta) re-aims
    // the glide at the new bottom instead of snapping past it.
    if (pinnedRef.current) scrollToEnd(performance.now() < glideUntilRef.current);
    else setShowJump(true);
  }, [content, resetKey, scrollToEnd]);

  return { containerRef, onScroll, showJump, jumpToLatest };
}
