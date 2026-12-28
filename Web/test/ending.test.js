import assert from "node:assert/strict";
import { mock, test } from "node:test";
import { watchGestures } from "../js/gestures.js";
import { Keeper } from "../js/keeper.js";
import { Keyboard } from "../js/keyboard.js";
import { Mouse } from "../js/mouse.js";

function fingers(on) {
  const target = new EventTarget();
  target.getBoundingClientRect = () => ({ left: 0, top: 0 });
  const cancel = watchGestures(target, on);
  let now = 1000;
  const send = (type, pointerId, x, y) => {
    const event = new Event(type);
    Object.defineProperty(event, "timeStamp", { value: (now += 8) });
    target.dispatchEvent(Object.assign(event, { pointerId, clientX: x, clientY: y, button: 0, isPrimary: pointerId === 1 }));
  };
  return { send, cancel };
}
const recorder = (calls) => new Proxy({}, { get: (_, name) => (value) => calls.push([name, value]) });

for (const [name, dx, dy] of [["straight", 5, 0], ["slightly sideways", 5, 0.7], ["diagonal", 4, -3.4]]) {
  test(`pinch with a resting thumb zooms (${name})`, () => {
    const calls = [];
    const { send } = fingers(recorder(calls));
    send("pointerdown", 1, 100, 300), send("pointerdown", 2, 140, 300 + (dy / dx) * 40);
    for (let i = 1; i <= 25; i++) send("pointermove", 2, 140 + i * dx, 300 + (dy / dx) * 40 + i * dy);
    const names = [...new Set(calls.map(([n]) => n))].filter((n) => n !== "touch");
    assert.deepEqual(names, ["zoom"]);
  });
}

test("a thrown page stops when the gesture is ended (page hidden, connection slow)", () => {
  const frames = { list: [], requestAnimationFrame: (f) => frames.list.push(f), now: 0, performance: { now: () => frames.now } };
  const run = (time) => { frames.now += time; for (const f of frames.list.splice(0)) f(frames.now); };
  const sent = [];
  const mouse = new Mouse({ frames, send: (m) => sent.push(m), onBlocked() {}, screen: { sizeOfDisplay: { width: 400, height: 250 }, reveal() {} } });
  mouse.handle({ t: "control", allowed: true });
  const { send, cancel } = fingers(mouse.gestures);
  send("pointerdown", 1, 100, 300), send("pointerdown", 2, 160, 300);
  for (let y = 290; y > 200; y -= 10) send("pointermove", 1, 100, y), send("pointermove", 2, 160, y);
  send("pointerup", 1), send("pointerup", 2);
  run(16), run(16);
  cancel(); // what goAway() does
  sent.length = 0;
  run(600_000); // ten minutes in another app
  for (let i = 0; i < 200; i++) run(16);
  assert.ok(sent.length <= 1, "one step may already be waiting");
});

function keeperOnClock() {
  let now = 0, id = 0, timers = [];
  const add = (action, delay, every) => (timers.push({ id: ++id, action, at: now + delay, every }), id);
  const clear = (gone) => (timers = timers.filter((t) => t.id !== gone));
  const clock = { performance: { now: () => now }, setTimeout: (a, d) => add(a, d), setInterval: (a, d) => add(a, d, d), clearTimeout: clear, clearInterval: clear };
  const pass = (time) => {
    const end = now + time;
    for (;;) {
      const next = timers.filter((t) => t.at <= end).sort((a, b) => a.at - b.at)[0];
      if (!next) break;
      now = Math.max(now, next.at);
      if (next.every) next.at = now + next.every; else clear(next.id);
      next.action();
    }
    now = end;
  };
  const events = [], mac = { isThere: true };
  const keeper = new Keeper({
    clock, connect() { events.push(`connect@${now}`); keeper.connecting(); keeper.live(); },
    ping() { if (mac.isThere) add(() => keeper.heard(), 20); return true; },
    onSlow: (is) => events.push(is ? "slow" : "fine"), onDead: () => (events.push("dead"), keeper.ended("lost", true)),
  });
  keeper.connect();
  return { keeper, mac, pass, events, now: () => now };
}

test("silence, then leaving and returning: an answer brings the picture back", () => {
  const { keeper, mac, pass, events } = keeperOnClock();
  events.length = 0;
  mac.isThere = false, pass(5000);
  keeper.sleep(), pass(500);
  mac.isThere = true, keeper.wake(), pass(60_000);
  assert.deepEqual(events, ["slow", "fine"]);
});

test("a Mac that is about to sleep is not called back at once", () => {
  const { keeper, pass, events, now } = keeperOnClock();
  pass(10_000), (events.length = 0);
  const start = now();
  keeper.ended("asleep", true), pass(2000);
  assert.deepEqual(events, []);
});

test("an arrow that was held stops when the keyboard closes", (t) => {
  mock.timers.enable({ apis: ["setTimeout"] });
  t.after(() => mock.timers.reset());
  const arrow = Object.assign(new EventTarget(), { dataset: { key: "right", repeats: "" } });
  const field = Object.assign(new EventTarget(), { value: "", setSelectionRange() {}, setAttribute() {}, focus: () => field.dispatchEvent(new Event("focus")), blur: () => field.dispatchEvent(new Event("blur")) });
  const sent = [];
  const keyboard = new Keyboard({ field, keys: { hidden: true, querySelectorAll: (s) => (s === "button" ? [arrow] : []) }, send: (m) => sent.push(m), onBlocked() {}, onChange() {} });
  keyboard.handle({ t: "control", allowed: true }), keyboard.open();
  arrow.dispatchEvent(new Event("pointerdown"));
  mock.timers.tick(600), keyboard.close(), (sent.length = 0);
  for (let i = 0; i < 100; i++) mock.timers.tick(100);
  assert.equal(sent.length, 0);
});
