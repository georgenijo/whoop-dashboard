import { connection } from "next/server";
import ExportDataCard from "./ExportDataCard";
import GarminConnectorCard from "./GarminConnectorCard";
import styles from "./settings.module.css";
import exportStyles from "./export-data.module.css";
import { isDataExportEnabled } from "@/lib/export/flag";
import { isGarminEnabled } from "@/lib/garmin-flag";

// Settings segment layout. Its only job is the flag-gated extra cards ("Export
// my data" behind DATA_EXPORT=1, "Garmin" behind GARMIN=1): the page itself is
// a Client Component, so the server-side flag checks live here. Both flags off
// → renders `children` untouched (no extra markup, no DB read). `connection()`
// keeps the env checks per-request rather than baked in at build time.
export default async function SettingsLayout({ children }: { children: React.ReactNode }) {
  await connection();
  const exportOn = isDataExportEnabled();
  const garminOn = isGarminEnabled();
  if (!exportOn && !garminOn) return children;
  return (
    <>
      {children}
      <div className={`${styles.settingsPage} ${exportStyles.wrap}`}>
        <div className={styles.settingsSurface}>
          {garminOn ? <GarminConnectorCard /> : null}
          {exportOn ? <ExportDataCard /> : null}
        </div>
      </div>
    </>
  );
}
