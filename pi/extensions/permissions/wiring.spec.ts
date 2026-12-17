/**
 * Tests for what the extension does with a verdict. Run with:
 *
 *   node --test pi/extensions/permissions/wiring.spec.ts
 *
 * match.spec.ts covers the verdict; this file covers what is done with it,
 * against a fake bash backend and fake history hooks. Two branches matter:
 * the deny branch, because pi streams output through `options.onData` and reads
 * only `exitCode`, so a refusal that fills in `stderr` on the return value is
 * silent; and the ask branch, because it is a UI dialog now — an ask-level
 * command must run as written here, or the command would be confirmed once in
 * the dialog and a second time by a `read -p` that has no TTY to read. The
 * dialog's three answers are pinned as the verdict they produce, so the
 * rendering in index.ts is not what these tests depend on.
 *
 * ops.ts imports the pi package for its types only, so this runs under plain
 * `node --test`. index.ts imports it at runtime and needs a live pi.
 */

import assert from "node:assert/strict";
import type { BashOperations } from "@earendil-works/pi-coding-agent";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, test } from "node:test";
import { askVerdict, createPermissionOperations, NO_UI_REASON } from "./ops.ts";
import type { HistoryHooks } from "./ops.ts";

// createPermissionOperations judges every command through match.ts, which reads
// the machine-local allow file on every allow-path verdict. A rule learned on
// this machine would change what these tests see, so read an empty temp file.
const tmpDir = mkdtempSync(join(tmpdir(), "pi-permissions-wiring-"));
process.env.PI_PERMISSIONS_LOCAL_ALLOW = join(tmpDir, "local.allow");
after(() => rmSync(tmpDir, { recursive: true, force: true }));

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

test("an ask-level command runs as written, because the dialog already asked", async () => {
  const { local, ran } = fakeLocal(0);
  const { history, calls } = fakeHistory();
  const ops = createPermissionOperations(local, history);
  const { chunks, onData } = collector();

  const result = await ops.exec("rm /tmp/x", cwd, options(onData));

  assert.equal(result.exitCode, 0);
  assert.deepEqual(ran.map((r) => r.command), ["rm /tmp/x"], "no second confirmation wrapper");
  assert.deepEqual(calls.start, [[cwd, "rm /tmp/x"]], "history keeps the command the user approved");
  assert.equal(chunks.join(""), "local-output");
});

test("an ask-level command is not counted as blocked when it fails", async () => {
  const { local } = fakeLocal(1);
  const { history } = fakeHistory();
  const ops = createPermissionOperations(local, history);
  const { chunks, onData } = collector();

  await ops.exec("rm /tmp/x", cwd, options(onData));
  await ops.exec("sudo true", cwd, options(onData));

  assert.match(chunks.join(""), /Blocked commands so far: 1/);
});

test("an approved ask is no verdict at all", () => {
  assert.equal(askVerdict(true, "once"), undefined);
});

test("Always allow approves this run as well as learning the shape", () => {
  assert.equal(askVerdict(true, "always"), undefined);
});

test("a declined ask blocks without running", () => {
  assert.deepEqual(askVerdict(true, "deny"), { block: true, reason: "denied by the user" });
});

test("a dismissed dialog is a denial, not an approval", () => {
  // Escape returns undefined from ctx.ui.select.
  assert.deepEqual(askVerdict(true, undefined), { block: true, reason: "denied by the user" });
});

test("without a UI the reason names the missing capability, not a refusal", () => {
  assert.deepEqual(askVerdict(false, undefined), { block: true, reason: NO_UI_REASON });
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
