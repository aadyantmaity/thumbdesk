import assert from "node:assert/strict";
import test from "node:test";
import { watchGestures } from "../js/gestures.js";

function setUp() {
  const target = new EventTarget();
  target.getBoundingClientRect = () => ({ left: 10, top: 20 });
  const moves = [];
  let doubleTaps = 0;
  watchGestures(target, { onMove: (change) => moves.push(change), onDoubleTap: () => doubleTaps++ });
  const send = (type, pointerId, x, y, time = 0) => {
    const event = new Event(type);
    Object.defineProperty(event, "timeStamp", { value: time });
    target.dispatchEvent(Object.assign(event, { pointerId, clientX: x + 10, clientY: y + 20, button: 0 }));
  };
  const tap = (x, y, time) => (send("pointerdown", 1, x, y, time), send("pointerup", 1, x, y, time + 60));
  return { moves, send, tap, count: () => doubleTaps };
}

test("one finger drags, measured from the edge of the stage", () => {
  const { moves, send } = setUp();
  send("pointerdown", 1, 100, 100);
  send("pointermove", 1, 103, 100);
  assert.equal(moves.length, 0, "a small slip is not a drag");
  send("pointermove", 1, 130, 100);
  assert.deepEqual(moves, [{ from: { x: 100, y: 100 }, to: { x: 130, y: 100 }, factor: 1 }]);
});

test("two fingers zoom around their middle, and lifting one does not jump", () => {
  const { moves, send } = setUp();
  send("pointerdown", 1, 100, 100);
  send("pointerdown", 2, 200, 100);
  send("pointermove", 2, 300, 100);
  assert.deepEqual(moves[0], { from: { x: 150, y: 100 }, to: { x: 200, y: 100 }, factor: 2 });
  send("pointerup", 1, 100, 100);
  send("pointermove", 2, 310, 100);
  assert.deepEqual(moves[1], { from: { x: 300, y: 100 }, to: { x: 310, y: 100 }, factor: 1 });
});

test("only two quick taps in one place count as a double tap", () => {
  const { tap, send, count } = setUp();
  tap(50, 50, 0);
  tap(52, 50, 180);
  assert.equal(count(), 1);
  tap(50, 50, 400);
  assert.equal(count(), 1, "a third tap starts again");
  tap(50, 50, 1500);
  tap(200, 50, 1600);
  assert.equal(count(), 1, "too far apart");
  send("pointerdown", 1, 50, 50, 3000);
  send("pointerdown", 2, 90, 50, 3010);
  send("pointerup", 1, 50, 50, 3050);
  send("pointerup", 2, 90, 50, 3060);
  tap(90, 50, 3100);
  assert.equal(count(), 1, "two fingers are not a tap");
});
