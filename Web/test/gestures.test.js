import assert from "node:assert/strict";
import { mock, test } from "node:test";
import { watchGestures } from "../js/gestures.js";

const NAMES = ["touch", "tap", "longPress", "move", "holdStart", "holdMove", "holdEnd", "scrollStart", "scroll", "fling", "zoom", "swipe"];

/** Pretend fingers on a pretend clock. */
function setUp(t) {
  mock.timers.enable({ apis: ["setTimeout"] });
  t.after(() => mock.timers.reset());
  const target = new EventTarget();
  target.getBoundingClientRect = () => ({ left: 10, top: 20 });
  const calls = [];
  const on = Object.fromEntries(NAMES.map((name) => [name, (value) => name !== "touch" && calls.push([name, value])]));
  const cancel = watchGestures(target, on);
  let now = 1000;
  const wait = (time) => {
    now += time;
    mock.timers.tick(time);
  };
  const send = (type, pointerId, x, y) => {
    const event = new Event(type);
    Object.defineProperty(event, "timeStamp", { value: now });
    const rest = { pointerId, clientX: x + 10, clientY: y + 20, button: 0, isPrimary: pointerId === 1 };
    target.dispatchEvent(Object.assign(event, rest));
  };
  const down = (id, x, y) => send("pointerdown", id, x, y);
  const move = (id, x, y) => send("pointermove", id, x, y);
  const up = (id, x = 0, y = 0) => send("pointerup", id, x, y);
  const names = () => calls.map(([name]) => name);
  return { calls, names, wait, down, move, up, cancel, send };
}

test("a tap is reported at once, measured from the edge of the stage", (t) => {
  const { calls, down, move, up, wait } = setUp(t);
  down(1, 100, 100);
  wait(80);
  move(1, 104, 100);
  up(1);
  assert.deepEqual(calls, [["tap", { point: { x: 100, y: 100 }, count: 1 }]]);
});

test("a double-tap counts to two in one place, and slow or distant taps do not", (t) => {
  const { calls, down, up, wait } = setUp(t);
  const tap = (x, pause) => (down(1, x, 50), wait(60), up(1), wait(pause));
  tap(50, 100);
  tap(60, 1000);
  tap(50, 100);
  tap(200, 1000);
  assert.deepEqual(calls.map(([, { point, count }]) => [point.x, count]), [[50, 1], [50, 2], [50, 1], [200, 1]]);
});

test("holding still is a long press, and nothing follows it", (t) => {
  const { names, down, move, up, wait } = setUp(t);
  down(1, 50, 50);
  wait(499);
  assert.deepEqual(names(), []);
  wait(1);
  move(1, 90, 50);
  up(1);
  assert.deepEqual(names(), ["longPress"]);
});

test("one finger moves", (t) => {
  const { calls, down, move, up, wait } = setUp(t);
  down(1, 100, 100);
  wait(20);
  move(1, 130, 100);
  wait(600);
  up(1);
  assert.deepEqual(calls, [["move", { from: { x: 100, y: 100 }, to: { x: 130, y: 100 }, time: 20 }]]);
});

test("tap, then hold and move, drags from the first place", (t) => {
  const { calls, names, down, move, up, wait } = setUp(t);
  down(1, 50, 50), wait(50), up(1), wait(100);
  down(1, 55, 50), wait(30), move(1, 80, 50), wait(16), move(1, 90, 50), up(1);
  assert.deepEqual(names(), ["tap", "holdStart", "holdMove", "holdMove", "holdEnd"]);
  assert.deepEqual(calls[1][1], { point: { x: 50, y: 50 } });
});

test("tap, then hold still, also drags, and a second finger does not disturb it", (t) => {
  const { names, down, up, wait } = setUp(t);
  down(1, 50, 50), wait(50), up(1), wait(100);
  down(1, 50, 50), wait(300);
  assert.deepEqual(names(), ["tap", "holdStart"]);
  down(2, 200, 200), up(2);
  assert.deepEqual(names(), ["tap", "holdStart"]);
  up(1);
  assert.deepEqual(names(), ["tap", "holdStart", "holdEnd"]);
});

test("two fingers together scroll, and lifting them throws the page", (t) => {
  const { calls, names, down, move, up, wait } = setUp(t);
  down(1, 100, 300), down(2, 160, 300);
  for (let y = 295; y > 200; y -= 5) wait(16), move(1, 100, y), move(2, 160, y);
  up(1), up(2);
  assert.equal(names()[0], "scrollStart");
  assert.equal(names().at(-1), "fling");
  assert.ok(!names().includes("zoom") && !names().includes("tap"));
  const speed = calls.at(-1)[1];
  assert.ok(speed.y < -0.2 && speed.y > -0.45, `5 points in 16 ms is about -0.31, not ${speed.y}`);
});

