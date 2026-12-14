/**
 * The matching half of the pi permissions extension — no pi imports, so it can
 * be tested without a session (see match.spec.ts).
 *
 * A command line is split into the simple commands it actually runs, and each
 * one is judged on its own. Deny beats ask beats allow, so a chained command is
 * only allowed when every part of it is.
 *
 * With no TTY an "ask" is not a question, it is a failure: the confirmation
 * script reads EOF and exits 1. A missing allow pattern is therefore a silent
 * capability loss, which is why match.spec.ts pins the verdicts.
 */

import { homedir } from "node:os";

// ─── Pattern Lists (port of claude/settings.json permissions) ────────────────

/**
 * Patterns that are ALWAYS allowed (no prompt).
 * Uses glob-like syntax: * = any chars, ** = any path segments.
 */
export const ALLOW_PATTERNS = [
  // Version / info
  "* --version",
  "df **",
  "du **",
  "env",
  "file **",
  "id",
  "printenv **",
  "pwd",
  "stat **",
  "uname **",
  "which **",
  // File operations
  "[ **",
  "cat **",
  "cp **",
  "date **",
  "echo **",
  "find **",
  "for **",
  "ls **",
  "lsof **",
  "mkdir **",
  "mv **",
  "node **",
  "ss **",
  "touch d*",
  "tree **",
  "wc **",
  "xargs **",
  "xxd **",
  // Shell plumbing. A chained command is judged segment by segment, so a
  // missing prefix denies the whole line. Without these, "cd repo && npm test"
  // fails for its `cd`, not for its work.
  "cd **",
  "false",
  "printf **",
  "sleep **",
  "test **",
  "true",
  // Text processing / search
  "cut **",
  "diff **",
  "grep **",
  "head **",
  "jq **",
  "rg **",
  "sed **",
  "sort **",
  "tail **",
  "tr **",
  "uniq **",
  // GitHub CLI
  "gh issue **",
  "gh pr **",
  "gh pr create **",
  "gh run **",
  // BigQuery
  "bq ls **",
  "bq query **",
  "bq show **",
  // Git. No `git * main` catch-all: in this glob syntax `*` stops at `/`, so it
  // also matched `git push --force origin main`.
  "git add **",
  "git blame **",
  "git branch **",
  "git checkout **",
  "git commit **",
  "git describe **",
  "git diff **",
  "git fetch **",
  "git init **",
  "git log **",
  "git ls-files **",
  "git ls-tree **",
  "git merge **",
  "git pull **",
  "git push **",
  "git remote get-url **",
  "git rev-parse **",
  "git shortlog **",
  "git show **",
  "git stash **",
  "git status **",
  "git switch **",
  "git tag **",
  "git worktree **",
  // A repository reached from elsewhere is not covered by `git add **`, because
  // the subcommand is no longer the second word, so each one needs its own entry.
  "git -C ** add **",
  "git -C ** commit **",
  "git -C ** diff **",
  "git -C ** log **",
  "git -C ** status **",
  // Node / npm / pnpm
  "npm install **",
  "npm run **",
  "npm test **",
  "npx biome check **",
  "npx biome format **",
  "npx eslint **",
  "npx prettier **",
  "npx tsc **",
  "npx vinxi build **",
  "pnpm add **",
  "pnpm biome check **",
  "pnpm build **",
  "pnpm build:v6 **",
  "pnpm check **",
  "pnpm dev **",
  "pnpm dlx **",
  "pnpm exec eslint **",
  "pnpm exec prettier **",
  "pnpm exec tsc **",
  "pnpm install **",
  "pnpm lint **",
  "pnpm run **",
  "pnpm run type-check **",
  "pnpm test **",
  "pnpm test-query **",
  // Python / uv
  "python3 **",
  "uv install **",
  "uv pip list **",
  "uv run **",
  "uv sync **",
  // Network
  "curl**",
  // Shell control flow keywords
  "do",
  "done",
  "else",
  "fi",
  "then",
  // Agent tools
  "agent-browser **",
  "opencode run **",
  // harness (pi orchestrator): phase dispatch, then the repo's own sync and
  // check scripts, so a fresh clone can be verified without a TTY.
  "./.claude/scripts/**",
  "./checks/**",
  "./sync-*.sh **",
  "~/.claude/scripts/**",
  // Herdr: pane/tab/workspace control.
  "herdr **",
];

