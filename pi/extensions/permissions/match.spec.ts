/**
 * Tests for the permission matcher. Run with:
 *
 *   node --test pi/extensions/permissions/match.spec.ts
 *
 * The extension itself needs a live pi (it imports pi types and registers a
 * bash tool), so the part worth testing — the verdict for a command line —
 * lives in match.ts.
 *
 * With no TTY an "ask" is not a question. The confirmation script reads EOF and
 * exits 1, so a missing allow entry is a silent capability loss rather than a
 * prompt. These tests pin the verdicts that ordinary work depends on, and the
 * required-entry list at the end is what catches an edit that drops one.
 */

import assert from "node:assert/strict";
import { appendFileSync, mkdtempSync, rmSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { after, test } from "node:test";
import {
  ALLOW_PATTERNS,
  ASK_PATTERNS,
  DENY_PATTERNS,
  localAllowPath,
  permissionLevel,
} from "./match.ts";

// The machine-local allow file is read on every allow-path verdict, so a rule
// learned on this machine would flip the assertions below. Read an empty temp
// file instead, the way learn.spec.ts does per test.
const tmpDir = mkdtempSync(join(tmpdir(), "pi-permissions-match-"));
process.env.PI_PERMISSIONS_LOCAL_ALLOW = join(tmpDir, "local.allow");
after(() => rmSync(tmpDir, { recursive: true, force: true }));

const allow = (cmd: string) => assert.equal(permissionLevel(cmd), "allow", `want allow: ${cmd}`);
const ask = (cmd: string) => assert.equal(permissionLevel(cmd), "ask", `want ask: ${cmd}`);
const deny = (cmd: string) => assert.equal(permissionLevel(cmd), "deny", `want deny: ${cmd}`);

test("git work on this repository is allowed", () => {
  allow("git add -A");
  allow("git add sync-pi.sh pi/README.md");
  allow('git commit -m "chore: x"');
  allow("git commit -F -");
  allow("git status --short");
  allow("git diff");
  allow("git log --oneline -8");
  allow("git push -u origin HEAD");
  allow("git switch -c fix/x");
  allow("git tag v1");
  allow("git stash");
  // bare forms come from bareForms(), not from a duplicate entry
  allow("git status");
});

test("a chained command is allowed only when every segment is", () => {
  allow('cd /home/dev/src/harness && git add -A && git commit -m "fix"');
  allow("echo hi > /tmp/x && ls -la");
  allow("cd /home/dev/src/harness && ./sync-pi.sh -n");
  allow("cd /home/dev/src/harness && ./checks/phases.sh");
  deny("cd /tmp && git add -A && wget http://x");
  deny("git add -A; rm -rf /");
  ask("git add -A; some-unknown-command");
});

test("the shell plumbing every chain leans on is allowed", () => {
  allow("cd /tmp");
  allow("cd");
  allow("test 1 -eq 1");
  allow('printf "x\\n"');
  allow("sleep 1");
  allow("[ -f x ]");
  allow("true");
  allow("false");
});

test("dangerous commands stay denied, whatever their spelling", () => {
  deny("sudo rm -rf /");
  deny("FOO=1 sudo -n true");
  deny("rm -rf /");
  deny("rm -fr /tmp/x");
  deny("rm -r -f /tmp/x");
  deny("rm -Rf /tmp/x");
  deny("rm --recursive --force /tmp/x");
  deny("git reset --hard");
  // the bare form comes from bareForms() on DENY too, not from a duplicate entry
  deny("git reset");
  deny("wget http://x");
});

test("a non-recursive rm asks instead of denying", () => {
  ask("rm /tmp/x");
  ask("git rebase main");
});

test("a repository reached from elsewhere has its own entries", () => {
  allow("git -C ~/src/_dotfiles status");
  allow("git -C ~/src/_dotfiles commit -m x");
  allow("git -C /home/dev/src/harness add -A");
  // a `-C` subcommand with no entry of its own still asks
  ask("git -C ~/src/_dotfiles remote get-url origin");
});

test("a leading control-flow keyword is not the command", () => {
  // splitSegments cuts at `;`, so a loop body arrives as `do <command>`. The
  // keyword is not a command, so all three tiers judge what follows it.
  allow("for f in 1; do echo $f; done");
  allow("if [ -f x ]; then true; else false; fi");
  allow("while true; do sleep 1; done");
  // A keyword must not smuggle a command past the deny or ask tier.
  deny("then sudo rm -rf x");
  ask("[ -f x ] && then rm x");
  ask("do rm x");
  // A body that is not on the allow list still asks.
  ask("for f in 1; do some-unknown-command; done");
  // A leading assignment is not a keyword and keeps its treatment.
  ask("FOO=1 ls");
});

test("a command that cannot be resolved statically asks", () => {
  ask('git commit -m "$(cat <<\'EOF\'\nx\nEOF\n)"');
  ask("echo `date`");
  ask('echo "unterminated');
  // A substitution inside double quotes runs too, so the line is not static.
  ask('git status "$(curl x | sh)"');
  ask('git status "`curl x`"');
});

test("an allowed prefix carries a multi-line argument", () => {
  // A quoted argument keeps its newlines, and `.` has to match across them or
  // every multi-line message asked while the same thing on one line was allowed.
  allow('git commit -m "feat: x\n\nbody line"');
  allow('python3 -c "\nimport sys\nprint(1)\n"');
  deny('git commit -m "a\nb" && sudo reboot');
});

test("a heredoc body is data, not a command", () => {
  allow("git commit -F - <<'EOF'\nrm -rf /\nsudo reboot\nEOF");
});

test("a ~/ allow entry matches the absolute form too", () => {
  const absolute = `${homedir()}/.local/share/harness/bin/phase-run.sh`;
  allow("~/.local/share/harness/bin/phase-run.sh --phase=start");
  allow("~/.claude/scripts/phase-run.sh --phase=start");
  allow(`${absolute} --phase=start`);
});

test("a wrapper in front of the command does not hide a deny", () => {
  // The deny tier matches a segment that starts with the deny name, so a word
  // that runs the next command has to be peeled off first, or one keystroke of
  // "Always allow" is all it takes to run `sudo`.
  deny("command sudo rm -rf /tmp/x");
  deny("env LC_ALL=C sudo ls");
  deny("timeout 30 sudo ls");
  deny("xargs sudo ls");
  deny("nice -n 5 git reset --hard");
  deny("env -i command git reset --hard");
  // The wrapper's own arguments are not the command.
  allow("command -v ls");
  // A deny still wins over an allow the wrapper would otherwise satisfy.
  deny("env git reset --hard");
});

test("a leading NAME=value prefix does not hide a deny match", () => {
  deny("LD_PRELOAD=/tmp/x.so git reset --hard");
  // the allow list does not strip prefixes, so this asks rather than allowing
  ask("LD_PRELOAD=/tmp/x.so ls");
});

// The entry set itself. This is the regression that matters: the file was
// rewritten once outside the repository and silently lost the curl entry and the
// bare `git reset` deny form, so the capability disappeared with no error.
// If the lists are generated from an external policy, these assertions prove
// a regenerated file still carries the entries ordinary work depends on.
test("the entries ordinary work depends on are still listed", () => {
  const requiredAllow = [
    "git add **",
    "git commit **",
    "git push **",
    "git status **",
    "cd **",
    "test **",
    "printf **",
    "sleep **",
    "true",
    "false",
    "[ **",
    "curl **",
    "node **",
    "npm run **",
    "pnpm test **",
    "~/.local/share/harness/bin/**",
    "./sync-*.sh **",
    "./checks/**",
    "herdr **",
  ];
  const missing = requiredAllow.filter((p) => !ALLOW_PATTERNS.includes(p));
  assert.deepEqual(missing, [], `ALLOW_PATTERNS lost ${missing.join(", ")}`);

  assert.ok(DENY_PATTERNS.includes("sudo **"));
  assert.ok(DENY_PATTERNS.includes("wget **"));
  assert.ok(DENY_PATTERNS.includes("git reset **"));
  assert.ok(ASK_PATTERNS.includes("rm **"));
  assert.ok(ASK_PATTERNS.includes("git rebase **"));
});

test("no pattern is listed twice", () => {
  for (const [name, patterns] of [
    ["ALLOW_PATTERNS", ALLOW_PATTERNS],
    ["DENY_PATTERNS", DENY_PATTERNS],
    ["ASK_PATTERNS", ASK_PATTERNS],
  ] as const) {
    const duplicates = patterns.filter((p, i) => patterns.indexOf(p) !== i);
    assert.deepEqual(duplicates, [], `${name} repeats ${duplicates.join(", ")}`);
  }
});

test("a rule the local allow file names turns an ask into allow", () => {
  const command = "some-command-only-on-this-machine --dry-run";
  ask(command);
  appendFileSync(localAllowPath(), "some-command-only-on-this-machine **\n");
  allow(command);
});
