"use client";

import { useEffect, useMemo, useRef, useState, type MouseEvent } from "react";
import { InkCapsule, InkLink } from "@/components/coach-ds/InkCapsule";
import type { TodayAnalysis } from "@/lib/coach-ds/today-analysis";
import { offerOpeningQuestion } from "@/lib/coach/opening-question";
import { renderMarkdownToSafeHtml } from "@/lib/render-markdown";
import styles from "./today.module.css";

/**
 * Today's one action and the quiet link under it, as in the app. The button
 * says Review, so the question is asked on the click: Coach opens on a new
 * chat and sends it. The link opens the written analysis in a sheet.
 */
export default function TodayActions({
  prompt,
  analysis,
}: {
  prompt: string;
  analysis: TodayAnalysis | null;
}) {
  const [open, setOpen] = useState(false);

  const review = (event: MouseEvent<HTMLElement>) => {
    // Opening Coach in another tab or window asks nothing.
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button !== 0) return;
    offerOpeningQuestion(prompt);
  };

  return (
    <div className={styles.actions}>
      <InkCapsule title="Review with Coach" href="/coach" onClick={review} />
      {analysis ? (
        <>
          <InkLink title={analysis.link} onClick={() => setOpen(true)} />
          <AnalysisSheet analysis={analysis} open={open} onClose={() => setOpen(false)} />
        </>
      ) : null}
    </div>
  );
}

/**
 * The written analysis: its title and when it was written, then the analysis
 * itself; side by side when there is room, as the app's sheet pages are.
 */
function AnalysisSheet({
  analysis,
  open,
  onClose,
}: {
  analysis: TodayAnalysis;
  open: boolean;
  onClose: () => void;
}) {
  const ref = useRef<HTMLDialogElement>(null);

  useEffect(() => {
    const dialog = ref.current;
    if (!dialog) return;
    if (open && !dialog.open) dialog.showModal();
    if (!open && dialog.open) dialog.close();
  }, [open]);

  // Sanitized in the browser; null (no sanitizer) shows the words as text.
  const html = useMemo(() => (open ? renderMarkdownToSafeHtml(analysis.text) : null), [analysis.text, open]);

  return (
    <dialog
      ref={ref}
      className={styles.sheet}
      aria-labelledby="today-analysis-title"
      onClose={onClose}
      // A click on the dimmed page around the sheet closes it.
      onClick={(event) => {
        if (event.target === event.currentTarget) ref.current?.close();
      }}
    >
      {/* First, so it holds the focus as the sheet opens, as Done does in the app. */}
      <div className={styles.sheetBar}>
        <button type="button" className={styles.sheetDone} onClick={() => ref.current?.close()}>
          Done
        </button>
      </div>
      <div className={styles.sheetPages}>
        <div className={styles.sheetHead}>
          <h2 id="today-analysis-title" className={styles.sheetTitle}>
            {analysis.title}
          </h2>
          {analysis.written ? <p className={styles.sheetWritten}>{analysis.written}</p> : null}
        </div>
        {html !== null ? (
          <div className={styles.sheetBody} dangerouslySetInnerHTML={{ __html: html }} />
        ) : (
          <div className={styles.sheetBody}>
            <p className={styles.sheetPlain}>{analysis.text}</p>
          </div>
        )}
      </div>
    </dialog>
  );
}
