/**
 * Tests for what the extension does with a verdict. Run with:
 *
 *   node --test pi/extensions/permissions/wiring.spec.ts
 *
 * match.spec.ts covers the verdict; this file covers the three branches that
 * act on it, against a fake bash backend and fake history hooks. The deny
 * branch is the one worth having: pi streams output through `options.onData`
 * and reads only `exitCode` from the result, so a refusal that fills in
 * `stderr` on the return value is silent. Nothing else would notice.
 *
 * ops.ts imports the pi package for its types only, so this runs under plain
 * `node --test`. index.ts imports it at runtime and needs a live pi.
 */

import assert from "node:assert/strict";
import type { BashOperations } from "@earendil-works/pi-coding-agent";
import { test } from "node:test";
import { createPermissionOperations } from "./ops.ts";
import type { HistoryHooks } from "./ops.ts";

type Recorded = { command: string; output: string };

function fakeLocal(exitCode = 0) {
  const ran: Recorded[] = [];
  const local: BashOperations = {
    async exec(command, _cwd, options) {
      ran.push({ command, output: "local-output" });
      options.onData(Buffer.from("local-output"));
      return { exitCode };
    },
  };
  return { local, ran };
}

function fakeHistory() {
  const calls: { start: [string, string][]; end: [string, string, number][] } = { start: [], end: [] };
  const history: HistoryHooks = {
    async start(cwd, command) {
      calls.start.push([cwd, command]);
      return "h1";
    },
    async end(historyId, cwd, exitCode) {
      calls.end.push([historyId, cwd, exitCode]);
    },
  };
  return { history, calls };
}

function collector() {
  const chunks: string[] = [];
  return { chunks, onData: (data: Buffer) => void chunks.push(data.toString()) };
}

const cwd = "/home/dev/src/harness";
const options = (onData: (data: Buffer) => void) => ({ onData });

test("a denied command never reaches bash, and says so", async () => {
  const { local, ran } = fakeLocal();
  const { history, calls } = fakeHistory();
  const ops = createPermissionOperations(local, history);
  const { chunks, onData } = collector();

  const result = await ops.exec("wget --version", cwd, options(onData));

  assert.equal(result.exitCode, 1);
  assert.deepEqual(ran, [], "the denied command must not run");
  assert.deepEqual(calls.start, [], "a refused command is not recorded in history");
  const said = chunks.join("");
  assert.match(said, /PERMISSION DENIED/);
  assert.match(said, /wget --version/);
});

test("the refusal counter is per extension instance", async () => {
  const { local } = fakeLocal();
  const { history } = fakeHistory();
  const ops = createPermissionOperations(local, history);
  const { chunks, onData } = collector();

  await ops.exec("sudo true", cwd, options(onData));
  await ops.exec("wget http://x", cwd, options(onData));

  assert.match(chunks.join(""), /Blocked commands so far: 2/);
});

test("an allowed command runs exactly as written and is recorded", async () => {
  const { local, ran } = fakeLocal(0);
  const { history, calls } = fakeHistory();
  const ops = createPermissionOperations(local, history);
  const { chunks, onData } = collector();

  const result = await ops.exec("git status --short", cwd, options(onData));

  assert.equal(result.exitCode, 0);
  assert.deepEqual(ran.map((r) => r.command), ["git status --short"]);
  assert.deepEqual(calls.start, [[cwd, "git status --short"]]);
  assert.deepEqual(calls.end, [["h1", cwd, 0]]);
  assert.equal(chunks.join(""), "local-output");
});

test("an unresolved command is wrapped in the confirmation, not run bare", async () => {
  const { local, ran } = fakeLocal(1);
  const { history, calls } = fakeHistory();
  const ops = createPermissionOperations(local, history);
  const { chunks, onData } = collector();

  const result = await ops.exec("rm /tmp/x", cwd, options(onData));

  const [wrapper] = ran.map((r) => r.command);
  assert.equal(ran.length, 1);
  assert.match(wrapper, /PERMISSION CHECK/);
  assert.match(wrapper, /read -p/);
  // the original command travels base64-encoded, so quoting cannot break it
  assert.ok(wrapper.includes(Buffer.from("rm /tmp/x").toString("base64")));
  // history keeps the command the user asked for, not the wrapper
  assert.deepEqual(calls.start, [[cwd, "rm /tmp/x"]]);
  assert.equal(result.exitCode, 1);
  assert.deepEqual(calls.end, [["h1", cwd, 1]]);
});

test("history is skipped when the recorder hands back no id", async () => {
  const { local } = fakeLocal();
  const history: HistoryHooks = {
    start: async () => undefined,
    end: async () => assert.fail("end must not be called without an id"),
  };
  const ops = createPermissionOperations(local, history);
  const { onData } = collector();

  const result = await ops.exec("git add -A", cwd, options(onData));
  assert.equal(result.exitCode, 0);
});
