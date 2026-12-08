/**
 * Tests for the loop-guard counters. Run with:
 *
 *   node --test pi/extensions/loop-guard/loop.spec.ts
 *
 * The extension itself needs a live pi (it imports pi types and events), so the
 * part worth testing — the counting — lives in loop.ts.
 */

import assert from "node:assert/strict";
import { test } from "node:test";
import { RepeatWindow, canonicalJson, describeCall, findCycle, logPrefix, resetApplies, toolSignature } from "./loop.ts";

test("canonicalJson serialises equal objects identically whatever the key order", () => {
  assert.equal(canonicalJson({ b: 1, a: [true, null] }), canonicalJson({ a: [true, null], b: 1 }));
  assert.equal(canonicalJson({ a: 1, b: undefined }), '{"a":1}');
});

test("toolSignature ignores key order and undefined fields", () => {
  const one = toolSignature("bash", { command: "rg foo", timeout: 5 });
  const two = toolSignature("bash", { timeout: 5, command: "rg foo", cwd: undefined });
  assert.equal(one, two);
});

test("toolSignature separates different arguments and different tools", () => {
  const base = toolSignature("bash", { command: "rg foo" });
  assert.notEqual(base, toolSignature("bash", { command: "rg bar" }));
  assert.notEqual(base, toolSignature("read", { command: "rg foo" }));
});

test("RepeatWindow reports the count of the call it just added", () => {
  const window = new RepeatWindow(10);
  const sig = toolSignature("bash", { command: "rg foo" });
  const counts = [1, 2, 3].map(() => window.record(sig));
  assert.deepEqual(counts, [1, 2, 3]);
});

test("RepeatWindow forgets calls that fell out of the window", () => {
  const window = new RepeatWindow(3);
  const a = toolSignature("bash", { command: "a" });
  const b = toolSignature("bash", { command: "b" });
  for (const sig of [a, a, b, b]) window.record(sig);
  // Window now holds [a, b, b]; the third `a` makes it [b, b, a].
  assert.equal(window.record(a), 1);
  assert.equal(window.snapshot().length, 3);
});

test("a stuck session reaches the threshold on its fifth identical call", () => {
  const window = new RepeatWindow(10);
  // The incident: one grep, over and over, with the same arguments.
  const stuck = toolSignature("bash", { command: 'grep -n "を紹介\\|を解説" notes.md' });
  const counts = Array.from({ length: 20 }, () => window.record(stuck));
  assert.equal(counts[3], 4);
  assert.equal(counts[4], 5);
  assert.equal(counts[19], 10);
});

test("normal work never reaches the threshold", () => {
  const window = new RepeatWindow(10);
  const calls = [
    { command: "git status" },
    { command: "rg -n todo docs" },
    { command: "git diff" },
    { command: "git status" },
    { command: "uv run pytest" },
    { command: "git status" },
    { command: "uv run pytest -k api" },
    { command: "git status" },
  ].map((input) => toolSignature("bash", input));
  const counts = calls.map((sig) => window.record(sig));
  assert.ok(Math.max(...counts) < 5, `max seen ${Math.max(...counts)}`);
});

test("a different tool or slightly different arguments resets the count", () => {
  const window = new RepeatWindow(10);
  window.record(toolSignature("bash", { command: "rg foo" }));
  window.record(toolSignature("bash", { command: "rg foo" }));
  window.record(toolSignature("bash", { command: "rg foo " }));
  window.record(toolSignature("read", { command: "rg foo" }));
  assert.equal(window.record(toolSignature("bash", { command: "rg foo" })), 3);
});

test("describeCall keeps one line and truncates long arguments", () => {
  assert.equal(describeCall("bash", { command: "ls" }), 'bash {"command":"ls"}');
  const long = describeCall("write", { content: "x".repeat(500) }, 20);
  assert.ok(long.length <= "write ".length + 21);
  assert.ok(long.endsWith("…"));
});

test("findCycle catches a 2-cycle", () => {
  const sigs = ["A", "B", "A", "B", "A", "B"];
  assert.deepEqual(findCycle(sigs, { maxPeriod: 4, minRepeats: 3 }), { period: 2, repeats: 3 });
});

test("findCycle catches a 3-cycle", () => {
  const sigs = ["A", "B", "C", "A", "B", "C", "A", "B", "C"];
  assert.deepEqual(findCycle(sigs, { maxPeriod: 4, minRepeats: 3 }), { period: 3, repeats: 3 });
});

test("findCycle catches a 4-cycle", () => {
  const sigs = ["A", "B", "C", "D", "A", "B", "C", "D", "A", "B", "C", "D"];
  assert.deepEqual(findCycle(sigs, { maxPeriod: 4, minRepeats: 3 }), { period: 4, repeats: 3 });
});

test("findCycle does not fire on a cycle longer than maxPeriod", () => {
  const sigs = ["A", "B", "C", "D", "E", "A", "B", "C", "D", "E", "A", "B", "C", "D", "E"];
  assert.equal(findCycle(sigs, { maxPeriod: 4, minRepeats: 3 }), undefined);
});

test("findCycle ignores ordinary varied work", () => {
  const sigs = [
    "git status",
    "rg -n todo docs",
    "git diff",
    "uv run pytest",
    "git status",
    "rg -n fix docs",
    "uv run pytest -k api",
    "git status",
    "ls",
  ];
  assert.equal(findCycle(sigs, { maxPeriod: 4, minRepeats: 4 }), undefined);
});

test("findCycle returns undefined on an empty or short history", () => {
  assert.equal(findCycle([], { maxPeriod: 4, minRepeats: 3 }), undefined);
  assert.equal(findCycle(["A", "B"], { maxPeriod: 4, minRepeats: 3 }), undefined);
  assert.equal(findCycle(["A", "B", "A", "B"], { maxPeriod: 4, minRepeats: 3 }), undefined);
});

test("resetApplies accepts the wildcard forms for any session", () => {
  assert.equal(resetApplies("", "01a25322deadbeef"), true);
  assert.equal(resetApplies("  *  ", "01a25322deadbeef"), true);
  assert.equal(resetApplies("*", undefined), true);
  assert.equal(resetApplies("", undefined), true);
});

test("resetApplies accepts an exact session id and an 8-char prefix", () => {
  const sid = "01a25322deadbeef";
  assert.equal(resetApplies(sid, sid), true);
  assert.equal(resetApplies("01a25322", sid), true);
});

test("resetApplies rejects a shorter prefix and a non-matching id", () => {
  const sid = "01a25322deadbeef";
  assert.equal(resetApplies("01a2532", sid), false);
  assert.equal(resetApplies("deadbeef", sid), false);
});

test("resetApplies rejects a concrete id when the session id is unknown", () => {
  assert.equal(resetApplies("01a25322", undefined), false);
});

test("logPrefix renders pid and the first 8 chars of the session id", () => {
  assert.equal(logPrefix(1234, "01a25322deadbeef"), "[pid=1234 sid=01a25322]");
});

test("logPrefix omits sid when the session id is unknown", () => {
  assert.equal(logPrefix(1234, undefined), "[pid=1234]");
});
