import styles from "./settings.module.css";

// Shared /settings row primitives, used by the page and the admin-only
// Features card (rendered by ./layout.tsx).

export function Toggle({
  checked,
  onChange,
  label,
  disabled,
}: {
  checked: boolean;
  onChange: (value: boolean) => void;
  label: string;
  disabled?: boolean;
}) {
  return (
    <button
      type="button"
      className={styles.toggle}
      role="switch"
      aria-checked={checked}
      aria-label={label}
      disabled={disabled}
      data-checked={checked}
      onClick={() => !disabled && onChange(!checked)}
    >
      <span className={styles.toggleThumb} />
    </button>
  );
}

export function SettingRow({
  label,
  description,
  children,
}: {
  label: string;
  description: string;
  children: React.ReactNode;
}) {
  return (
    <div className={styles.settingRow}>
      <div className={styles.settingCopy}>
        <h3>{label}</h3>
        <p>{description}</p>
      </div>
      {children}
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