/**
 * Patterns that are ALWAYS denied.
 */
// NOTE: `rm` is not listed here. Its danger depends on the flags (`-rf`, `-fr`,
// `-r -f`, `--recursive --force`, …), which a glob cannot express in either
// order, so it is checked structurally by isDestructiveRm() instead.
export const DENY_PATTERNS = [
  "sudo **",
  // Both forms needed: "git reset **" matches "git reset --hard" but not bare "git reset".
  "git reset",
  "git reset **",
  "wget **",
];

/**
 * Patterns that require user confirmation before execution.
 */
export const ASK_PATTERNS = [
  "git rebase **",
  "rm **",
];

/**
 * Glob → RegExp converter.
 *
 *   *     → [^/]*   (any chars except /)
 *   **    → .*      (any chars including /)
 *   ?     → [^/]    (single char except /)
 *   other → escaped
 */
function globToRegex(pattern: string): RegExp {
  const escaped = pattern
    .replace(/[.+^${}()|[\]\\]/g, "\\$&")
    .replace(/\*\*/g, "\x00")
    .replace(/\*/g, "[^/]*")
    .replace(/\x00/g, ".*")
    .replace(/\?/g, "[^/]");
  return new RegExp(`^${escaped}$`);
}

// Pre-compile all patterns
//
// A `~/...` allow pattern also matches the absolute form of the same path, so a
// command passes whether it spells out the home directory or not. Doing it here
// keeps hard-coded home paths out of the pattern lists.
function withHomeExpanded(pattern: string): string[] {
  if (!pattern.startsWith("~/")) return [pattern];
  return [pattern, `${homedir()}/${pattern.slice(2)}`];
}

// `"ls **"` means `ls` plus arguments. Because every part of a chained command
// is now judged on its own, a bare `ls` in `ls | wc` has to be allowed too, so
// each `X **` entry also matches `X` with no arguments.
// `"ls **"` means `ls` plus arguments. Because every part of a chained command
// is judged on its own, a bare `ls` in `ls | wc` has to be allowed too, so each
// `X **` entry also matches `X` with no arguments. The allow list therefore
// omits the bare duplicates, and this is the only place that rule is written
// down. DENY and ASK do not get this treatment, which is why `git reset` needs
// both forms.
function bareForms(pattern: string): string[] {
  if (!pattern.endsWith(" **")) return [pattern];
  return [pattern, pattern.slice(0, -3)];
}

const ALLOW_RE = ALLOW_PATTERNS.flatMap(withHomeExpanded)
  .flatMap(bareForms)
  .map(globToRegex);
const DENY_RE = DENY_PATTERNS.map(globToRegex);
const ASK_RE = ASK_PATTERNS.map(globToRegex);

/**
 * Check a command string against a list of compiled regexes.
 */
function matches(cmd: string, patterns: RegExp[]): boolean {
  return patterns.some((re) => re.test(cmd.trim()));
}

/**
 * Drop leading `NAME=value` assignments so that `FOO=1 sudo x` is still
 * recognised as `sudo x` when deciding deny / ask.
 */
function stripEnvPrefix(segment: string): string {
  const words = segment.split(/\s+/).filter((w) => w.length > 0);
  let i = 0;
  while (i < words.length && /^[A-Za-z_][A-Za-z0-9_]*=/.test(words[i])) i++;
  return words.slice(i).join(" ");
}

/**
 * `rm` carrying a recursive flag and a force flag in any spelling —
 * `-rf`, `-fr`, `-r -f`, `-Rf`, `--recursive --force`, … A glob cannot say
 * "both flags, either order", so the parsed flags are checked instead.
 */
function isDestructiveRm(segment: string): boolean {
  const words = segment.split(/\s+/).filter((w) => w.length > 0);
  if (words[0] !== "rm") return false;
  let recursive = false;
  let force = false;
  for (const word of words.slice(1)) {
    if (word === "--") break;
    if (word.startsWith("--")) {
      if (word === "--recursive") recursive = true;
      else if (word === "--force") force = true;
      continue;
    }
    if (word.startsWith("-") && word.length > 1) {
      for (const flag of word.slice(1)) {
        if (flag === "r" || flag === "R") recursive = true;
        else if (flag === "f") force = true;
      }
    }
  }
  return recursive && force;
}

