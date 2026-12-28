/**
 * Drives the extension itself with a fake pi API, so the wiring is covered:
 * the trip latch, the log prefix, the reset-file channel, and cycle detection.
 * loop.spec.ts covers the counting half; this file covers what index.ts does
 * with it. Run with:
 *
 *   node --test pi/extensions/loop-guard/
 *
 * The extension computes its cache paths at import time, so the temporary
 * XDG_CACHE_HOME is set before the dynamic import and the real log is never
 * touched. node:test gives each file its own process, so the environment
 * change stays inside this one.
 */

import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { before, test } from "node:test";

const cache = mkdtempSync(join(tmpdir(), "loop-guard-wiring-"));
process.env.XDG_CACHE_HOME = cache;

const SESSION_ID = "01a25322-1d57-7529-9559-0aaf50cda345";
const OTHER_SESSION_ID = "00000000-dead-beef-0000-000000000000";
const LOG = join(cache, "harness", "loop-guard.log");
const RESET = join(cache, "harness", "loop-guard.reset");

type Handler = (event: unknown, ctx: unknown) => Promise<unknown>;
type Command = { handler: (args: string, ctx: unknown) => Promise<void> };

const handlers = new Map<string, Handler>();
const commands = new Map<string, Command>();
const calls = { notify: 0, abort: 0, notifyTypes: [] as (string | undefined)[] };
const ctx = {
  sessionManager: { getSessionId: () => SESSION_ID },
  ui: {
    notify: (_message: string, type?: string) => {
      calls.notify += 1;
      calls.notifyTypes.push(type);
    },
  },
  abort: () => void (calls.abort += 1),
  shutdown: () => assert.fail("shutdown is off unless PI_LOOP_GUARD_SHUTDOWN is set"),
};

before(async () => {
  const { default: loopGuard } = await import("./index.ts");
  const pi = {
    on: (event: string, handler: Handler) => void handlers.set(event, handler),
    registerCommand: (name: string, command: Command) => void commands.set(name, command),
  };
  loopGuard(pi as Parameters<typeof loopGuard>[0]);
});

const log = (): string => readFileSync(LOG, "utf8");
const logLines = (): string[] => log().trim().split("\n");
const trips = (): string[] => logLines().filter((line) => line.includes(" trip:"));
const turn = (): Promise<unknown> => handlers.get("turn_start")!({}, ctx);
const call = (command: string): Promise<unknown> =>
  handlers.get("tool_call")!({ toolName: "bash", input: { command } }, ctx);

test("the load line carries the pid and no session id", () => {
  assert.match(logLines()[0], /^\[pid=\d+\] \S+ loop-guard: loaded \(window=10 repeats=5 cycle_period<=4/);
});

test("the turn cap trips once, and later turns stay quiet", async () => {
  for (let i = 0; i < 300; i++) await turn();
  assert.equal(trips().length, 0, "no trip before the cap");

  await turn();
  assert.equal(trips().length, 1, "the 301st turn trips");
  assert.equal(calls.notify, 1, "one notification");
  assert.equal(calls.abort, 1, "one abort");
  assert.equal(calls.notifyTypes[0], "error", "a trip is reported as an error");
  assert.match(trips()[0], /\[pid=\d+ sid=01a25322\]/, "the line names the session");

  for (let i = 0; i < 5; i++) await turn();
  assert.equal(trips().length, 1, "no re-trip on later turns");
  assert.equal(calls.notify, 1, "no second notification");
  assert.equal(calls.abort, 1, "no second abort");
});

test("the trip message names the log, the reset file, and the command", () => {
  assert.ok(trips()[0].includes(LOG), "log path in the message");
  assert.ok(trips()[0].includes(RESET), "reset path in the message");
  assert.match(trips()[0], /\/loop-guard reset/);
});

test("tools stay blocked while tripped", async () => {
  const blocked = (await call("git status")) as { block: boolean; reason: string };
  assert.equal(blocked.block, true);
  assert.match(blocked.reason, /^loop-guard:/);
});

test("a reset file for another session is ignored and left in place", async () => {
  writeFileSync(RESET, OTHER_SESSION_ID);
  await turn();
  const blocked = (await call("git status")) as { block: boolean };
  assert.equal(blocked.block, true, "still tripped");
  assert.ok(existsSync(RESET), "the foreign file is not consumed");
  assert.equal(calls.notify, 1, "a foreign reset says nothing");
});

test("a reset file for this session clears the latch and unlinks itself", async () => {
  writeFileSync(RESET, SESSION_ID);
  await turn();
  assert.ok(!existsSync(RESET), "the matching file is consumed");
  assert.match(log(), /reset applied from/);
  assert.equal(calls.notifyTypes.at(-1), "info", "a reset is reported as info, not as an error");
  assert.equal(await call("git status"), undefined, "tools allowed after reset");
});

test("a repeating 2-cycle trips through the same wiring", async () => {
  let result: unknown;
  for (let i = 0; i < 8 && !result; i++) {
    result = await call(i % 2 === 0 ? "rg needle" : "read needle");
  }
  const reason = (result as { reason: string }).reason;
  assert.match(reason, /period 2/, "the period is reported");
  assert.equal(trips().length, 2, "the cycle trip is logged");
});

test("/loop-guard reset clears the cycle trip too", async () => {
  await commands.get("loop-guard")!.handler("reset", ctx);
  assert.match(log(), /counters reset by \/loop-guard reset/);
  assert.equal(await call("git status"), undefined);
});
