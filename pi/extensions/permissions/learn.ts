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
 * First words that run whatever they are given. For these the pattern keeps the
 * second word, because `bash **` would let one approval run any program.
 */
export const INTERPRETER_WORDS: readonly string[] = [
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

/**
 * One pattern per failing segment: its first word, or its first two for a word
 * that runs whatever it is given. The trailing `**` lets the same shape carry
 * other arguments, which is the point of "Always allow"; match.ts also matches
 * the bare form, so a segment with no arguments is covered as well.
 */
export function derivePatterns(unallowed: string[]): string[] {
  const patterns: string[] = [];
  for (const segment of unallowed) {
    // The keyword is not part of the command, so it is not part of the pattern:
    // a loop body teaches `bash checks/phases.sh **`, never `do bash ...`.
    const parts = words(stripControlKeyword(segment));
    const head = parts[0];
    if (head === undefined) continue;
    const take = INTERPRETER_WORDS.includes(head) ? 2 : 1;
    const fixed = parts.slice(0, take);
    if (fixed.length < take) continue;
    if (!fixed.every(isPlainWord)) continue;
    const pattern = `${fixed.join(" ")} **`;
    if (!patterns.includes(pattern)) patterns.push(pattern);
  }
  return patterns;
}

/**
 * True when a line already in the file allows everything `pattern` would: the
 * same words, or a shorter head ending in `**`, so `bash **` covers
 * `bash -c **` and a second approval writes nothing.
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
    return {
      learned: [],
      reason: "none of its commands starts with a word that makes a safe pattern",
    };
  }
  const learned = appendLearned(patterns, command);
  if (learned.length === 0) {
    return { learned: [], reason: "the rule is already in the local allow list" };
  }
  return { learned };
}
