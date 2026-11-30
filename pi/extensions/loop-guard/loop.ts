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
