import assert from "node:assert/strict";
import test from "node:test";
import { COMPARISON, isColor, labelFor, setBuffer } from "../js/speedtest.js";
import { compareStats, middleAndWorst, readStats, unevenness } from "../js/stats.js";

test("the middle and worst leave out flashes that were never seen", () => {
  assert.deepEqual(middleAndWorst([90, null, 70, 300]), { middle: 90, worst: 300, missed: 1 });
  assert.deepEqual(middleAndWorst([80, 100]), { middle: 90, worst: 100, missed: 0 });
  assert.deepEqual(middleAndWorst([null]), { middle: 0, worst: 0, missed: 1 });
});

test("colors are told apart, also after video compression", () => {
  assert.ok(isColor(true, [235, 40, 225]));
  assert.ok(isColor(false, [45, 230, 50]));
  for (const other of [[0, 0, 0], [255, 255, 255], [128, 128, 128], [150, 125, 150]]) {
    assert.ok(!isColor(true, other) && !isColor(false, other));
  }
});

test("rates come from the change between two readings", () => {
  const report = (time, frames, bytes) =>
    readStats(new Map([
      ["a", { type: "inbound-rtp", kind: "video", timestamp: time, framesDecoded: frames, bytesReceived: bytes,
        framesDropped: 1, frameWidth: 1920, frameHeight: 1248, jitterBufferDelay: frames * 0.02, jitterBufferEmittedCount: frames }],
      ["b", { type: "candidate-pair", nominated: true, state: "succeeded", currentRoundTripTime: 0.008 }],
    ]));
  const change = compareStats(report(1000, 10, 0), report(3000, 110, 2_500_000));
  assert.equal(change.fps, 50);
  assert.equal(change.mbps, 10);
  assert.equal(change.dropped, 0);
  assert.equal(Math.round(change.held), 20);
  assert.equal(change.rtt, 8);
  assert.equal(readStats(new Map()), null);
});

test("the Mac accepts every name in the comparison", () => {
  for (const setting of COMPARISON) assert.match(labelFor(setting), /^[A-Za-z0-9 .,]{1,40}$/);
});

test("the buffer setting is used only where the browser has it", () => {
  const receiver = { track: { kind: "video" }, jitterBufferTarget: null };
  assert.equal(setBuffer({ getReceivers: () => [receiver] }, { isSmooth: false }), true);
  assert.equal(receiver.jitterBufferTarget, 0);
  assert.equal(setBuffer({ getReceivers: () => [{ track: { kind: "video" } }] }, { isSmooth: false }), false);
});

test("smoother motion asks for a short buffer", () => {
  const receiver = { track: { kind: "video" }, jitterBufferTarget: null };
  setBuffer({ getReceivers: () => [receiver] }, { isSmooth: true });
  assert.equal(receiver.jitterBufferTarget, 50);
});

test("unevenness ignores a steady delay and different clocks", () => {
  const steady = Array.from({ length: 100 }, (_, i) => ({ shown: 5000 + i * 16, made: i * 16 }));
  assert.equal(unevenness(steady), 0);
  assert.equal(unevenness(steady.map((p, i) => (i % 5 ? p : { ...p, shown: p.shown + 30 }))), 30);
  assert.equal(unevenness([]), 0);
});
