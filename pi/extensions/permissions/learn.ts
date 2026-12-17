/**
 * The learning half of the pi permissions extension — no pi import, so it can
 * be tested without a session (see learn.spec.ts).
 *
 * "Always allow" turns the segments that failed the allow list into glob lines
 * in the machine-local allow file. match.ts re-reads that file on every
 * verdict, so the rule applies from the next command on, with no reload.
 *
 * The file is machine-local on purpose: match.ts is generated from
 * permissions/policy.json, so a learned rule cannot live there.
 */

import { appendFileSync, mkdirSync } from "node:fs";
import { dirname } from "node:path";
import { localAllowLines, localAllowPath, readLocalAllow, stripControlKeyword } from "./match.ts";
import type { Verdict } from "./match.ts";

/**
 * Head words that pass the rest of the line to another command. No pattern over
 * the first words of such a segment can describe what the user approved, because
 * the approved program is an argument: the second word of `bash -c` is the flag,
 * and the program lands at word three, inside `**`. "Always allow" therefore
 * teaches nothing for these.
 */
export const PASSTHROUGH_WORDS: readonly string[] = [
  "bash",
  "sh",
  "zsh",
  "dash",
  "ksh",
  "ash",
  "eval",
  "exec",
  "env",
  "node",
  "nodejs",
  "bun",
  "deno",
  "python",
  "python3",
  "perl",
  "ruby",
  "command",
  "xargs",
  "timeout",
  "nohup",
  "nice",
  "ionice",
  "stdbuf",
  "setsid",
  "watch",
  // Another machine or another privilege boundary: the rest of the line is the
  // program there, not here, so the same argument applies.
  "ssh",
  "su",
  "doas",
  "runuser",
  "nsenter",
  "chroot",
  "docker",
  "podman",
  "kubectl",
  // A language whose one-liner can start a process: `awk 'BEGIN{system("...")}'`
  // runs the program the deny tier names, so an approved `awk **` reopens it.
  "awk",
  "php",
  "lua",
  "tclsh",
  "osascript",
  "pwsh",
  "powershell",
  "cmd",
];

function words(segment: string): string[] {
  return segment.split(/\s+/).filter((w) => w.length > 0);
}

/**
 * A word that carries into the glob file as a literal. A glob character,
 * a quote or a backslash would make the written line mean something other
 * than the command the user approved.
 */
