import { join } from "node:path";
import { query } from "@anthropic-ai/claude-agent-sdk";
import type { QueryFn } from "./agent.ts";
import { createClaudeStatusFn } from "./claude-status.ts";
import { BRIDGE_VERSION, loadConfig } from "./config.ts";
import { fakeQuery } from "./fake-query.ts";
import { LabTokenValidator } from "./lab-mcp.ts";
import { createBridgeServer } from "./server.ts";
import { ThreadStore } from "./store.ts";

const config = loadConfig();
const useFake = process.env.COACH_BRIDGE_FAKE_QUERY === "1";
const server = createBridgeServer({
  config,
  store: new ThreadStore(join(config.home, "threads.json")),
  query: useFake ? fakeQuery : (query as QueryFn),
  validator: new LabTokenValidator(config.labServerUrl),
  claudeStatus: createClaudeStatusFn(config),
});

server.listen(config.port, config.host, () => {
  console.log(`coach-bridge ${BRIDGE_VERSION} listening on http://${config.host}:${config.port}`);
  console.log(`lab server: ${config.labServerUrl}  home: ${config.home}`);
  console.log(`claude binary: ${config.claudeBin}`);
  if (useFake) console.log("WARNING: COACH_BRIDGE_FAKE_QUERY=1 — Claude is NOT used; replies are canned.");
});

for (const signal of ["SIGINT", "SIGTERM"] as const) {
  process.on(signal, () => {
    server.close(() => process.exit(0));
    server.closeAllConnections();
  });
}
