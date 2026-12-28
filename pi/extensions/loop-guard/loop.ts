/**
 * The counting half of the pi loop guard — no pi imports, so it can be tested
 * without a session (see loop.spec.ts).
 *
 * A call is identified by its tool name and its arguments. The arguments are
 * canonicalised first (keys sorted, undefined dropped) and hashed, so the same
 * call written in a different key order counts as a repeat and the window never
 * holds a large `write` payload.
 */

import { createHash } from "node:crypto";

/** JSON with sorted object keys, so equal arguments serialise identically. */
export function canonicalJson(value: unknown): string {
  if (value === null || typeof value !== "object") {
    const json = JSON.stringify(value);
    return json === undefined ? "null" : json;
  }
  if (Array.isArray(value)) {
    return `[${value.map(canonicalJson).join(",")}]`;
  }
  const entries = Object.entries(value as Record<string, unknown>)
    .filter(([, v]) => v !== undefined)
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
  return `{${entries.map(([k, v]) => `${JSON.stringify(k)}:${canonicalJson(v)}`).join(",")}}`;
}

/** `<tool>:<sha1 of canonical arguments>` — equal calls, equal signature. */
export function toolSignature(toolName: string, input: unknown): string {
  const digest = createHash("sha1").update(canonicalJson(input)).digest("hex");
  return `${toolName}:${digest}`;
}

/** One readable line for a log or a note: which call, and with what arguments. */
export function describeCall(toolName: string, input: unknown, max = 200): string {
  const args = canonicalJson(input);
  const tail = args.length > max ? `${args.slice(0, max)}…` : args;
  return `${toolName} ${tail}`;
}

/**
 * The last `size` signatures, oldest first. `record` returns how many times the
 * call it just added appears in the window — the number the guard compares with
 * its threshold.
 */
export class RepeatWindow {
  private recent: string[] = [];
  readonly size: number;

  constructor(size: number) {
    this.size = size;
  }

  record(signature: string): number {
    this.recent.push(signature);
    if (this.recent.length > this.size) {
      this.recent.splice(0, this.recent.length - this.size);
    }
    return this.count(signature);
  }

  count(signature: string): number {
    return this.recent.reduce((n, s) => (s === signature ? n + 1 : n), 0);
  }

  reset(): void {
    this.recent = [];
  }

  snapshot(): string[] {
    return [...this.recent];
  }
}

/**
 * Finds a repeating cycle at the tail of the history. A cycle of period `p` is
 * `k` identical blocks of `p` signatures ending at the last element. Periods
 * `2..maxPeriod` are scanned in order and the first period whose block repeats
 * at least `minRepeats` times wins, taking the longest run for that period.
 * Period 1 is the identical-call rule's job and is not scanned.
 */
export function findCycle(
  signatures: readonly string[],
  options: { maxPeriod: number; minRepeats: number },
): { period: number; repeats: number } | undefined {
  const { maxPeriod, minRepeats } = options;
  const length = signatures.length;
  for (let period = 2; period <= maxPeriod; period++) {
    if (length < period * minRepeats) continue;
    const block = signatures.slice(length - period);
    let repeats = 1;
    for (let offset = length - 2 * period; offset >= 0; offset -= period) {
      let equal = true;
      for (let i = 0; i < period; i++) {
        if (signatures[offset + i] !== block[i]) {
          equal = false;
          break;
        }
      }
      if (!equal) break;
      repeats += 1;
    }
    if (repeats >= minRepeats) return { period, repeats };
  }
  return undefined;
}

/**
 * Whether the content of the reset file applies to this session. `""` and `"*"`
 * (after trimming) reset every session; otherwise the content must equal the
 * session id or be a prefix of it at least 8 characters long. A missing session
 * id matches only the wildcard forms.
 */
export function resetApplies(content: string, sessionId: string | undefined): boolean {
  const trimmed = content.trim();
  if (trimmed === "" || trimmed === "*") return true;
  if (sessionId === undefined) return false;
  if (trimmed === sessionId) return true;
  return trimmed.length >= 8 && sessionId.startsWith(trimmed);
}

/**
 * A log-line prefix naming this process and, when known, the first 8 characters
 * of the session id, so one shared log can tell sessions apart.
 */
export function logPrefix(pid: number, sessionId: string | undefined): string {
  return sessionId === undefined ? `[pid=${pid}]` : `[pid=${pid} sid=${sessionId.slice(0, 8)}]`;
}