test("resting before lifting does not throw the page", (t) => {
  const { names, down, move, up, wait } = setUp(t);
  down(1, 100, 300), down(2, 160, 300);
  for (let y = 290; y > 250; y -= 10) wait(16), move(1, 100, y), move(2, 160, y);
  wait(200), up(1), up(2);
  assert.ok(names().includes("scroll") && !names().includes("fling"));
});

test("fingers moving apart zoom, and lifting one ends it", (t) => {
  const { calls, names, down, move, up, wait } = setUp(t);
  down(1, 150, 100), down(2, 250, 100);
  for (let step = 10; step <= 50; step += 10) wait(16), move(1, 150 - step, 100), move(2, 250 + step, 100);
  assert.ok(names().every((name) => name === "zoom") && names().length > 2);
  assert.ok(calls.at(-1)[1].factor > 1);
  const count = calls.length;
  up(1), move(2, 400, 100), up(2);
  assert.equal(calls.length, count);
});

test("an interrupted touch always ends a drag", (t) => {
  for (const end of ["pointercancel", "cancel"]) {
    const { names, down, up, wait, send, cancel } = setUp(t);
    down(1, 50, 50), wait(50), up(1), wait(50), down(1, 50, 50), wait(300);
    if (end === "cancel") cancel();
    else send(end, 1, 0, 0);
    up(1);
    assert.deepEqual(names(), ["tap", "holdStart", "holdEnd"]);
    mock.timers.reset();
  }
});

/** Three fingers go down one after the other, then move together. */
function swipe({ down, move, wait }, x, y, pause = 20) {
  const start = [[100, 200], [160, 190], [220, 200]];
  start.forEach(([left, top], place) => (down(place + 1, left, top), wait(pause)));
  for (let step = 1; step <= 10; step++) {
    start.forEach(([left, top], place) => move(place + 1, left + (x * step) / 10, top + (y * step) / 10));
    wait(16);
  }
}

test("three fingers swipe once, however far they go", (t) => {
  for (const [x, y, way] of [[-200, 10, "left"], [200, -20, "right"], [10, -200, "up"]]) {
    const hand = setUp(t);
    swipe(hand, x, y);
    for (const finger of [1, 2, 3]) hand.up(finger);
    assert.deepEqual(hand.names(), ["swipe"]);
    assert.equal(hand.calls[0][1].way, way);
    mock.timers.reset();
  }
});

test("three fingers down, or barely moving, do nothing", (t) => {
  const hand = setUp(t);
  swipe(hand, 0, 200);
  for (const finger of [1, 2, 3]) hand.up(finger);
  swipe(hand, 20, 0);
  assert.deepEqual(hand.names(), []);
});

test("a third finger that lands late still swipes, but not in the middle of a scroll", (t) => {
  for (const [pause, last] of [[50, "swipe"], [600, "scroll"]]) {
    const { down, move, wait, names } = setUp(t);
    down(1, 100, 200);
    down(2, 160, 200);
    move(1, 80, 200);
    move(2, 140, 200);
    wait(pause);
    down(3, 220, 200);
    for (let step = 1; step <= 10; step++) for (const [id, left] of [[1, 80], [2, 140], [3, 220]]) move(id, left - step * 10, 200);
    assert.equal(names().at(-1), last);
    mock.timers.reset();
  }
});

test("when it waits after a long press, sliding drags and lifting is still a long press", (t) => {
  mock.timers.enable({ apis: ["setTimeout"] });
  t.after(() => mock.timers.reset());
  const target = new EventTarget();
  target.getBoundingClientRect = () => ({ left: 0, top: 0 });
  const calls = [];
  const names = ["touch", "longPress", "pressed", "holdStart", "holdMove", "holdEnd", "tap"];
  const on = Object.fromEntries(names.map((name) => [name, () => name !== "touch" && calls.push(name)]));
  watchGestures(target, { ...on, waitsAfterLongPress: () => true });
  const send = (type, x) => {
    const event = new Event(type);
    Object.defineProperty(event, "timeStamp", { value: 1000 });
    target.dispatchEvent(Object.assign(event, { pointerId: 1, clientX: x, clientY: 50, button: 0, isPrimary: true }));
  };
  send("pointerdown", 50), mock.timers.tick(500), send("pointermove", 90), send("pointerup", 90);
  assert.deepEqual(calls.splice(0), ["pressed", "holdStart", "holdMove", "holdEnd"]);
  send("pointerdown", 50), mock.timers.tick(500), send("pointermove", 54), send("pointerup", 54);
  assert.deepEqual(calls, ["pressed", "longPress"]);
});
