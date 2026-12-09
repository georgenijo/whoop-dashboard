import { connection } from "next/server";
import { headers } from "next/headers";
import ExportDataCard from "./ExportDataCard";
import FeatureFlagsCard from "./FeatureFlagsCard";
import DevicesCard from "./DevicesCard";
import GarminConnectorCard from "./GarminConnectorCard";
import styles from "./settings.module.css";
import exportStyles from "./export-data.module.css";
import { isDataExportEnabled } from "@/lib/export/flag";
import { isAdminUser } from "@/lib/admin";
import { requireAuthOrSignin } from "@/lib/auth";
import { isFeatureEnabled, listFeatureFlags } from "@/lib/feature-flags";
import { isGarminEnabled } from "@/lib/garmin-flag";

// Settings segment layout. The page itself is a Client Component, so the
// server-side extras live here: the DATA_EXPORT-gated "Export my data" card,
// the GARMIN-gated "Garmin" connector card, and the admin-only "Features" card
// (ADMIN_APPLE_SUB, fail-closed). With none applicable it renders `children`
// untouched. `connection()` keeps the checks per-request rather than baked in
// at build time.
export default async function SettingsLayout({ children }: { children: React.ReactNode }) {
  await connection();
  const showExport = isDataExportEnabled();
  const showGarmin = isGarminEnabled();
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: await headers() }),
  );
  const showDevices = isFeatureEnabled("MULTI_DEVICE");
  const featureFlags = isAdminUser(user) ? listFeatureFlags() : null;
  if (!showExport && !showGarmin && !showDevices && !featureFlags) return children;
  return (
    <>
      {children}
      <div className={`${styles.settingsPage} ${exportStyles.wrap}`}>
        <div className={styles.settingsSurface}>
          {featureFlags && <FeatureFlagsCard initialFlags={featureFlags} />}
          {showDevices && <DevicesCard garminEnabled={showGarmin} isAdmin={isAdminUser(user)} />}
          {showGarmin && <GarminConnectorCard />}
          {showExport && <ExportDataCard />}
        </div>
      </div>
    </>
  );
}
