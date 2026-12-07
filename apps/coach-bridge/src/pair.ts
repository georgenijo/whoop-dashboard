import { bridgeHome, ensureHome, loadOrCreatePairingKey, writePairingKeyFile } from "./config.ts";

// Prints only the path of the 0600 file holding the pairing key, never the key.
const home = bridgeHome(process.env);
ensureHome(home);
const path = writePairingKeyFile(home, loadOrCreatePairingKey(home));
console.log(`Pairing key written to ${path} (mode 0600).`);
console.log("Open that file on this computer and paste its contents into the app's Coach Lab pairing field.");
