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

/** What a blocked call tells the model, so it can route around the gap. */
export const NO_UI_REASON =
  "not on the allow list, and this session has no UI to ask: add a pattern in " +
  "permissions/policy.json and run `node permissions/gen.mjs --write`, or run it yourself";

export type ToolCallVerdict = { block: true; reason: string } | undefined;

/**
 * The three answers the ask dialog offers. Approving this one command and
 * approving every future command of the same shape are different decisions,
 * so they are different answers.
 */
export type AskChoice = "once" | "always" | "deny";

/**
 * What the `tool_call` handler answers for an ask-level command. `allow` and
 * `deny` never reach it: deny is refused in `exec`, allow needs no question.
 *
 * The answer lives here, not in the handler, so it can be tested without a live
 * pi. The order matters: no UI means nobody could have approved anything, so it
 * is named as the reason even when the choice is a refusal. Escape and anything
 * the dialog did not return map to `deny` at the call site, and every other
 * value that is not an approval is read as a refusal here, so no stray
 * keystroke is a yes.
 */
export function askVerdict(hasUI: boolean, choice: AskChoice | undefined): ToolCallVerdict {
  if (!hasUI) return { block: true, reason: NO_UI_REASON };
  if (choice === "once" || choice === "always") return undefined;
  return { block: true, reason: "denied by the user" };
}

/**
 * Wrap a bash backend so every command is judged before it runs. Deny beats
 * ask beats allow, and the counters are per instance, so a restarted extension
 * starts from zero.
 *
 * An ask-level command runs here as written: the `tool_call` handler already
 * asked. Wrapping it in a `read -p` confirmation instead would be a second ask
 * that nobody can answer — pi's bash backend has no TTY.
 */
export function createPermissionOperations(
  local: BashOperations,
  history: HistoryHooks,
): BashOperations {
  let blockedCount = 0;

  return {
    async exec(command, commandCwd, options) {
      if (permissionLevel(command) === "deny") {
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

      // Record the original command in history.
      const historyId = await history.start(commandCwd, command);
      let exitCode: number | null = null;

      try {
        const result = await local.exec(command, commandCwd, options);
        exitCode = result.exitCode;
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
