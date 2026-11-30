/**
 * Loop guard for pi: stop a session that spins on the same tool call, or that
 * runs past its turn budget.
 *
 * Why this exists: on 2026-11-27 a herdr child (pi, gemini-3-flash-preview) ran
 * the same `grep -n "を紹介\|を解説" …` about 5,500 times and produced 6,289
 * turns in 6h14m. Nothing stopped it — pi has no ceiling on turns or on
 * repeated calls, and a herdr watcher only stops watching when its lifetime
 * runs out; it never touches the child. The end came from a provider error
 * (MALFORMED_FUNCTION_CALL), not from us. Across the other sessions on this
 * machine the longest run of identical calls was 2, so a low threshold costs
 * nothing in normal work.
 *
 * Rules (each overridable by env):
 *   - REPEATS (5) identical calls — same tool, same arguments — among the last
 *     WINDOW (10) tool calls: abort the run and block the call.
 *   - MAX_TURNS (300) turns in this process: abort the run.
 *   - PI_LOOP_GUARD_DISABLE=1 turns the guard off.
 *     PI_LOOP_GUARD_DRY_RUN=1 only logs and notifies, never blocks or aborts.
 *     PI_LOOP_GUARD_SHUTDOWN=1 also quits pi (default: abort the run only).
 *
 * Aborting — not killing the process — is deliberate: the transcript stays
 * readable for the parent, the herdr watcher sees the child go idle, and its
 * `.stalled` note tells the boss. Every hit is appended to
 * $XDG_CACHE_HOME/harness/loop-guard.log.
 *
 * Install: ~/.pi/agent/extensions/loop-guard/{index,loop}.ts (./sync-pi.sh).
 * `/loop-guard` shows the counters, `/loop-guard reset` clears them.
 */

import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { appendFileSync, mkdirSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { RepeatWindow, describeCall, toolSignature } from "./loop.ts";

function countFromEnv(name: string, fallback: number): number {
  const raw = process.env[name];
  if (!raw) return fallback;
  const n = Number.parseInt(raw, 10);
  return Number.isFinite(n) && n > 0 ? n : fallback;
}

function flagFromEnv(name: string): boolean {
  return /^(1|true|yes|on)$/i.test(process.env[name] ?? "");
}

const WINDOW = countFromEnv("PI_LOOP_GUARD_WINDOW", 10);
const REPEATS = countFromEnv("PI_LOOP_GUARD_REPEATS", 5);
const MAX_TURNS = countFromEnv("PI_LOOP_GUARD_MAX_TURNS", 300);
const DISABLED = flagFromEnv("PI_LOOP_GUARD_DISABLE");
const DRY_RUN = flagFromEnv("PI_LOOP_GUARD_DRY_RUN");
const SHUTDOWN = flagFromEnv("PI_LOOP_GUARD_SHUTDOWN");

const LOG = join(
  process.env.XDG_CACHE_HOME || join(homedir(), ".cache"),
  "harness",
  "loop-guard.log",
);

/** Appending to the log must never be the reason the guard misbehaves. */
function guardLog(line: string): void {
  try {
    mkdirSync(dirname(LOG), { recursive: true });
    appendFileSync(LOG, `${new Date().toISOString()} ${line}\n`);
  } catch {
    // ignore: the log is a convenience, the abort is the point
  }
}

function safeNotify(ctx: ExtensionContext, message: string): void {
  try {
    ctx.ui.notify(message, "error");
  } catch {
    // print / RPC mode has no notification surface
  }
}

export default function loopGuard(pi: ExtensionAPI) {
  const window = new RepeatWindow(WINDOW);
  let turns = 0;
  let tripped: string | undefined;

  if (DISABLED) {
    guardLog("loop-guard: disabled by PI_LOOP_GUARD_DISABLE");
    return;
  }
  guardLog(
    `loop-guard: loaded (window=${WINDOW} repeats=${REPEATS} max_turns=${MAX_TURNS}` +
      `${DRY_RUN ? " dry_run" : ""}${SHUTDOWN ? " shutdown" : ""})`,
  );

  /**
   * Record the trip and stop the run. Dry run reports what it would have done
   * and leaves the session alone; otherwise everything after this is blocked,
   * so a model that ignores the abort cannot touch a tool again.
   */
  function stop(reason: string, ctx: ExtensionContext): void {
    guardLog(`trip${DRY_RUN ? " (dry run)" : ""}: ${reason}`);
    safeNotify(ctx, `loop-guard: ${reason}`);
    if (DRY_RUN || tripped) return;
    tripped = reason;
    try {
      ctx.abort();
    } catch {
      // an already-aborted run needs nothing
    }
    if (SHUTDOWN) {
      try {
        ctx.shutdown();
      } catch {
        // print mode exits on its own
      }
    }
  }

  pi.on("session_start", async (event) => {
    guardLog(`loop-guard: session ${event.reason}`);
  });

  pi.on("turn_start", async (_event, ctx) => {
    turns += 1;
    if (turns > MAX_TURNS) {
      stop(`このセッションは ${turns} ターン目に入りました（上限 ${MAX_TURNS}）。ループか長期迷走とみなして止めます。`, ctx);
    }
  });

  pi.on("tool_call", async (event, ctx) => {
    if (tripped) {
      return { block: true, reason: `loop-guard: ${tripped}`, terminate: true };
    }
    const signature = toolSignature(event.toolName, event.input);
    const seen = window.record(signature);
    if (seen < REPEATS) return;
    const call = describeCall(event.toolName, event.input);
    const reason =
      `同じツール呼び出しを直近 ${WINDOW} 回中 ${seen} 回繰り返しました` +
      `（${event.toolName}、${call}）。ループとみなして止めます。`;
    stop(reason, ctx);
    if (DRY_RUN) return;
    return { block: true, reason: `loop-guard: ${reason}`, terminate: true };
  });

  pi.registerCommand("loop-guard", {
    description: "Show the loop-guard counters (or `reset` them)",
    handler: async (args, ctx) => {
      if (args.trim() === "reset") {
        window.reset();
        turns = 0;
        tripped = undefined;
        guardLog("loop-guard: counters reset by /loop-guard reset");
        safeNotify(ctx, "loop-guard: counters reset");
        return;
      }
      const lines = [
        `loop-guard: turns ${turns}/${MAX_TURNS}`,
        `identical calls in the last ${WINDOW}: ` +
          `${window.snapshot().length} recorded`,
        `limit: ${REPEATS} identical calls in ${WINDOW}, ${MAX_TURNS} turns`,
        `tripped: ${tripped ?? "no"}`,
        `log: ${LOG}`,
      ];
      safeNotify(ctx, lines.join("\n"));
    },
  });
}
