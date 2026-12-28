import assert from "node:assert/strict";
import { test } from "node:test";
let resized;
globalThis.ResizeObserver = class { constructor(f) { resized = f; } observe() {} };
const { Screen } = await import("../js/screen.js");
const element = (more) => Object.assign(new EventTarget(), { style: {}, ...more });
function setUp(width, height) {
  const stage = element({ clientWidth: width, clientHeight: height });
  const counts = { draws: 0, asks: 0 };
  const style = {}; Object.defineProperty(style, "transform", { set() { counts.draws++; } });
  const screen = new Screen({ stage, video: element({ style, videoWidth: 0, videoHeight: 0 }), backdrop: element({ width: 0, height: 0 }), onAsk: () => (counts.asks++, true) });
  const size = (w, h) => (Object.assign(stage, { clientWidth: w, clientHeight: h }), resized());
  return { screen, size, counts };
}
for (const [name, w, h, small] of [["sideways", 780, 340, 130], ["upright", 393, 600, 210]]) {
  test(`Done brings the earlier zoom back (${name})`, (t) => {
    const { screen, size } = setUp(w, h);
    screen.move({ from: { x: w / 2, y: h / 2 }, to: { x: w / 2, y: h / 2 }, factor: 2 });
    screen.showWhole(); size(w, small); // the keyboard opens
    screen.stopTyping(); size(w, h); // Done: blur comes before the keyboard has gone
    assert.ok(Math.abs(screen.view.zoom - 2) < 0.01);
  });
}
test("a cursor at the edge of the whole display redraws nothing", () => {
  const { screen, counts } = setUp(393, 600);
  counts.draws = 0;
  for (let i = 0; i < 60; i++) screen.reveal({ x: 0.95, y: 0.5 });
  assert.equal(counts.draws, 0);
});
