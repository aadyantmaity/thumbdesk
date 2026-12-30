// The cases of `MouseTests.swift`, with a pretend Windows.
import assert from "node:assert/strict";
import test from "node:test";
import koffi from "koffi";
import { MouseController, SILENCE_LIMIT } from "../src/input/mouse.js";
import { FLAG, Input, mouseInputs } from "../src/input/windows-input.js";

function make(display = { x: 0, y: 0, width: 1001, height: 501 }) {
  let now = 0;
  const pc = { events: [], display, cursor: { x: 100, y: 100 } };
  const mouse = new MouseController(
    { post: (event) => pc.events.push(event), display: () => pc.display, cursor: () => pc.cursor },
    () => now,
  );
  const names = () => pc.events.map((one) => (one.button ? `${one.button} ${one.type}` : one.type));
  return { pc, mouse, names, pass: (ms) => (now += ms) };
}

const click = (b, n = 1, more = {}) => ({ t: "click", b, n, ...more });

test("a tap clicks in the right place", () => {
  const { pc, mouse } = make();
  mouse.handle(click("left", 1, { x: 0.5, y: 1 }));
  assert.deepEqual(pc.events, [
    { type: "move", x: 500, y: 500 },
    { type: "down", button: "left", x: 500, y: 500, modifiers: [] },
    { type: "up", button: "left", x: 500, y: 500, modifiers: [] },
  ]);
});

test("a second tap nearby lands on the first, so Windows sees a double-click", () => {
  const { pc, mouse } = make();
  mouse.handle(click("left", 1, { x: 0.5, y: 0.5 }));
  mouse.handle(click("left", 2, { x: 0.52, y: 0.5 }));
  assert.equal(pc.events.at(-1).x, 500);
  mouse.handle(click("left", 2, { x: 0.9, y: 0.5 }));
  assert.equal(pc.events.at(-1).x, 900, "far away is another place");
});

test("a drag holds the button, and a click during it ends it first", () => {
  const { mouse, names } = make();
  mouse.handle({ t: "press", x: 0.1, y: 0.1 });
  mouse.handle({ t: "to", x: 0.2, y: 0.2 });
  mouse.handle({ t: "release" });
  mouse.handle({ t: "release" });
  mouse.handle({ t: "press" });
  mouse.handle(click("right"));
  assert.deepEqual(names(), [
    "move", "left down", "move", "left up", "left down", "left up", "right down", "right up",
  ]);
});

test("a silent phone lets go, and so does a disconnect", (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const { mouse, names } = make();
  mouse.handle({ t: "press" });
  t.mock.timers.tick(SILENCE_LIMIT - 1);
  mouse.handle({ t: "alive" });
  t.mock.timers.tick(SILENCE_LIMIT - 1);
  assert.equal(mouse.isHolding, true, "every message starts the wait again");
  t.mock.timers.tick(1);
  assert.equal(mouse.isHolding, false);
  mouse.handle({ t: "press" });
  mouse.release();
  mouse.release();
  assert.deepEqual(names(), ["left down", "left up", "left down", "left up"]);
});

test("the pointer stays on the shared display", () => {
  const { pc, mouse } = make({ x: -1001, y: -200, width: 1001, height: 501 });
  pc.cursor = { x: -500, y: 0 };
  mouse.handle({ t: "by", x: 1, y: -1 });
  assert.deepEqual(pc.events, [{ type: "move", x: -1, y: -200 }]);
  assert.deepEqual(mouse.position, { x: 1, y: 0 });
  mouse.handle({ t: "to", x: 0, y: 0 });
  assert.deepEqual(mouse.position, { x: 0, y: 0 });
});

test("slow scrolling adds up", () => {
  const { pc, mouse } = make({ x: 0, y: 0, width: 1000, height: 512 });
  for (let i = 0; i < 8; i++) mouse.handle({ t: "scroll", x: 0, y: -0.25 / 512 });
  assert.deepEqual(pc.events, [{ type: "scroll", x: 0, y: -1 }, { type: "scroll", x: 0, y: -1 }]);
});

test("Windows gets the right events", () => {
  assert.equal(koffi.sizeof(Input), 40, "the size Windows expects on 64-bit");
  const screen = { desktop: { x: -1920, y: 0, width: 3840, height: 1200 }, isSwapped: false };
  const inputs = (event, more) => mouseInputs(event, { ...screen, ...more }).map((one) => one.u.mi);
  const [move] = inputs({ type: "move", x: 0, y: 600 });
  assert.equal(move.dwFlags, FLAG.move | FLAG.absolute | FLAG.wholeDesktop);
  assert.deepEqual([move.dx, move.dy], [32768, 32768]);
  // Every pixel comes back as itself, the way Windows rounds down.
  for (let x = -1920; x < 1920; x += 7) {
    const [one] = inputs({ type: "move", x, y: 0 });
    assert.equal(Math.floor((one.dx * 3840) / 65536) - 1920, x);
  }
  const down = { type: "down", button: "left" };
  assert.equal(inputs(down)[0].dwFlags, FLAG.leftDown);
  assert.equal(inputs(down, { isSwapped: true })[0].dwFlags, FLAG.rightDown, "a left-handed setting");
  assert.equal(inputs({ type: "up", button: "right" })[0].dwFlags, FLAG.rightUp);
  const scroll = inputs({ type: "scroll", x: 5, y: -7 });
  assert.deepEqual(scroll.map((one) => [one.dwFlags, one.mouseData]), [[FLAG.wheel, -7], [FLAG.sideWheel, -5]]);
});
