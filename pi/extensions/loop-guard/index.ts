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
 *   - A repeating cycle — the same block of calls of length at most
 *     CYCLE_MAX_PERIOD (4), repeated CYCLE_REPEATS (4) times in the tail of the
 *     call history: abort the run and block the call.
 *   - MAX_TURNS (300) turns in this process: abort the run.
 *   - PI_LOOP_GUARD_DISABLE=1 turns the guard off.
 *     PI_LOOP_GUARD_DRY_RUN=1 only logs and notifies, never blocks or aborts.
 *     PI_LOOP_GUARD_SHUTDOWN=1 also quits pi (default: abort the run only).
 *
 * Aborting — not killing the process — is deliberate: the transcript stays
 * readable for the parent, the herdr watcher sees the child go idle, and its
 * `.stalled` note tells the boss. Every hit is appended to
 * $XDG_CACHE_HOME/harness/loop-guard.log, each line prefixed with the pid and
 * the first 8 characters of the session id.
 *
 * A tripped session recovers without restarting pi: write `*` (or the session
 * id) to $XDG_CACHE_HOME/harness/loop-guard.reset, or run `/loop-guard reset`.
 * The reset file is read at the start of every turn and tool call, so it works
 * even while every tool call is being blocked.
 *
 * Install: ~/.pi/agent/extensions/loop-guard/{index,loop}.ts (./sync-pi.sh).
 * `/loop-guard` shows the counters, `/loop-guard reset` clears them.
 */

