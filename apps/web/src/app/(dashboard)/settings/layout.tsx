import { connection } from "next/server";
import { headers } from "next/headers";
import ExportDataCard from "./ExportDataCard";
import FeatureFlagsCard from "./FeatureFlagsCard";
import styles from "./settings.module.css";
import exportStyles from "./export-data.module.css";
import { isDataExportEnabled } from "@/lib/export/flag";
import { isAdminUser } from "@/lib/admin";
import { requireAuthOrSignin } from "@/lib/auth";
import { listFeatureFlags } from "@/lib/feature-flags";

// Settings segment layout. The page itself is a Client Component, so the
// server-side extras live here: the DATA_EXPORT-gated "Export my data" card
// and the admin-only "Features" card (ADMIN_APPLE_SUB, fail-closed). With
// neither applicable it renders `children` untouched. `connection()` keeps the
// checks per-request rather than baked in at build time.
export default async function SettingsLayout({ children }: { children: React.ReactNode }) {
  await connection();
  const showExport = isDataExportEnabled();
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: await headers() }),
  );
  const featureFlags = isAdminUser(user) ? listFeatureFlags() : null;
  if (!showExport && !featureFlags) return children;
  return (
    <>
      {children}
      <div className={`${styles.settingsPage} ${exportStyles.wrap}`}>
        <div className={styles.settingsSurface}>
          {featureFlags && <FeatureFlagsCard initialFlags={featureFlags} />}
          {showExport && <ExportDataCard />}
        </div>
      </div>
    </>
  );
}
