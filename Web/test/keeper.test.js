import assert from "node:assert/strict";
import test from "node:test";
import { Keeper } from "../js/keeper.js";

/** A page whose time only passes when told to. The Mac answers while `mac.isThere`. */
function setUp() {
  let now = 0;
  let id = 0;
  let timers = [];
  const add = (action, delay, every) => {
    timers.push({ id: ++id, action, at: now + delay, every });
    return id;
  };
  const clear = (gone) => (timers = timers.filter((timer) => timer.id !== gone));
  const clock = {
    performance: { now: () => now },
    setTimeout: (action, delay) => add(action, delay),
    setInterval: (action, delay) => add(action, delay, delay),
    clearTimeout: clear,
    clearInterval: clear,
  };
  const pass = (time) => {
    const end = now + time;
    for (;;) {
      const next = timers.filter((timer) => timer.at <= end).sort((a, b) => a.at - b.at)[0];
      if (!next) break;
      now = Math.max(now, next.at);
      if (next.every) next.at = now + next.every;
      else clear(next.id);
      next.action();
    }
    now = end;
  };
  const events = [];
  const mac = { isThere: true };
  const keeper = new Keeper({
    clock,
    connect() {
      events.push(["connect", now]);
      keeper.connecting();
      if (mac.isThere) keeper.live();
      else add(() => keeper.ended("unreachable", true), 100);
    },
    ping() {
      if (mac.isThere) add(() => keeper.heard(), 20);
      return true;
    },
    onSlow: (isSlow) => events.push([isSlow ? "slow" : "fine", now]),
    onDead: () => (events.push(["dead", now]), keeper.ended("lost", true)),
  });
  keeper.connect();
  return { keeper, mac, pass, events, take: () => events.splice(0), skip: (time) => (now += time) };
}
const names = (events) => events.map(([name]) => name);

test("a living connection is left alone, also after a break", () => {
  const { keeper, pass, take, skip } = setUp();
  take();
  pass(60_000);
  keeper.sleep();
  skip(10_000);
  keeper.wake();
  pass(60_000);
  assert.deepEqual(take(), []);
});

test("silence first dims the picture, and a late answer brings it back", () => {
  const { mac, pass, take } = setUp();
  take();
  mac.isThere = false;
  pass(5000);
  assert.deepEqual(names(take()), ["slow"]);
  mac.isThere = true;
  pass(3000);
  assert.deepEqual(names(take()), ["fine"]);
});

test("a dead connection is replaced, and tries get rarer but do not stop", () => {
  const { keeper, mac, pass, take } = setUp();
  take();
  mac.isThere = false;
  pass(9000);
  const events = take();
  assert.deepEqual(names(events).slice(0, 3), ["slow", "dead", "connect"]);
  assert.ok(events[1][1] <= 7600, `noticed after ${events[1][1]} ms`);
  pass(60_000);
  assert.ok(keeper.isStuck);
  const tries = names(take()).length;
  assert.ok(tries > 8 && tries < 16, `${tries} tries in a minute`);
  mac.isThere = true;
  pass(6000);
  assert.deepEqual(names(take()), ["connect"]);
  assert.ok(!keeper.isStuck);
});

test("coming back to a dead connection replaces it quickly", () => {
  const { keeper, mac, pass, take, skip } = setUp();
  keeper.sleep();
  mac.isThere = false;
  skip(300_000);
  take();
  keeper.wake();
  pass(1400);
  assert.deepEqual(take(), []);
  mac.isThere = true;
  pass(200);
  assert.deepEqual(names(take()), ["dead", "connect"]);
});

test("a pause that iOS did not announce is noticed too", () => {
  const { mac, pass, take, skip } = setUp();
  take();
  mac.isThere = false;
  skip(60_000);
  pass(1600);
  assert.deepEqual(names(take()), ["dead", "connect"]);
});

test("nothing is tried while the page is hidden", () => {
  const { keeper, mac, pass, take } = setUp();
  mac.isThere = false;
  keeper.ended("lost", true);
  keeper.sleep();
  take();
  pass(60_000);
  assert.deepEqual(take(), []);
  mac.isThere = true;
  keeper.wake();
  assert.deepEqual(names(take()), ["connect"]);
});

test("what a person ended comes back only when they return to the page", () => {
  const { keeper, pass, take } = setUp();
  take();
  keeper.ended("ended", true);
  pass(60_000);
  assert.deepEqual(take(), []);
  keeper.wake({ byPerson: false });
  assert.deepEqual(take(), [], "the network came back, not the person");
  keeper.wake();
  assert.deepEqual(names(take()), ["connect"]);
  keeper.ended("wrong-key", false);
  keeper.wake();
  pass(60_000);
  assert.deepEqual(take(), []);
});
