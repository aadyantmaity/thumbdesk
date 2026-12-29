import assert from "node:assert/strict";
import { test } from "node:test";
let resized;
globalThis.ResizeObserver = class { constructor(f) { resized = f; } observe() {} };
const { followKeyboard, Screen } = await import("../js/screen.js");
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

test("a scroll that iOS left behind is undone, unless the keyboard is open", (t) => {
  const area = element({ offsetTop: 0, height: 812 });
  const scrolls = [];
  globalThis.window = { innerHeight: 812, visualViewport: area, scrollTo: (...to) => scrolls.push(to) };
  t.after(() => delete globalThis.window);
  const values = {};
  const classes = {};
  const root = { style: { setProperty: (name, value) => (values[name] = value) }, classList: { toggle: (name, on) => (classes[name] = on) } };
  followKeyboard(root);
  assert.deepEqual(scrolls, []);
  area.offsetTop = 62;
  area.dispatchEvent(new Event("scroll"));
  assert.deepEqual(scrolls, [[0, 0]]);
  assert.equal(values["--top"], "0px");
  // The person zoomed the page itself, which is not a keyboard.
  Object.assign(area, { scale: 2, height: 406 });
  area.dispatchEvent(new Event("resize"));
  assert.equal(values["--height"], "812px");
  assert.equal(classes.keyboard, false);
  scrolls.length = 1;
  area.scale = 1;
  area.height = 416; // the keyboard opens
  area.dispatchEvent(new Event("resize"));
  assert.equal(scrolls.length, 1);
  assert.equal(values["--top"], "62px");
  assert.equal(classes.keyboard, true);
});
