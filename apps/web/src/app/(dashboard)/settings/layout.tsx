import { connection } from "next/server";
import DevicesCard from "./DevicesCard";
import GarminConnectCard from "./GarminConnectCard";
import GarminConnectorCard from "./GarminConnectorCard";
import styles from "./settings.module.css";
import { isAdminUser } from "@/lib/admin";
import { requireAuthOrSignin } from "@/lib/auth";
import { headers } from "next/headers";

// Settings segment layout. The page itself is a Client Component, so the
// groups that need the server (Devices offers the admin "Preview setup") live
// here. They come first, as in the app: Devices, then the two Garmin groups
// its Garmin row points to, then the page's Data, Preferences, Coach,
// Provider keys and Account. `connection()` keeps the admin check per-request
// rather than baked in at build time.
export default async function SettingsLayout({ children }: { children: React.ReactNode }) {
  await connection();
  const { user } = await requireAuthOrSignin(
    new Request("http://localhost", { headers: await headers() }),
  );
  return (
    <div className={styles.settingsPage}>
      <div className={styles.settingsSurface}>
        <DevicesCard isAdmin={isAdminUser(user)} />
        <GarminConnectorCard />
        <GarminConnectCard />
      </div>
      {children}
    </div>
  );
}
