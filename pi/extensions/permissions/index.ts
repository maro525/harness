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
 * Edit it here, not in ~/.pi/agent. A new allow entry goes in match.ts, which
 * holds the patterns and the verdict; ops.ts applies it to a bash backend and
 * is covered by wiring.spec.ts.
 *
 * For Atuin tracking, run once:
 *   atuin hook install pi
 *
 * Then restart pi or run /reload.
 */

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { createBashTool, createLocalBashOperations } from "@earendil-works/pi-coding-agent";
import { ALLOW_PATTERNS, ASK_PATTERNS, DENY_PATTERNS } from "./match.ts";
import { createPermissionOperations } from "./ops.ts";
import type { HistoryHooks } from "./ops.ts";

const ATUIN_AUTHOR = "pi";
const ATUIN_TIMEOUT_MS = 10_000;

function atuinHooks(pi: ExtensionAPI): HistoryHooks {
  return {
    async start(cwd, command) {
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
    },

    async end(historyId, cwd, exitCode) {
      try {
        await pi.exec(
          "atuin",
          ["history", "end", historyId, "--exit", String(exitCode)],
          { cwd, timeout: ATUIN_TIMEOUT_MS },
        );
      } catch {
        // Ignore Atuin failures so command execution is never blocked.
      }
    },
  };
}

export default function permissionsExtension(pi: ExtensionAPI) {
  const cwd = process.cwd();
  const operations = createPermissionOperations(createLocalBashOperations(), atuinHooks(pi));

  pi.registerTool(createBashTool(cwd, { operations }));

  console.log(
    `[permissions] Extension loaded. ` +
      `Allow: ${ALLOW_PATTERNS.length}, ` +
      `Deny: ${DENY_PATTERNS.length}, ` +
      `Ask: ${ASK_PATTERNS.length} patterns.`,
  );
}
