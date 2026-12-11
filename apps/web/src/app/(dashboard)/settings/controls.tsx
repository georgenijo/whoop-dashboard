import styles from "./settings.module.css";

// Shared /settings parts, used by the page and the device groups that
// ./layout.tsx renders above it.

/**
 * One group, as in the app: its name above, its rows on one rounded surface
 * with a hairline between them. `note` sits under the surface.
 */
export function SettingsGroup({
  id,
  title,
  note,
  children,
}: {
  id: string;
  title: string;
  note?: React.ReactNode;
  children: React.ReactNode;
}) {
  return (
    <section className={styles.settingsSection} aria-labelledby={`${id}-heading`} id={id}>
      <div className={styles.sectionIntro}>
        <h2 id={`${id}-heading`}>{title}</h2>
      </div>
      <div className={styles.sectionBody}>{children}</div>
      {note}
    </section>
  );
}

export function SettingRow({
  label,
  description,
  children,
}: {
  label: string;
  description?: React.ReactNode;
  children?: React.ReactNode;
}) {
  return (
    <div className={styles.settingRow}>
      <div className={styles.settingCopy}>
        <h3>{label}</h3>
        {description ? <p>{description}</p> : null}
      </div>
      {children}
    </div>
  );
}

/**
 * A row that opens in place, where the app opens a page: its name over one
 * sentence, its state on the trailing edge, then a chevron that turns down
 * while open. What it opens is drawn under it on the same surface.
 */
export function DisclosureRow({
  id,
  title,
  detail,
  value,
  danger = false,
  open,
  onToggle,
  children,
}: {
  /** The anchor Settings links use, such as `coach-byok`. */
  id: string;
  title: string;
  detail: React.ReactNode;
  value?: string;
  danger?: boolean;
  open: boolean;
  onToggle: () => void;
  children: React.ReactNode;
}) {
  const panel = `${id}-panel`;
  return (
    <div className={styles.disclosureItem} id={id}>
      <button
        type="button"
        className={styles.disclosureRow}
        aria-label={value ? `${title}, ${value}` : title}
        aria-describedby={`${id}-detail`}
        aria-expanded={open}
        aria-controls={panel}
        onClick={onToggle}
      >
        <span className={styles.rowCopy}>
          <span className={styles.rowName}>{title}</span>
          <span className={styles.rowDetail} id={`${id}-detail`}>{detail}</span>
        </span>
        {value ? <span className={`${styles.rowValue}${danger ? ` ${styles.rowValueDanger}` : ""}`}>{value}</span> : null}
        <span className={styles.disclosureChevron} aria-hidden>›</span>
      </button>
      <div id={panel} className={styles.disclosurePanel} hidden={!open}>
        {children}
      </div>
    </div>
  );
}

/** A quiet value with a chevron: a native select drawn as text, so it keeps its picker and keyboard behaviour. */
export function SelectValue({ children }: { children: React.ReactNode }) {
  return (
    <span className={styles.selectValue}>
      {children}
      <span className={styles.selectChevron} aria-hidden="true">
        ›
      </span>
    </span>
  );
}