/**
 * Split a command line into the simple commands it actually runs, so that
 * `cat f && git reset --hard` is judged as two commands instead of one string
 * that happens to start with "cat".
 *
 * Heredoc bodies are data, not commands, and are skipped.
 *
 * Returns null when the line uses a construct that cannot be resolved
 * statically (command substitution, backticks, unterminated quote); the caller
 * then asks instead of guessing.
 */
function splitSegments(command: string): string[] | null {
  const segments: string[] = [];
  const heredocs: { delimiter: string; stripTabs: boolean }[] = [];
  let current = "";
  let quote: string | null = null;
  let i = 0;

  const flush = () => {
    segments.push(current);
    current = "";
  };

  while (i < command.length) {
    const ch = command[i];

    if (quote !== null) {
      current += ch;
      if (ch === "\\" && quote === '"' && i + 1 < command.length) {
        current += command[i + 1];
        i += 2;
        continue;
      }
      if (ch === quote) quote = null;
      i++;
      continue;
    }

    if (ch === "\\") {
      current += ch;
      if (i + 1 < command.length) {
        current += command[i + 1];
        i += 2;
      } else {
        i++;
      }
      continue;
    }

    if (ch === "'" || ch === '"') {
      quote = ch;
      current += ch;
      i++;
      continue;
    }

    if (ch === "`" || (ch === "$" && command[i + 1] === "(")) return null;

    if (ch === "<" && command[i + 1] === "<") {
      let j = i + 2;
      const stripTabs = command[j] === "-";
      if (stripTabs) j++;
      while (command[j] === " " || command[j] === "\t") j++;
      const openQuote = command[j];
      let delimiter = "";
      if (openQuote === "'" || openQuote === '"') {
        j++;
        while (j < command.length && command[j] !== openQuote) delimiter += command[j++];
        j++;
      } else {
        while (j < command.length && !/[\s;|&<>()]/.test(command[j])) delimiter += command[j++];
      }
      if (delimiter.length > 0) heredocs.push({ delimiter, stripTabs });
      current += command.slice(i, j);
      i = j;
      continue;
    }

    if (ch === "\n") {
      flush();
      i++;
      while (heredocs.length > 0) {
        const heredoc = heredocs.shift();
        if (!heredoc) break;
        while (i < command.length) {
          const end = command.indexOf("\n", i);
          const line = end === -1 ? command.slice(i) : command.slice(i, end);
          i = end === -1 ? command.length : end + 1;
          const candidate = heredoc.stripTabs ? line.replace(/^\t+/, "") : line;
          if (candidate === heredoc.delimiter) break;
        }
      }
      continue;
    }

    if (ch === ";") {
      flush();
      i++;
      continue;
    }

    if (ch === "|") {
      if (command[i + 1] === "|" || command[i + 1] === "&") i++;
      flush();
      i++;
      continue;
    }

    if (ch === "&") {
      // 2>&1 and &>file are redirections, not command separators.
      if (command[i - 1] === ">" || command[i + 1] === ">") {
        current += ch;
        i++;
        continue;
      }
      if (command[i + 1] === "&") i++;
      flush();
      i++;
      continue;
    }

    current += ch;
    i++;
  }

  if (quote !== null) return null;
  flush();
  return segments.map((s) => s.trim()).filter((s) => s.length > 0);
}

export type PermissionLevel = "allow" | "deny" | "ask";

/**
 * Determine the permission level for a command.
 */
export function permissionLevel(cmd: string): PermissionLevel {
  const raw = splitSegments(cmd);
  if (raw === null) return "ask";
  if (raw.length === 0) return "ask";

  // deny / ask ignore `NAME=value` prefixes; allow does not, because a prefix
  // such as LD_PRELOAD or PATH can change what an otherwise allowed command does.
  const bare = raw.map(stripEnvPrefix);

  if (bare.some((s) => matches(s, DENY_RE) || isDestructiveRm(s))) return "deny";
  if (bare.some((s) => matches(s, ASK_RE))) return "ask";
  // Every part of a chained command must be allowed on its own.
  if (raw.every((s) => matches(s, ALLOW_RE))) return "allow";
  // Default: ask for anything not explicitly allowed
  return "ask";
}
