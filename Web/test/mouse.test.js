import assert from "node:assert/strict";
import { mock, test } from "node:test";
import { gain, Mouse, scrollGain } from "../js/mouse.js";
import { reveal, toStage } from "../js/view.js";

const slow = scrollGain(0);

/** The display is 400 x 200 points on the phone. */
function setUp(t) {
  mock.timers.enable({ apis: ["setInterval"] });
  t.after(() => mock.timers.reset());
  const sent = [];
  const moves = [];
  let blocked = 0;
  let waiting = [];
  let now = 0;
  const frames = { performance: { now: () => now }, requestAnimationFrame: (action) => waiting.push(action) };
  const frame = (time = 16) => {
    now += time;
    const actions = waiting;
    waiting = [];
    for (const action of actions) action(now);
  };
  const screen = {
    sizeOfDisplay: { width: 400, height: 200 },
    pixelsAcross: 1600,
    positionAt: ({ x, y }, { isClamped } = {}) =>
      !isClamped && (x > 400 || y > 200) ? null : { x: Math.min(1, x / 400), y: Math.min(1, y / 200) },
    move: (change) => moves.push(change),
    reveal: (position) => moves.push(position),
  };
  const mouse = new Mouse({ screen, frames, send: (message) => sent.push(message), onBlocked: () => blocked++ });
  mouse.mode = "direct";
  mouse.handle({ t: "control", allowed: true });
  return { mouse, screen, on: mouse.gestures, sent, moves, frame, blocked: () => blocked };
}
const point = { x: 200, y: 50 };

test("direct: taps and long presses click where the finger is", (t) => {
  const { on, sent } = setUp(t);
  on.tap({ point, count: 1 });
  on.tap({ point, count: 2 });
  on.longPress({ point });
  on.tap({ point: { x: 500, y: 50 }, count: 1 });
  assert.deepEqual(sent, [
    { t: "click", b: "left", n: 1, x: 0.5, y: 0.25 },
    { t: "click", b: "left", n: 2, x: 0.5, y: 0.25 },
    { t: "click", b: "right", n: 1, x: 0.5, y: 0.25 },
  ]);
});

test("direct: one finger moves the picture, not the mouse", (t) => {
  const { on, sent, moves, frame } = setUp(t);
  on.move({ from: point, to: { x: 210, y: 50 }, time: 16 });
  frame();
  assert.deepEqual(moves, [{ from: point, to: { x: 210, y: 50 }, factor: 1 }]);
  assert.deepEqual(sent, []);
});

test("trackpad: the finger moves the cursor, and taps click there", (t) => {
  const { mouse, on, sent, moves, frame } = setUp(t);
  mouse.mode = "trackpad";
  on.move({ from: { x: 0, y: 0 }, to: { x: 10, y: 0 }, time: 20 });
  assert.equal(sent.length, 1, "the first movement does not wait");
  on.move({ from: { x: 10, y: 0 }, to: { x: 20, y: 0 }, time: 20 });
  on.move({ from: { x: 20, y: 0 }, to: { x: 30, y: 0 }, time: 20 });
  on.tap({ point, count: 1 });
  frame();
  assert.deepEqual(sent.map(({ t }) => t), ["by", "by", "click"], "the rest is sent once, and before the click");
  assert.ok(Math.abs(sent[0].x + sent[1].x - (30 * gain(0.5)) / 400) < 1e-9);
  assert.deepEqual(sent[2], { t: "click", b: "left", n: 1 });
  mouse.handle({ t: "cursor", x: 0.5, y: 0.5 });
  assert.equal(moves.length, 1, "the view follows the cursor");
  assert.ok(gain(0.05) < 1 && gain(2) > 3);
});

