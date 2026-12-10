import { connection } from "next/server";
import DevicesCard from "./DevicesCard";
import GarminConnectCard from "./GarminConnectCard";
import GarminConnectorCard from "./GarminConnectorCard";
import styles from "./settings.module.css";
import { isAdminUser } from "@/lib/admin";
import { requireAuthOrSignin } from "@/lib/auth";
import { headers } from "next/headers";

// Settings segment layout. The page itself is a Client Component, so the
// server-side extras live here: the Devices card and the Garmin connector
// card, shown below the page. `connection()` keeps the admin check
// per-request rather than baked in at build time.
export default async function SettingsLayout({ children }: { children: React.ReactNode }) {
  await connection();
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: await headers() }),
  );
  return (
    <>
      {children}
      <div className={`${styles.settingsPage} ${styles.settingsBelow}`}>
        <div className={styles.settingsSurface}>
          <DevicesCard isAdmin={isAdminUser(user)} />
          <GarminConnectorCard />
          <GarminConnectCard />
        </div>
      </div>
    </>
  );
}
