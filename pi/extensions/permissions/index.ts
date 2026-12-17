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
 * is covered by wiring.spec.ts; learn.ts turns an "Always allow" answer into a
 * line in the machine-local local.allow file, beside these, so a rule learned
 * from the dialog survives the regeneration of match.ts.
 *
 * For Atuin tracking, run once:
 *   atuin hook install pi
 *
 * Then restart pi or run /reload.
 */

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import {
  createBashTool,
  createLocalBashOperations,
  isToolCallEventType,
} from "@earendil-works/pi-coding-agent";
import { ALLOW_PATTERNS, ASK_PATTERNS, DENY_PATTERNS, judge } from "./match.ts";
import { learn } from "./learn.ts";
import { askVerdict, createPermissionOperations } from "./ops.ts";
import type { AskChoice, HistoryHooks } from "./ops.ts";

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

  // The ask level is a dialog, not a shell prompt. pi's bash backend has no TTY,
  // so a `read -p` wrapper takes EOF and refuses every command — an ask that can
  // never be approved is a silent capability loss. Ask in the UI instead, before
  // the command runs, and let ops.ts run what the user approved. With no UI
  // (print mode, JSON mode) there is nobody to ask, so the call is blocked.
  //
  // Three answers, because "allow this one" and "stop asking for this shape" are
  // different decisions. Escape and every unrecognised value mean deny: a
  // single keystroke must never hand over execution.
  pi.on("tool_call", async (event, ctx) => {
    if (!isToolCallEventType("bash", event)) return;
    const command = event.input.command;
    const verdict = judge(command);
    if (verdict.level !== "ask") return;
    if (!ctx.hasUI) return askVerdict(false, undefined);

    const picked = await ctx.ui.select(
      `Allow this command?\n\n${command}`,
      ["Allow once", "Always allow", "Deny"],
      { blockedKind: "permission" },
    );
    const choice: AskChoice =
      picked === "Always allow" ? "always" : picked === "Allow once" ? "once" : "deny";

    if (choice === "always") {
      // The rule goes into the machine-local file, which match.ts re-reads on
      // the next verdict, so the approval sticks for this session and later
      // ones. A deny or ask entry still wins, and a command nothing can be
      // learned from is allowed once with the reason said out loud.
      const result = learn(command, verdict);
      if (result.learned.length === 0) {
        ctx.ui.notify(`Nothing learned (${result.reason}). Allowed this once.`, "warning");
      } else {
        const learned = result.learned.join(", ");
        const sticks = judge(command).level === "allow";
        ctx.ui.notify(
          sticks
            ? `Learned: ${learned}`
            : `Learned ${learned}, but an ask rule still applies, so it will ask again.`,
          sticks ? "info" : "warning",
        );
      }
    }

    return askVerdict(true, choice);
  });

  pi.registerTool(createBashTool(cwd, { operations }));

  console.log(
    `[permissions] Extension loaded. ` +
      `Allow: ${ALLOW_PATTERNS.length}, ` +
      `Deny: ${DENY_PATTERNS.length}, ` +
      `Ask: ${ASK_PATTERNS.length} patterns.`,
  );
}
