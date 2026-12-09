import { execFile } from "node:child_process";
import { mkdirSync } from "node:fs";
import { homedir } from "node:os";
import { isAbsolute, join } from "node:path";
import { parseArgs, promisify } from "node:util";
import { listenForAuthorization } from "./chatgpt-loopback";
import {
  exportedRegistrationSchema, initializeHostId, localAuthorizationSchema, ProtectedFileError,
  readProtectedJson, serverCredentialsSchema, withCredentialLock, writeProtectedJson,
} from "../src/lib/coach/chatgpt-credentials";
import {
  beginAuthorization, ChatGptOAuthError, exchangeAuthorizationCode, hasPlanScope, hostId, type ChatGptRegistration,
} from "../src/lib/coach/chatgpt-oauth";

const run = promisify(execFile);
const HELP = `Whoop Dashboard ChatGPT plan setup
Run from apps/web with Node.js and the app's installed dependencies:

  node --import tsx scripts/chatgpt-setup.ts init-server SERVER_FILE
  node --import tsx scripts/chatgpt-setup.ts authorize MAC_FILE [--registration REGISTRATION_FILE] [--consent]
  node --env-file=.env.local --import tsx scripts/chatgpt-setup.ts import SERVER_FILE INCOMING_FILE
  node --env-file=.env.local --import tsx scripts/chatgpt-setup.ts export-registration SERVER_FILE REGISTRATION_FILE

First setup
  Use absolute paths in dedicated directories owned by the invoking user (0700).
  Create the server directory and run init-server as the web service user.
  Run authorize on the Mac with a fresh MAC_FILE and approve ChatGPT plan usage.
  Copy MAC_FILE to a fresh INCOMING_FILE in the server directory over SSH (for
  example scp -p) and preserve mode 0600. Run import as the web service user,
  with the same ADMIN_APPLE_SUB as the web app. If the service sets it outside
  .env.local, load that environment instead. Set COACH_CHATGPT_CREDENTIALS_FILE
  to SERVER_FILE in the web service environment. The server manages refreshes.
  Remove the staged transfer copies after import. Preserve SERVER_FILE.host-id
  and its server credential file in the service user's protected directory.

Reauthorization after import
  Run export-registration as the web service user with its ADMIN_APPLE_SUB.
  Copy the registration file to the Mac over SSH with mode 0600. Run authorize
  with a fresh MAC_FILE and --registration pointing to the exported file. This
  uses the server host ID and original ChatGPT client registration. Transfer
  and import the new grant as before. Use --consent when explicitly enabling
  plan access after declining it. Repeating authorize with the same MAC_FILE
  resumes the selected account if the grant has never been transferred.
`;

class SetupError extends Error {}

function owner(): string {
  const subject = process.env.ADMIN_APPLE_SUB?.trim();
  if (!subject) throw new SetupError("Set the same ADMIN_APPLE_SUB as the Whoop Dashboard web service.");
  return subject;
}

function sameRegistration(a: { clientId: string; subject: string }, b: { clientId: string; subject: string }) {
  return a.clientId === b.clientId && a.subject === b.subject;
}

function requirePath(value: string | undefined): string {
  if (!value || !isAbsolute(value) || value.endsWith("/")) throw new SetupError("Provide an absolute file path. See --help.");
  return value;
}

async function authorizeInBrowser(
  host: string,
  registration: ChatGptRegistration | undefined,
  consent: boolean,
  retryClientId?: string,
): ReturnType<typeof exchangeAuthorizationCode> {
  const listener = await listenForAuthorization((uri) => beginAuthorization(uri, host, registration, consent, retryClientId));
  let issuedClientId: string;
  try {
    const [callback] = await Promise.all([
      listener.callback,
      run("/usr/bin/open", [listener.attempt.url.href], { timeout: 10_000 }),
    ]);
    try {
      return await exchangeAuthorizationCode(listener.attempt, callback);
    } catch (error) {
      if (retryClientId || !(error instanceof ChatGptOAuthError) || error.reason !== "invalid_grant") throw error;
      issuedClientId = callback.clientId;
    }
  } finally {
    listener.close();
  }
  console.log("OpenAI rejected the authorization code. Complete the new browser authorization.");
  return authorizeInBrowser(host, registration, consent, issuedClientId);
}

