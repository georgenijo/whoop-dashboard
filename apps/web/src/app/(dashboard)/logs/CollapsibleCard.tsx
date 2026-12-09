"use client";

import { type ReactNode, useId, useState } from "react";
import styles from "./logs.module.css";

type CollapsibleCardProps = {
  title: string;
  sub: string;
  defaultOpen: boolean;
  children: ReactNode;
};

/** A titled part of the page that opens in place: a heading row with a chevron, then its content. */
export default function CollapsibleCard({ title, sub, defaultOpen, children }: CollapsibleCardProps) {
  const [open, setOpen] = useState(defaultOpen);
  const contentId = useId();

  return (
    <section className={styles.disclosure}>
      <button
        type="button"
        className={styles.disclosureButton}
        aria-expanded={open}
        aria-controls={contentId}
        onClick={() => setOpen((value) => !value)}
      >
        <span className={styles.disclosureCopy}>
          <span className={styles.disclosureTitle}>{title}</span>
          <span className={styles.disclosureSub}>{sub}</span>
        </span>
        <span className={styles.disclosureChevron} aria-hidden="true" data-open={open}>
          ›
        </span>
      </button>
      <div id={contentId} hidden={!open} className={styles.disclosureBody}>
        {children}
      </div>
    </section>
  );
}
