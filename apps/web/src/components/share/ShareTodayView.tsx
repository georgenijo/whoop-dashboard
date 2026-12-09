import Link from "next/link";
import ShareCard from "./ShareCard";
import { shareFilename, shareQuery, type TodayCardModel } from "@/lib/share/todayCard";
import Lens from "@/components/coach-ds/Lens";
import { Intro, Page } from "@/components/page-kit/Section";
import styles from "./share.module.css";

/**
 * `/share/today` page body: the card, plus plain links for the two privacy
 * controls and the PNG download. Server-rendered, no client JS — each
 * toggle is a link to the same page with the other query value.
 */
export default function ShareTodayView({ model }: { model: TodayCardModel }) {
  const opts = { hideNumbers: model.hideNumbers, theme: model.theme };
  const toggleNumbers = shareQuery({ ...opts, hideNumbers: !opts.hideNumbers });
  return (
    <Page>
      <Intro>
        A snapshot of your day, made to be screenshotted or downloaded. It shows no name, email or account details,
        and it is never public: only you, signed in, can open this page.
      </Intro>

      <div className={styles.controls} role="group" aria-label="Card options">
        <Link
          className={styles.control}
          href={`/share/today${toggleNumbers}`}
          aria-pressed={model.hideNumbers}
          prefetch={false}
        >
          {model.hideNumbers ? "Show numbers" : "Hide numbers"}
        </Link>
        <Lens
          label="Theme"
          selected={model.theme}
          options={(["dark", "light"] as const).map((theme) => ({
            value: theme,
            label: theme === "dark" ? "Dark" : "Light",
            href: `/share/today${shareQuery({ ...opts, theme })}`,
          }))}
        />
        <a
          className={`${styles.control} ${styles.primary}`}
          href={`/api/share/today${shareQuery(opts)}`}
          download={shareFilename(model.date)}
        >
          Download PNG
        </a>
      </div>

      <div className={styles.stage}>
        <ShareCard model={model} />
      </div>
    </Page>
  );
}