test("a drag holds the button, says it is still there, and lets go once", (t) => {
  const { on, sent, frame, mouse } = setUp(t);
  on.holdStart({ point });
  on.holdMove({ from: point, to: { x: 300, y: 50 }, time: 16 });
  on.holdMove({ from: point, to: { x: 900, y: 50 }, time: 16 });
  frame();
  mock.timers.tick(2000);
  on.holdMove({ from: point, to: { x: 100, y: 50 }, time: 16 });
  on.holdEnd();
  mouse.release();
  mock.timers.tick(5000);
  assert.deepEqual(sent.map(({ t, x }) => [t, x]), [
    ["press", 0.5], ["to", 0.75], ["to", 1], ["alive", undefined], ["alive", undefined], ["to", 0.25], ["release", undefined],
  ]);
});

test("the scroll direction can be reversed", (t) => {
  const { mouse, on, sent, frame } = setUp(t);
  on.scroll({ x: 4, y: 10, speed: 0 });
  frame();
  mouse.isScrollReversed = true;
  on.scroll({ x: 4, y: 10, speed: 0 });
  frame();
  assert.deepEqual(sent, [{ t: "scroll", x: -4 * slow, y: -10 * slow }, { t: "scroll", x: 4 * slow, y: 10 * slow }]);
});

test("scrolling goes to what is under the fingers, and slows down after a throw", (t) => {
  const { on, sent, frame } = setUp(t);
  on.scrollStart({ point });
  on.scroll({ x: 0, y: -10, speed: 0 });
  frame();
  assert.deepEqual(sent, [{ t: "to", x: 0.5, y: 0.25 }, { t: "scroll", x: 0, y: 10 * slow }]);
  on.fling({ x: 0, y: -1 });
  for (let i = 0; i < 200; i++) frame();
  const thrown = sent.slice(2);
  assert.ok(thrown.length > 50 && thrown.length < 150, `${thrown.length} steps`);
  assert.ok(Math.abs(thrown.at(-1).y) < Math.abs(thrown[0].y) / 10);
  const count = sent.length;
  on.fling({ x: 0, y: -1 });
  frame();
  on.touch();
  frame(), frame(), frame();
  assert.ok(sent.length <= count + 1, "a touch stops the page");
});

test("slow scrolling is exact, fast goes further, and the size of the picture does not matter", (t) => {
  const { mouse, on, sent, frame } = setUp(t);
  mouse.screen.sizeOfDisplay = { width: 4000, height: 2000 };
  on.scroll({ x: 0, y: -10, speed: 0.05 });
  assert.equal(sent[0].y, 10 * scrollGain(0.05));
  assert.ok(slow <= 1 && scrollGain(0.05) < slow * 1.1 && scrollGain(1) === slow * 2 && scrollGain(9) === slow * 2.5);
  frame(), frame();
  on.scroll({ x: 0, y: -9000, speed: 9 });
  assert.equal(sent.at(-1).y, 2000, "never more than the Mac accepts");
  frame(), frame();
  const count = sent.length;
  on.fling({ x: 0, y: -0.2 });
  frame(), frame();
  assert.equal(sent.length, count, "a slow scroll stops when the fingers lift");
});

test("nothing is sent without permission, during a test, or after the connection ended", (t) => {
  const { mouse, on, sent, moves, frame, blocked } = setUp(t);
  const doEverything = () => {
    on.tap({ point, count: 1 }), on.longPress({ point }), on.holdStart({ point }), on.holdMove({ from: point, to: point, time: 1 });
    on.holdEnd(), on.scrollStart({ point }), on.scroll({ x: 1, y: 1, speed: 1 }), on.fling({ x: 1, y: 1 }), frame(), frame();
  };
  mouse.handle({ t: "control", allowed: false });
  mouse.mode = "trackpad";
  doEverything();
  assert.equal(blocked(), 4);
  on.move({ from: point, to: point, time: 1 });
  assert.equal(moves.length, 1, "the picture can still be moved");
  mouse.handle({ t: "control", allowed: true });
  mouse.isPaused = true;
  doEverything();
  mouse.isPaused = false;
  mouse.reset();
  doEverything();
  assert.deepEqual(sent, []);
});