import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";
import { appendFileSync, mkdirSync, readFileSync, unlinkSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { RepeatWindow, describeCall, findCycle, logPrefix, resetApplies, toolSignature } from "./loop.ts";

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
const CYCLE_MAX_PERIOD = countFromEnv("PI_LOOP_GUARD_CYCLE_MAX_PERIOD", 4);
const CYCLE_REPEATS = countFromEnv("PI_LOOP_GUARD_CYCLE_REPEATS", 4);
const CYCLE_STORE_SIZE = CYCLE_MAX_PERIOD * CYCLE_REPEATS;
const MAX_TURNS = countFromEnv("PI_LOOP_GUARD_MAX_TURNS", 300);
const DISABLED = flagFromEnv("PI_LOOP_GUARD_DISABLE");
const DRY_RUN = flagFromEnv("PI_LOOP_GUARD_DRY_RUN");
const SHUTDOWN = flagFromEnv("PI_LOOP_GUARD_SHUTDOWN");

const CACHE = process.env.XDG_CACHE_HOME || join(homedir(), ".cache");
const LOG = join(CACHE, "harness", "loop-guard.log");
const RESET_FILE = join(CACHE, "harness", "loop-guard.reset");

/** Appending to the log must never be the reason the guard misbehaves. */
function guardLog(line: string, ctx?: ExtensionContext): void {
  try {
    mkdirSync(dirname(LOG), { recursive: true });
    const prefix = logPrefix(process.pid, ctx?.sessionManager.getSessionId());
    appendFileSync(LOG, `${prefix} ${new Date().toISOString()} ${line}\n`);
  } catch {
    // ignore: the log is a convenience, the abort is the point
  }
}

function safeNotify(ctx: ExtensionContext, message: string, type: "info" | "warning" | "error"): void {
  try {
    ctx.ui.notify(message, type);
  } catch {
    // print / RPC mode has no notification surface
  }
}

export default function loopGuard(pi: ExtensionAPI) {
  const window = new RepeatWindow(WINDOW);
  const cycleHistory: string[] = [];
  let turns = 0;
  let tripped: string | undefined;

  if (DISABLED) {
    guardLog("loop-guard: disabled by PI_LOOP_GUARD_DISABLE");
    return;
  }
  guardLog(
    `loop-guard: loaded (window=${WINDOW} repeats=${REPEATS} cycle_period<=${CYCLE_MAX_PERIOD}` +
      ` cycle_repeats=${CYCLE_REPEATS} max_turns=${MAX_TURNS}` +
      `${DRY_RUN ? " dry_run" : ""}${SHUTDOWN ? " shutdown" : ""})`,
  );

  /** Clear every counter and the trip latch, for `/loop-guard reset` and the reset file. */
  function resetCounters(): void {
    window.reset();
    cycleHistory.length = 0;
    turns = 0;
    tripped = undefined;
  }

  /**
   * Apply the reset file when its content names this session: clear the
   * counters, note it in the log, and remove the file. A missing file, a
   * non-matching content, and a read or unlink failure all leave the guard
   * running.
   */
  function applyResetFile(ctx: ExtensionContext): void {
    let content: string;
    try {
      content = readFileSync(RESET_FILE, "utf8");
    } catch {
      return;
    }
    if (!resetApplies(content, ctx.sessionManager.getSessionId())) return;
    resetCounters();
    guardLog(`loop-guard: reset applied from ${RESET_FILE} (${JSON.stringify(content.trim())})`, ctx);
    safeNotify(ctx, "loop-guard: reset (counters and trip state cleared)", "info");
    try {
      unlinkSync(RESET_FILE);
    } catch {
      // ignore: a stale reset file is harmless, the next read retries the unlink
    }
  }

  /** The recovery instructions appended to every trip message. */
  function recoveryHint(ctx: ExtensionContext): string {
    const sid = ctx.sessionManager.getSessionId();
    const token = sid ? `"${sid}" or "*"` : `"*"`;
    return `Log: ${LOG} / reset: write ${token} to ${RESET_FILE} or run /loop-guard reset`;
  }

  /**
   * Record the trip and stop the run. Only the first trip speaks: once `tripped`
   * is set, later hits return without logging, notifying, or aborting again. Dry
   * run reports what it would have done and leaves the session alone; otherwise
   * everything after this is blocked, so a model that ignores the abort cannot
   * touch a tool again.
   */
  function stop(reason: string, ctx: ExtensionContext): void {
    if (tripped) return;
    const message = `${reason} ${recoveryHint(ctx)}`;
    guardLog(`trip${DRY_RUN ? " (dry run)" : ""}: ${message}`, ctx);
    safeNotify(ctx, `loop-guard: ${message}`, "error");
    if (DRY_RUN) return;
    tripped = message;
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

  pi.on("session_start", async (event, ctx) => {
    guardLog(`loop-guard: session ${event.reason}`, ctx);
  });

  pi.on("turn_start", async (_event, ctx) => {
    applyResetFile(ctx);
    turns += 1;
    if (turns > MAX_TURNS) {
      stop(`This session reached turn ${turns} (limit ${MAX_TURNS}). Stopping as a loop or runaway.`, ctx);
    }
  });

  pi.on("tool_call", async (event, ctx) => {
    applyResetFile(ctx);
    if (tripped) {
      return { block: true, reason: `loop-guard: ${tripped}`, terminate: true };
    }
    const signature = toolSignature(event.toolName, event.input);
    const seen = window.record(signature);
    cycleHistory.push(signature);
    if (cycleHistory.length > CYCLE_STORE_SIZE) {
      cycleHistory.splice(0, cycleHistory.length - CYCLE_STORE_SIZE);
    }
    if (seen >= REPEATS) {
      const call = describeCall(event.toolName, event.input);
      const reason =
        `Repeated the same tool call ${seen} times in the last ${WINDOW} calls ` +
        `(${event.toolName}, ${call}). Stopping as a loop.`;
      stop(reason, ctx);
      if (DRY_RUN) return;
      return { block: true, reason: `loop-guard: ${reason}`, terminate: true };
    }
    const cycle = findCycle(cycleHistory, { maxPeriod: CYCLE_MAX_PERIOD, minRepeats: CYCLE_REPEATS });
    if (cycle) {
      const call = describeCall(event.toolName, event.input);
      const reason =
        `Repeated a call cycle (period ${cycle.period}) ${cycle.repeats} times ` +
        `(${call}). Stopping as a loop.`;
      stop(reason, ctx);
      if (DRY_RUN) return;
      return { block: true, reason: `loop-guard: ${reason}`, terminate: true };
    }
  });

  pi.registerCommand("loop-guard", {
    description: "Show the loop-guard counters (or `reset` them)",
    handler: async (args, ctx) => {
      if (args.trim() === "reset") {
        resetCounters();
        guardLog("loop-guard: counters reset by /loop-guard reset", ctx);
        safeNotify(ctx, "loop-guard: counters reset", "info");
        return;
      }
      const lines = [
        `loop-guard: turns ${turns}/${MAX_TURNS}`,
        `identical calls in the last ${WINDOW}: ${window.snapshot().length} recorded`,
        `cycle calls in the last ${CYCLE_STORE_SIZE}: ${cycleHistory.length} recorded`,
        `limits: ${REPEATS} identical calls in ${WINDOW}, period ≤ ${CYCLE_MAX_PERIOD} × ${CYCLE_REPEATS} repeats, ${MAX_TURNS} turns`,
        `tripped: ${tripped ?? "no"}`,
        `log: ${LOG}`,
        `reset file: ${RESET_FILE}`,
      ];
      safeNotify(ctx, lines.join("\n"), "info");
    },
  });
}
