/**
 * The gate half of the permissions extension — the verdict from match.ts,
 * applied to a bash backend. No runtime pi import, so a test can drive it
 * without a session (see wiring.spec.ts).
 *
 * pi reads only `exitCode` from `BashOperations.exec` and streams everything
 * else through `options.onData`, so a refusal must push its message there. A
 * message left on the return value is never shown.
 */

import type { BashOperations } from "@earendil-works/pi-coding-agent";
import { permissionLevel } from "./match.ts";

/** Where a command is recorded once it is about to run, and how it ended. */
export type HistoryHooks = {
  start: (cwd: string, command: string) => Promise<string | undefined>;
  end: (historyId: string, cwd: string, exitCode: number) => Promise<void>;
};

/**
 * Build an interactive confirmation bash command.
 * Shows the original command and waits for user input.
 */
export function confirmationScript(cmd: string): string {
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

/**
 * Wrap a bash backend so every command is judged before it runs. Deny beats
 * ask beats allow, and the counters are per instance, so a restarted extension
 * starts from zero.
 */
export function createPermissionOperations(
  local: BashOperations,
  history: HistoryHooks,
): BashOperations {
  let blockedCount = 0;

  return {
    async exec(command, commandCwd, options) {
      const level = permissionLevel(command);

      if (level === "deny") {
        blockedCount += 1;
        options.onData(
          Buffer.from(
            `🚫 PERMISSION DENIED: "${command}"\n` +
              `This command matches a deny pattern and was blocked.\n` +
              `Blocked commands so far: ${blockedCount}\n`,
          ),
        );
        return { exitCode: 1 };
      }

      const effectiveCommand = level === "ask" ? confirmationScript(command) : command;

      // Record the original command in history (not the wrapper).
      const historyId = await history.start(commandCwd, command);
      let exitCode: number | null = null;

      try {
        const result = await local.exec(effectiveCommand, commandCwd, options);
        exitCode = result.exitCode;
        if (level === "ask" && result.exitCode !== 0) blockedCount += 1;
        return result;
      } finally {
        if (historyId) {
          await history.end(
            historyId,
            commandCwd,
            exitCode ?? (options.signal?.aborted ? 130 : 1),
          );
        }
      }
    },
  };
}
