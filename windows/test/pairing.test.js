import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { phoneStore } from "../src/main/phone-store.js";
import { ALLOWED, FailureLimit, PERIOD } from "../src/security/failure-limit.js";
import { cleaned, CODE_LIFE, MAX_WRONG_TRIES, PairingDesk } from "../src/security/pairing-desk.js";
import { PhoneList } from "../src/security/phone-list.js";

const code = (error) => ({ code: error });
const wrong = () => false;
const right = () => true;

function makeDesk() {
  let now = 1000;
  const desk = new PairingDesk({ clock: () => now });
  return { desk, pass: (ms) => (now += ms) };
}

function memory(saved = null) {
  const store = {
    saved,
    isBroken: false,
    load() {
      if (store.isBroken) throw new Error("locked");
      return store.saved;
    },
    save(text) {
      if (store.isBroken) throw new Error("locked");
      store.saved = text;
    },
  };
  return store;
}

test("a code is 4 digits and works once", () => {
  const { desk } = makeDesk();
  assert.throws(() => desk.submit("iPhone", right), code("wrong-code"), "nothing is shown");
  desk.open();
  assert.match(desk.code, /^\d{4}$/);
  const shown = desk.code;
  assert.equal(desk.submit("iPhone", (one) => one === shown), "iPhone");
  assert.equal(desk.stage, "added");
  assert.equal(desk.code, null);
  assert.throws(() => desk.submit("iPhone", right), code("wrong-code"));
});

test("a code expires and is replaced", () => {
  const { desk, pass } = makeDesk();
  desk.open();
  pass(CODE_LIFE);
  assert.throws(() => desk.submit("iPhone", right), code("wrong-code"));
  desk.tick();
  assert.equal(desk.submit("iPhone", right), "iPhone");
});

test("after 10 wrong tries only the laptop can show a new code, also across expiry", () => {
  const { desk, pass } = makeDesk();
  desk.open();
  for (let i = 0; i < MAX_WRONG_TRIES; i++) {
    if (i === 5) {
      pass(CODE_LIFE);
      desk.tick();
    }
    assert.throws(() => desk.submit("x", wrong), code("wrong-code"));
  }
  assert.equal(desk.stage, "blocked");
  assert.throws(() => desk.submit("x", right), code("too-many"));
  pass(CODE_LIFE);
  desk.tick();
  assert.equal(desk.stage, "blocked");
  desk.open();
  assert.equal(desk.submit("x", right), "x");
});

test("a phone's name stays short and plain", () => {
  assert.equal(cleaned("  Sam’s iPhone-2.0 "), "Sam’s iPhone-2.0");
  assert.equal(cleaned("<script>\n\u202e"), "script");
  assert.equal(cleaned("💥"), "iPhone");
  assert.equal([...cleaned(`a${"\u0301".repeat(5000)}`)].length, 30);
});

test("phones are kept, get free names and can be removed", () => {
  const store = memory();
  const list = new PhoneList({ store });
  const first = list.add("iPhone", Buffer.alloc(32, 1));
  assert.equal(list.add("iPhone", Buffer.alloc(32, 2)).name, "iPhone 2");
  const again = new PhoneList({ store });
  assert.deepEqual(again.keyOf(first.id), Buffer.alloc(32, 1));
  again.remove(first.id);
  assert.equal(again.keyOf(first.id), undefined);
  assert.equal(new PhoneList({ store }).phones.length, 1);
});

test("a list that can not be read is never overwritten", () => {
  const store = memory("[]");
  store.isBroken = true;
  const list = new PhoneList({ store });
  assert.equal(list.canBeRead, false);
  assert.throws(() => list.add("iPhone", Buffer.alloc(32)));
  list.remove("any");
  assert.equal(store.saved, "[]");
  store.isBroken = false;
  assert.equal(list.canBeRead, true);
  assert.equal(new PhoneList({ store: memory("nonsense") }).canBeRead, false);
});

test("removing works at once even if saving fails", () => {
  const store = memory();
  const list = new PhoneList({ store });
  const { id } = list.add("iPhone", Buffer.alloc(32, 1));
  store.isBroken = true;
  list.remove(id);
  assert.equal(list.keyOf(id), undefined);
  assert.equal(list.hasSaveProblem, true);
});

test("the phone file is encrypted by Windows, and never taken for empty when it is damaged", () => {
  const folder = mkdtempSync(join(tmpdir(), "thumbdesk-"));
  const path = join(folder, "new", "phones.bin");
  const store = phoneStore(path);
  assert.equal(store.load(), null);
  store.save('["secret é"]');
  assert.ok(!readFileSync(path, "latin1").includes("secret"));
  assert.equal(phoneStore(path).load(), '["secret é"]');
  const data = readFileSync(path);
  data[data.length - 5] ^= 1;
  writeFileSync(path, data);
  assert.throws(() => store.load());
  writeFileSync(path, "x");
  assert.throws(() => store.load());
  assert.equal(new PhoneList({ store }).canBeRead, false);
  rmSync(folder, { recursive: true });
});

test("the failure limit ends, stays small and takes tries back", () => {
  let now = 0;
  const limit = new FailureLimit(() => now);
  for (let i = 0; i < 20; i++) limit.begin("a");
  assert.equal(limit.begin("a"), false);
  now = 1;
  for (let i = 0; i < 2000; i++) limit.begin(`${i}`);
  assert.equal(limit.begin("a"), true, "the oldest address is forgotten");
  for (let i = 0; i < ALLOWED; i++) limit.begin("b");
  assert.equal(limit.begin("b"), false);
  now += PERIOD;
  assert.equal(limit.begin("b"), true);
  for (let i = 0; i < 20; i++) {
    assert.equal(limit.begin("c"), true);
    limit.takeBack("c");
  }
});
