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

import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

// ─── Pattern Lists (port of claude/settings.json permissions) ────────────────

/**
 * Patterns that are ALWAYS allowed (no prompt).
 * Uses glob-like syntax: * = any chars, ** = any path segments.
 */
export const ALLOW_PATTERNS = [
  "cat **",
  "cp **",
  // Network
  "curl **",
  // Shell control flow keywords
  "do",
  "done",
  "echo **",
  "else",
  "fi",
  "find **",
  "for **",
  "grep **",
  "ls **",
  "lsof **",
  "mkdir **",
  "mv **",
  "node **",
  "ss **",
  "then",
  "touch d*",
  "tree **",
  "wc **",
  "xargs **",
  "xxd **",
  "date **",
  // BigQuery
  "bq ls **",
  "bq query **",
  "bq show **",
  "gh pr create **",
  "gh pr **",
  "gh run **",
  "glab mr create **",
  // Git. No `git * main` catch-all: in this glob syntax `*` stops at `/`, so it
  // also matched `git push --force origin main`.
  "git add **",
  "git init **",
  "git branch **",
  "git checkout **",
  "git commit **",
  "git diff **",
  "git fetch **",
  "git log **",
  "git ls-tree **",
  "git merge **",
  "git push **",
  "git remote get-url **",
  "git stash **",
  "git status **",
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
  "uv install **",
  "uv pip list **",
  "uv run **",
  "uv sync **",
  // Python / uv
  "python3 **",
  // Agent tools
  "agent-browser **",
  "opencode run **",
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
  "git blame **",
  "git describe **",
  "git ls-files **",
  "git pull **",
  "git rev-parse **",
  "git shortlog **",
  "git show **",
  "git switch **",
  "git tag **",
  "git worktree **",
  // Herdr: pane/tab/workspace control.
  "herdr **",
  // Version / info
  "* --version",
  "./sync-*.sh **",
  "./checks/**",
  "git -C ** status **",
  "git -C ** diff **",
  "git -C ** log **",
  // A repository reached from elsewhere is not covered by `git add **`, because
  // the subcommand is no longer the second word, so each one needs its own entry.
  "git -C ** add **",
  "git -C ** commit **",
  // harness (pi orchestrator): phase dispatch, then the repo's own sync and
  // check scripts, so a fresh clone can be verified without a TTY.
  "~/.claude/scripts/**",
  "~/.local/share/harness/bin/**",
  "./.claude/scripts/**",
  "./.local/share/harness/bin/**",
  // Everyday read-only verbs the sessions kept reaching the ask level for.
  "git remote **",
  "git grep **",
  "gh auth status **",
  "bash -n **",
  "sh -n **",
  "bash checks **",
  "bash tests **",
  "shellcheck **",
  "ps **",
  "uptime **",
  "free **",
  "nproc **",
  "who **",
  "last **",
  "journalctl **",
  "readlink **",
  "realpath **",
  "md5sum **",
  "sha256sum **",
  "basename **",
  "dirname **",
  "chmod +x **",
  "pnpm typecheck **",
  "npm ls **",
  "command -v **",
  "ffprobe **",
  "pgrep **",
  "cksum **",
  "strings **",
  "git -C ** ls-tree **",
  "git -C ** show **",
  "git -C ** rev-parse **",
  "git -C ** merge-base **",
  "git -C ** branch **",
  "git -C ** grep **",
  "git -C ** describe **",
  "git -C ** blame **",
];

/**
 * Patterns that are ALWAYS denied.
 */