function isPlainWord(word: string): boolean {
  return word.length > 0 && !/[*?'"`\\#]/.test(word);
}

/** A word that starts with `-` is a flag, not a subcommand. */
function isFlag(word: string): boolean {
  return word.startsWith("-");
}

/**
 * The pattern one segment teaches, or why it teaches nothing. Exactly one of
 * `pattern` and `refusal` is set: a segment either becomes a rule worth
 * remembering, or "Always allow" runs it once and reports the reason.
 */
function segmentPattern(segment: string): { pattern?: string; refusal?: string } {
  // The keyword is not part of the command, so it is not part of the pattern:
  // a loop body teaches `some-tool **`, never `do some-tool ...`.
  const parts = words(stripControlKeyword(segment));
  const head = parts[0];
  if (head === undefined) return { refusal: "it has no command word" };

  // A head word that passes the rest of the line to another command teaches
  // nothing: no pattern over the first words of such a segment can describe
  // what the user approved, because the approved program is an argument.
  if (PASSTHROUGH_WORDS.includes(head)) {
    return {
      refusal:
        "no pattern over its first words can describe what was approved, " +
        "because the approved program is an argument",
    };
  }

  // `git` with a flag second word teaches nothing. `git -C <path> reset` puts
  // the subcommand at word three, so a one-word rule would cover `git reset`
  // through another spelling — and every other git subcommand.
  if (head === "git" && parts[1] !== undefined && isFlag(parts[1])) {
    return {
      refusal:
        "the git subcommand is not the second word, so a one-word rule " +
        "would cover every git subcommand",
    };
  }

  // Otherwise keep the head, plus its subcommand when the second word is one:
  // `git clean -fdx` teaches `git clean **` and `gh auth status` teaches
  // `gh auth **`. A flag or quoted second word is dropped, so
  // `some-tool --dry-run` still teaches `some-tool **`.
  const take = parts[1] !== undefined && !isFlag(parts[1]) && isPlainWord(parts[1]) ? 2 : 1;
  const fixed = parts.slice(0, take);
  if (!fixed.every(isPlainWord)) {
    return { refusal: "none of its commands starts with a word that makes a safe pattern" };
  }
  return { pattern: `${fixed.join(" ")} **` };
}

/**
 * One pattern per failing segment. The trailing `**` lets the same shape carry
 * other arguments, which is the point of "Always allow"; match.ts also matches
 * the bare form, so a segment with no arguments is covered as well.
 */
export function derivePatterns(unallowed: string[]): string[] {
  const patterns: string[] = [];
  for (const segment of unallowed) {
    const { pattern } = segmentPattern(segment);
    if (pattern !== undefined && !patterns.includes(pattern)) patterns.push(pattern);
  }
  return patterns;
}

/**
 * Why "Always allow" learned nothing from these segments, for the dialog to say
 * out loud. The first segment that can name a reason speaks for the line.
 */
function refusalReason(unallowed: string[]): string {
  for (const segment of unallowed) {
    const { refusal } = segmentPattern(segment);
    if (refusal !== undefined) return refusal;
  }
  return "none of its commands starts with a word that makes a safe pattern";
}

/**
 * True when a line already in the file allows everything `pattern` would: the
 * same words, or a shorter head ending in `**`, so `some-tool **` covers
 * `some-tool sub **` and a second approval writes nothing.
 */
function covers(line: string, pattern: string): boolean {
  const existing = words(line);
  const candidate = words(pattern);
  if (existing.length === 0) return false;
  if (existing[existing.length - 1] !== "**") return existing.join(" ") === candidate.join(" ");
  const head = existing.slice(0, -1);
  if (head.length > candidate.length) return false;
  return head.every((word, i) => word === candidate[i]);
}

/**
 * The one line that makes the file explain itself: when, and from which
 * command the rules under it came. First line only, shortened, because a
 * heredoc body has no place in a comment.
 */
function commentLine(command: string): string {
  const first = command.split("\n")[0].trim();
  const short = first.length > 80 ? `${first.slice(0, 77)}...` : first;
  return `# learned ${new Date().toISOString()} from: ${short}`;
}

/**
 * Append the patterns the file does not already cover. Returns the patterns
 * actually written, so a caller can tell the user what changed.
 */
export function appendLearned(patterns: string[], command: string): string[] {
  const existing = readLocalAllow();
  const known = localAllowLines(existing);
  const fresh = patterns.filter((pattern) => !known.some((line) => covers(line, pattern)));
  if (fresh.length === 0) return [];

  const path = localAllowPath();
  mkdirSync(dirname(path), { recursive: true });
  const separator = existing.length > 0 && !existing.endsWith("\n") ? "\n" : "";
  appendFileSync(path, `${separator}${commentLine(command)}\n${fresh.join("\n")}\n`);
  return fresh;
}

/** What "Always allow" managed to add, or why it could not add anything. */
export type LearnResult = { learned: string[]; reason?: string };

/**
 * What "Always allow" can learn from one verdict. `reason` is set when nothing
 * could be learned, so the dialog says why instead of failing silently.
 */
export function learn(command: string, verdict: Verdict): LearnResult {
  if (verdict.unresolvable) {
    return {
      learned: [],
      reason:
        "the command has command substitution, backticks or an unterminated quote, " +
        "so its parts cannot be separated",
    };
  }
  if (verdict.unallowed.length === 0) {
    // An ask that came from an ask pattern, not from a missing allow entry:
    // a learned rule could never help, because ask beats the local layer.
    return {
      learned: [],
      reason: "an ask rule covers this command, and a learned rule cannot override it",
    };
  }
  const patterns = derivePatterns(verdict.unallowed);
  if (patterns.length === 0) {
    return { learned: [], reason: refusalReason(verdict.unallowed) };
  }
  const learned = appendLearned(patterns, command);
  if (learned.length === 0) {
    return { learned: [], reason: "the rule is already in the local allow list" };
  }
  return { learned };
}
