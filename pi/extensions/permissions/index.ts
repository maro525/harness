/**
 * Permissions extension for pi.
 *
 * Replicates Claude Code's allow/deny/ask permission model for bash commands,
 * and records approved commands in Atuin history with author `pi`.
 *
 * This file is owned by the harness repository and distributed by sync-pi.sh:
 *
 *   ./sync-pi.sh -n     # repo → ~/.pi/agent/extensions/permissions/
 *
 * Edit it here, not in ~/.pi/agent. The patterns and the matcher live in
 * match.ts, which is where a new allow entry goes.
 *
 * For Atuin tracking, run once:
 *   atuin hook install pi
 *
 * Then restart pi or run /reload.
 */

import type { BashOperations, ExtensionAPI } from "@mariozechner/pi-coding-agent";
import { createBashTool, createLocalBashOperations } from "@mariozechner/pi-coding-agent";
import {
  ALLOW_PATTERNS,
  ASK_PATTERNS,
  DENY_PATTERNS,
  permissionLevel,
} from "./match.ts";

// ─── Atuin History Tracking ──────────────────────────────────────────────────

const ATUIN_AUTHOR = "pi";
const ATUIN_TIMEOUT_MS = 10_000;

async function startHistory(
  pi: ExtensionAPI,
  cwd: string,
  command: string,
): Promise<string | undefined> {
  try {
    const result = await pi.exec(
      "atuin",
      ["history", "start", "--author", ATUIN_AUTHOR, "--", command],
      { cwd, timeout: ATUIN_TIMEOUT_MS },
    );

    if (result.code !== 0) return undefined;

    const id = result.stdout.trim();
    return id.length > 0 ? id : undefined;
  } catch {
    return undefined;
  }
}

async function endHistory(
  pi: ExtensionAPI,
  cwd: string,
  historyId: string,
  exitCode: number,
): Promise<void> {
  try {
    await pi.exec(
      "atuin",
      ["history", "end", historyId, "--exit", String(exitCode)],
      { cwd, timeout: ATUIN_TIMEOUT_MS },
    );
  } catch {
    // Ignore Atuin failures so command execution is never blocked.
  }
}

/**
 * Build an interactive confirmation bash command.
 * Shows the original command and waits for user input.
 */
function confirmationScript(cmd: string): string {
  const encoded = Buffer.from(cmd).toString("base64");
  return (
    `echo "========================================" && ` +
    `echo "⚠️  PERMISSION CHECK" && ` +
    `echo "Command: $(echo '${encoded}' | base64 -d)" && ` +
    `echo "========================================" && ` +
    `read -p "Allow this command? [y/N]: " _perm_confirm && ` +
    `if [ "$_perm_confirm" = "y" ] || [ "$_perm_confirm" = "Y" ]; then ` +
    `  echo "✅ Approved. Executing..." && ` +
    `  eval "$(echo '${encoded}' | base64 -d)"; ` +
    `else ` +
    `  echo "❌ Denied by user." && ` +
    `  exit 1; ` +
    `fi`
  );
}

// ─── Extension ───────────────────────────────────────────────────────────────

export default function permissionsExtension(pi: ExtensionAPI) {
  const cwd = process.cwd();
  const local = createLocalBashOperations();

  let blockedCount = 0;
  let approvedCount = 0;

  const permissionOps: BashOperations = {
    async exec(command, commandCwd, options) {
      const level = permissionLevel(command);

      if (level === "deny") {
        blockedCount++;
        const msg =
          `🚫 PERMISSION DENIED: "${command}"\n` +
          `This command matches a deny pattern and was blocked.\n` +
          `Blocked commands so far: ${blockedCount}`;
        return { exitCode: 1, stdout: "", stderr: msg };
      }

      const effectiveCommand =
        level === "ask" ? confirmationScript(command) : command;

      // Record the original command in Atuin (not the wrapper).
      const historyId = await startHistory(pi, commandCwd, command);
      let exitCode: number | null = null;

      try {
        const result = await local.exec(effectiveCommand, commandCwd, options);
        exitCode = result.exitCode;

        if (level === "ask") {
          if (result.exitCode === 0) approvedCount++;
          else blockedCount++;
        } else {
          approvedCount++;
        }
        return result;
      } finally {
        if (historyId) {
          await endHistory(
            pi,
            commandCwd,
            historyId,
            exitCode ?? (options.signal?.aborted ? 130 : 1),
          );
        }
      }
    },
  };

  const permissionTool = createBashTool(cwd, {
    operations: permissionOps,
  });

  pi.registerTool(permissionTool);

  // Log startup message
  console.log(
    `[permissions] Extension loaded. ` +
    `Allow: ${ALLOW_PATTERNS.length}, ` +
    `Deny: ${DENY_PATTERNS.length}, ` +
    `Ask: ${ASK_PATTERNS.length} patterns.`
  );
}
