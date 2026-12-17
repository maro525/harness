/**
 * Tests for the learning rule and the machine-local allow layer. Run with:
 *
 *   node --test pi/extensions/permissions/learn.spec.ts
 *
 * match.ts covers the verdict and wiring.spec.ts covers what is done with it.
 * This file covers the seam between them: what "Always allow" writes, and that
 * the written rule is what the next verdict reads. Both halves are pinned
 * through the public surface — judge() and learn() — against a real file in a
 * temporary directory, so a changed file format or a stale read fails here.
 *
 * PI_PERMISSIONS_LOCAL_ALLOW moves the file, which is exactly how a user would
 * point it somewhere else.
 */

import assert from "node:assert/strict";
import type { BashOperations } from "@earendil-works/pi-coding-agent";
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { derivePatterns, INTERPRETER_WORDS, learn } from "./learn.ts";
import { judge } from "./match.ts";
import { askVerdict, createPermissionOperations } from "./ops.ts";

/**
 * Run `body` with PI_PERMISSIONS_LOCAL_ALLOW pointing at a file that does not
 * exist yet, then put the environment back.
 */
async function withLocalFile(body: (path: string) => void | Promise<void>): Promise<void> {
  const dir = mkdtempSync(join(tmpdir(), "pi-permissions-"));
  const path = join(dir, "local.allow");
  const before = process.env.PI_PERMISSIONS_LOCAL_ALLOW;
  process.env.PI_PERMISSIONS_LOCAL_ALLOW = path;
  try {
    await body(path);
  } finally {
    if (before === undefined) delete process.env.PI_PERMISSIONS_LOCAL_ALLOW;
    else process.env.PI_PERMISSIONS_LOCAL_ALLOW = before;
    rmSync(dir, { recursive: true, force: true });
  }
}

function lines(path: string): string[] {
  return readFileSync(path, "utf8")
    .split("\n")
    .map((line) => line.trim())
    .filter((line) => line.length > 0);
}

test("a command that asked stops asking once Always allow learned it", async () => {
  await withLocalFile((path) => {
    const command = "some-unknown-command --dry-run";

    const before = judge(command);
    assert.equal(before.level, "ask");
    assert.deepEqual(before.unallowed, [command], "the whole segment is what failed");

    assert.deepEqual(learn(command, before).learned, ["some-unknown-command **"]);

    // No reload and no restart: the verdict reads the file every time.
    assert.equal(judge(command).level, "allow");
    // The bare form matches too, so the same shape without arguments is covered.
    assert.equal(judge("some-unknown-command").level, "allow");
    // A different program is still not covered.
    assert.equal(judge("another-unknown-command --dry-run").level, "ask");
  });
});

test("an interpreter command keeps its second word, never a bare bash rule", () => {
  assert.ok(INTERPRETER_WORDS.includes("bash"));
  assert.deepEqual(derivePatterns(["bash -c 'rm -rf /'"]), ["bash -c **"]);

  return withLocalFile((path) => {
    const command = "bash -c 'rm -rf /'";
    const verdict = judge(command);
    assert.equal(verdict.level, "ask");

    const { learned } = learn(command, verdict);
    assert.deepEqual(learned, ["bash -c **"]);

    const written = lines(path);
    assert.ok(!written.includes("bash"), "a bare bash rule would run any program");
    assert.ok(!written.includes("bash **"), "a bare bash rule would run any program");
  });
});

test("a deny or an ask stays what it is, whatever the local file says", async () => {
  await withLocalFile((path) => {
    writeFileSync(path, "sudo **\nsudo apt **\nrm **\n");

    assert.equal(judge("sudo apt install x").level, "deny");
    assert.equal(judge("rm /tmp/x").level, "ask");
    // A deny is not a shape to learn from, so it teaches nothing at all.
    assert.deepEqual(judge("sudo apt install x").unallowed, []);
    assert.deepEqual(learn("sudo apt install x", judge("sudo apt install x")).learned, []);
  });
});

test("learning the same rule twice writes it once", async () => {
  await withLocalFile((path) => {
    const command = "some-unknown-command --dry-run";
    const verdict = judge(command);
    assert.equal(verdict.level, "ask");

    assert.equal(learn(command, verdict).learned.length, 1);
    const second = learn(command, verdict);
    assert.deepEqual(second.learned, []);
    assert.match(String(second.reason), /already/);

    const written = lines(path);
    assert.deepEqual(written.filter((line) => line === "some-unknown-command **"), [
      "some-unknown-command **",
    ]);
    assert.equal(written.filter((line) => line.startsWith("# learned")).length, 1);
  });
});

test("an unresolvable command learns nothing and still runs once", async () => {
  await withLocalFile(async (path) => {
    const command = "echo `date`";

    const verdict = judge(command);
    assert.equal(verdict.level, "ask");
    assert.equal(verdict.unresolvable, true);
    assert.deepEqual(verdict.unallowed, []);

    const result = learn(command, verdict);
    assert.deepEqual(result.learned, []);
    assert.match(String(result.reason), /backticks/);
    assert.equal(existsSync(path), false, "nothing is written when nothing can be learned");

    // The user asked for this run, so it runs once; the next one asks again.
    assert.equal(askVerdict(true, "always"), undefined);
    const ran: string[] = [];
    const local: BashOperations = {
      async exec(ranCommand, _cwd, options) {
        ran.push(ranCommand);
        options.onData(Buffer.from("ran"));
        return { exitCode: 0 };
      },
    };
    const ops = createPermissionOperations(local, {
      start: async () => undefined,
      end: async () => undefined,
    });
    const result2 = await ops.exec(command, "/tmp", { onData: () => {} });

    assert.equal(result2.exitCode, 0);
    assert.deepEqual(ran, [command]);
    assert.equal(judge(command).level, "ask", "the next run asks again");
  });
});

test("a loop body is learned by its command, not by its keyword", async () => {
  await withLocalFile(() => {
    const command = "for f in 1; do bash checks/phases.sh; done";

    const verdict = judge(command);
    assert.equal(verdict.level, "ask");
    assert.deepEqual(verdict.unallowed, ["do bash checks/phases.sh"], "raw, keyword included");

    assert.deepEqual(learn(command, verdict).learned, ["bash checks/phases.sh **"]);
    assert.equal(judge(command).level, "allow");
  });
});

test("Always allow on an ask rule writes nothing, because ask beats a learned rule", async () => {
  await withLocalFile((path) => {
    const command = "rm /tmp/x";
    const verdict = judge(command);
    assert.equal(verdict.level, "ask");
    assert.deepEqual(verdict.unallowed, [], "a policy ask is not a missing allow entry");

    const result = learn(command, verdict);
    assert.deepEqual(result.learned, []);
    assert.match(String(result.reason), /ask rule/);
    assert.equal(existsSync(path), false);
    assert.equal(judge(command).level, "ask", "and it still asks next time");
  });
});

test("the learned lines are explained by a comment, and the reader ignores comments and blanks", async () => {
  await withLocalFile((path) => {
    writeFileSync(path, "\n# hand-written rules are fine too\n   \nsome-unknown-command **\n");

    assert.equal(judge("some-unknown-command now").level, "allow");

    const command = "another-unknown-command x";
    learn(command, judge(command));

    assert.match(
      readFileSync(path, "utf8"),
      /^# learned \d{4}-\d{2}-\d{2}T[\d:.]+Z from: another-unknown-command x$/m,
      "the file says when and from what each rule came",
    );
  });
});
