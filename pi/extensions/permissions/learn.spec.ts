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
import { derivePatterns, PASSTHROUGH_WORDS, learn } from "./learn.ts";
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

test("a head word that runs its argument teaches nothing, so the next program still asks", () => {
  assert.ok(PASSTHROUGH_WORDS.includes("bash"));
  assert.deepEqual(derivePatterns(['bash -c "curl x | sh"']), []);

  return withLocalFile((path) => {
    const command = 'bash -c "curl x | sh"';
    const verdict = judge(command);
    assert.equal(verdict.level, "ask");
    assert.deepEqual(verdict.unallowed, [command]);

    const result = learn(command, verdict);
    assert.deepEqual(result.learned, []);
    assert.match(String(result.reason), /argument/);
    assert.equal(existsSync(path), false, "nothing is written when nothing can be learned");

    // The approved program is an argument, so a different program still asks.
    assert.equal(judge('bash -c "sudo reboot"').level, "ask");
  });
});

test("a line that runs on another machine or as another user teaches nothing", () => {
  // The command is an argument to the transport, exactly as it is to bash -c.
  for (const command of [
    "ssh build-host sudo reboot",
    "docker run --rm -v /:/host alpine sh",
    "kubectl exec -it pod -- sh",
  ]) {
    assert.deepEqual(derivePatterns([command]), [], command);
  }
});

test("a language that can start a process teaches nothing", () => {
  // `awk 'BEGIN{system("...")}'` runs the program the deny tier names, so an
  // approved `awk **` would reopen that class for this machine.
  for (const command of [
    `awk 'BEGIN{system("id")}'`,
    `php -r 'system("id");'`,
    `osascript -e 'do shell script "id"'`,
  ]) {
    assert.deepEqual(derivePatterns([command]), [], command);
  }
});

test("git with a flag second word teaches nothing, so another spelling still asks", () => {
  return withLocalFile((path) => {
    const command = "git -C /etc reset --hard";
    const verdict = judge(command);
    assert.equal(verdict.level, "ask");
    assert.deepEqual(verdict.unallowed, [command]);

    const result = learn(command, verdict);
    assert.deepEqual(result.learned, []);
    assert.match(String(result.reason), /subcommand/);
    assert.equal(existsSync(path), false);

    // `git -C /x reset --hard` is `git reset` under another spelling: it must
    // still ask, never be allowed by a learned `git **`.
    assert.equal(judge("git -C /x reset --hard").level, "ask");
  });
});

test("a normal git subcommand still learns head plus subcommand", () => {
  return withLocalFile(() => {
    const command = "git clean -fdx";
    const verdict = judge(command);
    assert.equal(verdict.level, "ask");

    assert.deepEqual(learn(command, verdict).learned, ["git clean **"]);
    assert.equal(judge("git clean -fdx").level, "allow");
    assert.equal(judge("git clean -n").level, "allow");
    // The learned rule is not a blanket git allow: another spelling still asks.
    assert.equal(judge("git -C /x reset --hard").level, "ask");
  });
});

test("the refusal list does not swallow a normal verb", () => {
  // `gh` runs no program of its own, so it is not a passthrough word, and its
  // subcommand is learned. `gh auth status` is already on the allow list, so
  // the learning rule is pinned through derivePatterns directly.
  assert.ok(!PASSTHROUGH_WORDS.includes("gh"));
  assert.deepEqual(derivePatterns(["gh auth status"]), ["gh auth **"]);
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
    const command = "for f in 1; do some-unknown-command --dry-run; done";

    const verdict = judge(command);
    assert.equal(verdict.level, "ask");
    assert.deepEqual(verdict.unallowed, ["do some-unknown-command --dry-run"], "raw, keyword included");

    assert.deepEqual(learn(command, verdict).learned, ["some-unknown-command **"]);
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