// NOTE: `rm` is not listed here. Its danger depends on the flags (`-rf`, `-fr`,
// `-r -f`, `--recursive --force`, …), which a glob cannot express in either
// order, so it is checked structurally by isDestructiveRm() instead.
export const DENY_PATTERNS = [
  "sudo **",
  // "git reset **" also matches bare "git reset": the bare form of every
  // "X **" pattern is generated.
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
 *   **    → .*      (any chars including / and newlines)
 *   ?     → [^/]    (single char except /)
 *   other → escaped
 *
 * The `s` flag matters: a segment can carry a newline inside a quoted argument,
 * as `python3 -c "…"` and a heredoc body do, and without it `.` stops at the
 * newline, so an allowed prefix followed by one asked every time.
 */
function globToRegex(pattern: string): RegExp {
  const escaped = pattern
    .replace(/[.+^${}()|[\]\\]/g, "\\$&")
    .replace(/\*\*/g, "\x00")
    .replace(/\*/g, "[^/]*")
    .replace(/\x00/g, ".*")
    .replace(/\?/g, "[^/]");
  return new RegExp(`^${escaped}$`, "s");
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
// is judged on its own, a bare `ls` in `ls | wc` has to be allowed too, so
// every `X **` entry also matches `X` with no arguments. The lists therefore
// omit the bare duplicates, and this is the only place that rule is written
// down — for allow, deny and ask alike.
function bareForms(pattern: string): string[] {
  if (!pattern.endsWith(" **")) return [pattern];
  return [pattern, pattern.slice(0, -3)];
}

const ALLOW_RE = ALLOW_PATTERNS.flatMap(withHomeExpanded)
  .flatMap(bareForms)
  .map(globToRegex);
// Deny and ask get the same treatment, so a bare `git reset` cannot slip past
// `git reset **` — the same way a trailing " *" rule behaves in Claude Code.
const DENY_RE = DENY_PATTERNS.flatMap(bareForms).map(globToRegex);
const ASK_RE = ASK_PATTERNS.flatMap(bareForms).map(globToRegex);

/**
 * Check a command string against a list of compiled regexes.
 */
function matches(cmd: string, patterns: RegExp[]): boolean {
  return patterns.some((re) => re.test(cmd.trim()));
}

// ─── Machine-local allow layer ───────────────────────────────────────────────

/**
 * Where this machine keeps the rules it learned from the user's own approvals.
 * `PI_PERMISSIONS_LOCAL_ALLOW` overrides the default, which is the folder
 * sync-pi.sh installs the extension into.
 */
export function localAllowPath(): string {
  const override = process.env.PI_PERMISSIONS_LOCAL_ALLOW;
  if (override && override.trim().length > 0) return override;
  return join(homedir(), ".pi/agent/extensions/permissions/local.allow");
}

/** The local allow file as text. Missing or unreadable means no extra rules. */
export function readLocalAllow(): string {
  try {
    return readFileSync(localAllowPath(), "utf8");
  } catch {
    return "";
  }
}

/**
 * One glob per line; blank lines and `#` comments are ignored. The reader and
 * the writer (learn.ts) share this, so the two cannot disagree about the file.
 */
export function localAllowLines(text: string): string[] {
  return text
    .split("\n")
    .map((line) => line.trim())
    .filter((line) => line.length > 0 && !line.startsWith("#"));
}

/**
 * The rules in the local file, re-read on every verdict. A rule learned from
 * the dialog a moment ago has to apply to the very next command, so there is
 * no module-level cache to go stale.
 */
function localRules(): RegExp[] {
  return localAllowLines(readLocalAllow())
    .flatMap(withHomeExpanded)
    .flatMap(bareForms)
    .map(globToRegex);
}

/**
 * Drop a leading control-flow keyword. `for f in 1; do bash x; done` is split
 * at `;`, so the loop body arrives as `do bash x`, and the keyword is not a
 * command — the command is what follows it. Dropping it before any tier is
 * matched is what lets `then sudo x` reach the deny tier and `do rm x` reach
 * the ask tier. The lists already name `do`, `then` and `else` as shell
 * keywords; this makes the judge read them the same way.
 *
 * A leading `NAME=value` assignment is deliberately not treated like this: it
 * changes PATH or LD_PRELOAD for the segments after it, so it is not the same
 * thing as a keyword, and it keeps its current treatment (such a segment still
 * asks).
 */
const CONTROL_FLOW_KEYWORDS = ["do", "then", "else", "if", "while", "until"];
const CONTROL_FLOW_RE = new RegExp(`^(?:${CONTROL_FLOW_KEYWORDS.join("|")})\\s+(\\S.*)$`);

/** Strip one leading control-flow keyword, when more text follows it. */
export function stripControlKeyword(segment: string): string {
  const match = CONTROL_FLOW_RE.exec(segment);
  return match ? match[1].trim() : segment;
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
 * Words that run the command after them, so a deny verb sitting behind one has
 * not run yet. `command sudo rm -rf x` runs the very command the deny tier
 * names, and the tier matches only a segment that starts with the deny name, so
 * the wrapper has to be peeled off before the comparison.
 */
const WRAPPER_WORDS = new Set([
  "command",
  "env",
  "timeout",
  "nohup",
  "nice",
  "ionice",
  "xargs",
  "stdbuf",
  "setsid",
]);

/** An option or a duration that belongs to the wrapper, not the command. */
function isWrapperArgument(word: string): boolean {
  return /^-/.test(word) || /^\d+(\.\d+)?[smhd]?$/.test(word);
}

/**
 * Drop a leading wrapper word and its own arguments, so `timeout 30 sudo x` is
 * judged as `sudo x`. One word is never consumed on its own: a segment that is
 * nothing but a wrapper keeps its name.
 */
function stripWrapperPrefix(segment: string): string {
  let words = segment.split(/\s+/).filter((w) => w.length > 0);
  let peeled = true;
  while (peeled) {
    peeled = false;
    if (words.length > 1 && WRAPPER_WORDS.has(words[0])) {
      words = words.slice(1);
      peeled = true;
      while (words.length > 1 && isWrapperArgument(words[0])) {
        words = words.slice(1);
        peeled = true;
      }
    }
  }
  return words.join(" ");
}

/**
 * The command a segment actually runs, with the `NAME=value` assignments and the
 * wrapper words peeled off. Both strips only shorten the line, so alternating
 * them settles.
 */
function stripToCommand(segment: string): string {
  let current = segment;
  for (;;) {
    const next = stripWrapperPrefix(stripEnvPrefix(current));
    if (next === current) return current;
    current = next;
  }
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
      // Inside double quotes a substitution still runs, so the line cannot be
      // resolved statically either way. Single quotes are literal.
      if (quote === '"' && (ch === "`" || (ch === "$" && command[i + 1] === "("))) {
        return null;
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
 * What a command line was judged to be, plus what it would take to allow it.
 * `unallowed` is what the learning rule builds a pattern from; it is empty
 * whenever the verdict is not an ask, so a deny or an ask rule never teaches
 * anything.
 */
export type Verdict = {
  level: PermissionLevel;
  /** Segments that failed the allow match, raw and in the order they run. */
  unallowed: string[];
  /** True when the line cannot be split statically, so nothing can be learned. */
  unresolvable: boolean;
};

/**
 * Determine the permission level for a command, and which of its parts are
 * what made it ask.
 */
export function judge(cmd: string): Verdict {
  const raw = splitSegments(cmd);
  if (raw === null) return { level: "ask", unallowed: [], unresolvable: true };
  if (raw.length === 0) return { level: "ask", unallowed: [], unresolvable: false };

  // A loop or branch body arrives as `do <command>`; the command is what
  // follows the keyword, so that is what all three tiers are matched against.
  const stripped = raw.map(stripControlKeyword);

  // deny / ask ignore `NAME=value` prefixes; allow does not, because a prefix
  // such as LD_PRELOAD or PATH can change what an otherwise allowed command does.
  // A wrapper in front of the command does not change what runs, so deny and
  // ask see through `command`, `env`, `timeout` and their neighbours. The two
  // strips alternate until the line stops changing, because `env LC_ALL=C sudo
  // x` hides the assignment behind the wrapper.
  const bare = stripped.map(stripToCommand);

  // Deny and ask are settled before the local layer is consulted: a rule the
  // user taught this session adds capability, it never takes a deny or an ask
  // away from the generated policy.
  if (bare.some((s) => matches(s, DENY_RE) || isDestructiveRm(s))) {
    return { level: "deny", unallowed: [], unresolvable: false };
  }
  if (bare.some((s) => matches(s, ASK_RE))) {
    return { level: "ask", unallowed: [], unresolvable: false };
  }

  // Every part of a chained command must be allowed on its own, by the
  // generated allow list or by a rule this machine learned. `unallowed` keeps
  // the segment as the user wrote it, keyword included, so the dialog shows the
  // real command; learn.ts strips the keyword again before taking a word.
  const local = localRules();
  const unallowed: string[] = [];
  stripped.forEach((segment, i) => {
    if (!matches(segment, ALLOW_RE) && !matches(segment, local)) unallowed.push(raw[i]);
  });
  if (unallowed.length === 0) return { level: "allow", unallowed: [], unresolvable: false };
  // Default: ask for anything not explicitly allowed
  return { level: "ask", unallowed, unresolvable: false };
}

/**
 * Determine the permission level for a command.
 */
export function permissionLevel(cmd: string): PermissionLevel {
  return judge(cmd).level;
}
