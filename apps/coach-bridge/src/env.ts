// Names that would make the Claude CLI authenticate with something other than
// the user's own subscription login, or talk to a different endpoint/provider.
const EXACT_BLOCKED = new Set([
  "CLAUDE_CODE_USE_BEDROCK",
  "CLAUDE_CODE_USE_VERTEX",
  "CLAUDE_CODE_USE_FOUNDRY",
  "CLAUDE_CODE_USE_ANTHROPIC_AWS",
  "CLAUDE_CODE_OAUTH_TOKEN",
  "CLAUDE_CODE_API_KEY_HELPER",
  "CLAUDE_CODE_SKIP_BEDROCK_AUTH",
  "CLAUDE_CODE_SKIP_VERTEX_AUTH",
  "CLAUDE_CODE_SKIP_FOUNDRY_AUTH",
  "CLAUDE_CODE_SKIP_ANTHROPIC_AWS_AUTH",
  "AWS_BEARER_TOKEN_BEDROCK",
  "CLOUD_ML_REGION",
  "OPENAI_API_KEY",
  "OPENAI_BASE_URL",
]);

const BLOCKED_PATTERNS: RegExp[] = [
  /^ANTHROPIC/i,
  /^CLAUDE_CODE_USE_/i,
  /(^|_)API_KEY$/i,
  /(^|_)BASE_URL$/i,
  /^VERTEX_/i,
];

export function isBlockedEnvName(name: string): boolean {
  return EXACT_BLOCKED.has(name) || BLOCKED_PATTERNS.some((pattern) => pattern.test(name));
}

/**
 * Environment for a Claude child process: the parent environment with every
 * variable that could switch credentials, provider or endpoint removed, so the
 * CLI can only use the login stored in `claudeConfigDir`.
 */
export function buildClaudeEnv(
  parent: NodeJS.ProcessEnv,
  claudeConfigDir: string,
): Record<string, string> {
  const env: Record<string, string> = {};
  for (const [name, value] of Object.entries(parent)) {
    if (value === undefined || isBlockedEnvName(name)) continue;
    env[name] = value;
  }
  env.CLAUDE_CONFIG_DIR = claudeConfigDir;
  // Coach has no use for the CLI's own memory or telemetry side channels.
  env.CLAUDE_CODE_DISABLE_AUTO_MEMORY = "1";
  env.DISABLE_TELEMETRY = "1";
  env.DISABLE_AUTOUPDATER = "1";
  return env;
}