async function main(): Promise<void> {
  const [command, ...args] = process.argv.slice(2);
  if (!command || command === "--help" || command === "-h") {
    console.log(HELP);
    return;
  }
  const { positionals, values } = parseArgs({
    args,
    allowPositionals: true,
    options: command === "authorize" ? { registration: { type: "string" }, consent: { type: "boolean" } } : {},
  });
  const [first, second] = positionals;

  switch (command) {
    case "init-server": {
      if (positionals.length !== 1) break;
      await initializeHostId(`${requirePath(first)}.host-id`);
      console.log("Server host ID is ready.");
      return;
    }
    case "authorize": {
      if (positionals.length !== 1) break;
      const output = requirePath(first);
      if (process.platform !== "darwin") throw new SetupError("Run browser authorization on the Mac running the browser.");
      const previous = readProtectedJson(output, localAuthorizationSchema);
      const exported = typeof values.registration === "string" ?
        readProtectedJson(requirePath(values.registration), exportedRegistrationSchema) : null;
      if (values.registration && !exported) throw new SetupError("The exported registration file is missing.");
      if (exported && previous && !sameRegistration(exported.registration, previous.registration)) {
        throw new SetupError("The existing Mac file belongs to a different ChatGPT registration. Use a fresh file path.");
      }
      let selectedHost = exported?.hostId;
      if (!selectedHost) {
        const directory = join(homedir(), ".config", "whoop-dashboard", "chatgpt");
        mkdirSync(directory, { recursive: true, mode: 0o700 });
        selectedHost = await initializeHostId(join(directory, "host-id"));
      }
      if (previous && previous.hostId !== selectedHost) {
        throw new SetupError("This Mac file was authorized for another host. Use its exported registration or a fresh path.");
      }
      const registration = exported?.registration ?? previous?.registration;
      const host = selectedHost;
      const result = await authorizeInBrowser(host, registration, values.consent === true);
      const authorizedAt = Date.now();
      await withCredentialLock(output, (target) => {
        const current = readProtectedJson(target, localAuthorizationSchema);
        if ((current && !sameRegistration(current.registration, result.registration)) ||
          current?.authorizedAt !== previous?.authorizedAt) {
          throw new SetupError("The Mac file changed during authorization. Use a fresh file path.");
        }
        if (result.grant || !current?.grant) {
          writeProtectedJson(target, { version: 1, authorizedAt, hostId: host, ...result });
        }
      });
      if (!result.grant) throw new SetupError("ChatGPT plan scope was not granted. Enable plan usage and authorize again.");
      console.log("ChatGPT plan authorization saved in the protected Mac file.");
      return;
    }
    case "import": {
      if (positionals.length !== 2) break;
      const output = requirePath(first);
      const ownerAppleSub = owner();
      const incoming = readProtectedJson(requirePath(second), localAuthorizationSchema);
      if (!incoming?.grant || !hasPlanScope(incoming.grant.scopes)) {
        throw new SetupError("The transfer file needs a ChatGPT plan grant.");
      }
      await withCredentialLock(output, (target) => {
        const serverHost = readProtectedJson(`${target}.host-id`, hostId);
        if (!serverHost) throw new SetupError("Run init-server for the destination first.");
        const current = readProtectedJson(target, serverCredentialsSchema);
        if (current && (current.ownerAppleSub !== ownerAppleSub || !sameRegistration(current.registration, incoming.registration))) {
          throw new SetupError("The existing credential file belongs to a different account or registration.");
        }
        if (current && incoming.authorizedAt <= current.authorizedAt) {
          throw new SetupError("The incoming authorization has already been superseded. Transfer a newly authorized grant.");
        }
        if (current && incoming.hostId !== serverHost) {
          throw new SetupError("Use the exported server registration to authorize a replacement grant.");
        }
        const { registration, grant, authorizedAt } = incoming;
        writeProtectedJson(target, { version: 1, registration, grant, authorizedAt, ownerAppleSub });
      });
      console.log("ChatGPT credentials imported for the configured Apple admin.");
      return;
    }
    case "export-registration": {
      if (positionals.length !== 2) break;
      const source = requirePath(first);
      const output = requirePath(second);
      const ownerAppleSub = owner();
      const credentials = readProtectedJson(source, serverCredentialsSchema);
      const serverHost = readProtectedJson(`${source}.host-id`, hostId);
      if (!credentials || credentials.ownerAppleSub !== ownerAppleSub || !serverHost) {
        throw new SetupError("There is no registration for the configured Apple admin.");
      }
      await withCredentialLock(output, (target) => {
        if (readProtectedJson(target, exportedRegistrationSchema)) {
          throw new SetupError("Choose a fresh output path for the registration file.");
        }
        writeProtectedJson(target, { registration: credentials.registration, hostId: serverHost });
      });
      console.log("Registration saved for reauthorization on the Mac.");
      return;
    }
  }
  throw new SetupError("Invalid setup command. See --help.");
}

main().catch((error: unknown) => {
  console.error(error instanceof SetupError || error instanceof ProtectedFileError || error instanceof ChatGptOAuthError
    ? error.message : "ChatGPT setup failed. Check the command and protected files. See --help.");
  process.exitCode = 1;
});