test("the view follows the cursor only when it nears the edge", () => {
  const stage = { width: 400, height: 600 };
  const view = { zoom: 4, x: 0.5, y: 0.5 };
  assert.equal(reveal(view, { x: 0.52, y: 0.5 }, stage, 1.5), view);
  const moved = reveal(view, { x: 0.7, y: 0.5 }, stage, 1.5);
  assert.ok(Math.abs(toStage({ x: 0.7, y: 0.5 }, moved, stage, 1.5).x - 340) < 1e-6);
});

test("a swipe shows the next desktop, like on a Mac's trackpad", (t) => {
  const { on, mouse, sent, blocked } = setUp(t);
  mouse.mode = "trackpad";
  for (const way of ["left", "right", "up"]) on.swipe({ way, point });
  assert.deepEqual(sent, [
    { t: "key", key: "right", mods: ["ctrl"] },
    { t: "key", key: "left", mods: ["ctrl"] },
    { t: "mac", do: "mission-control" },
  ]);
  mouse.handle({ t: "control", allowed: false });
  on.swipe({ way: "left", point });
  assert.equal(sent.length, 3);
  assert.equal(blocked(), 1);
});

test("direct: a swipe first puts the cursor on the display that is shown", (t) => {
  const { on, sent } = setUp(t);
  on.swipe({ way: "left", point });
  assert.deepEqual(sent, [
    { t: "to", x: 0.5, y: 0.25 },
    { t: "key", key: "right", mods: ["ctrl"] },
  ]);
});

test("direct on Windows: one finger scrolls what is under it, and the page follows the finger", (t) => {
  const { mouse, screen, on, sent, moves, frame } = setUp(t);
  mouse.isTouchLike = true;
  on.touch();
  on.move({ from: point, to: { x: 200, y: 70 }, time: 16 });
  on.move({ from: { x: 200, y: 70 }, to: { x: 200, y: 90 }, time: 16 });
  frame();
  assert.deepEqual(moves, []);
  assert.deepEqual(sent[0], { t: "to", x: 0.5, y: 0.25 }, "where the finger started");
  const scrolled = sent.filter((one) => one.t === "scroll").reduce((sum, one) => sum + one.y, 0);
  assert.ok(Math.abs(scrolled - (40 * screen.pixelsAcross) / screen.sizeOfDisplay.width) < 1e-9);
  const before = sent.length;
  on.moveEnd({ x: 0, y: 1 });
  for (let i = 0; i < 5; i++) frame();
  assert.ok(sent.length > before && sent.at(-1).y > 0, "it keeps going after a flick");
  on.touch();
  const stopped = sent.length;
  for (let i = 0; i < 5; i++) frame();
  assert.ok(sent.length <= stopped + 1, "a touch stops it");
});

test("direct on Windows: a zoomed picture is dragged, and two fingers follow too", (t) => {
  const { mouse, screen, on, sent, moves, frame } = setUp(t);
  mouse.isTouchLike = true;
  screen.isZoomed = true;
  on.touch();
  on.move({ from: point, to: { x: 210, y: 50 }, time: 16 });
  on.moveEnd({ x: 1, y: 0 });
  frame();
  assert.equal(moves.length, 1);
  assert.deepEqual(sent, []);
  on.scroll({ x: 0, y: 20 });
  frame();
  assert.ok(sent.at(-1).y > 0);
});

test("direct on Windows: a long press shows where it is, and waits to see whether it drags", (t) => {
  const { mouse, on, sent, frame } = setUp(t);
  assert.equal(on.waitsAfterLongPress(), false, "the Mac right-clicks at once");
  mouse.isTouchLike = true;
  assert.equal(on.waitsAfterLongPress(), true);
  on.pressed({ point });
  frame();
  assert.deepEqual(sent, [{ t: "to", x: 0.5, y: 0.25 }]);
});

test("on Windows, three fingers sideways switch desktops with the Windows key too", (t) => {
  const { mouse, on, sent } = setUp(t);
  mouse.isTouchLike = true;
  mouse.mode = "trackpad";
  on.swipe({ way: "left", point });
  assert.deepEqual(sent, [{ t: "key", key: "right", mods: ["ctrl", "cmd"] }]);
});
