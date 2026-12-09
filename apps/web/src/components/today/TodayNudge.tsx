import Link from "next/link";
import type { ReactNode } from "react";
import styles from "./today.module.css";

/** One quiet line under the date: what is missing, and the one way to fix it. No box, no color. */
export default function TodayNudge({ children, href, action }: { children: ReactNode; href: string; action: string }) {
  return (
    <p className={styles.nudge} role="status">
      {children} <Link href={href}>{action} ›</Link>
    </p>
  );
}
