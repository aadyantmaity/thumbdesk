// The cases of `KeyboardTests.swift`, with a pretend Windows.
import assert from "node:assert/strict";
import test from "node:test";
import { KeyboardController } from "../src/input/keyboard.js";
import { KEY, keyboardSystem, keyFor, keyInputs } from "../src/input/windows-input.js";

function make() {
  const posted = [];
  const known = { c: { vk: 0x43, modifiers: [] }, "+": { vk: 0xbb, modifiers: ["shift"] } };
  const keyboard = new KeyboardController(
    { post: (events) => posted.push(...events), find: (character) => known[character] ?? null },
    () => Promise.resolve(),
  );
  const done = () => new Promise((resolve) => setImmediate(resolve));
  const short = () => posted.map((one) => (one.type === "text" ? one.text : `${one.type} ${one.vk}`));
  return { keyboard, posted, done, short };
}

const key = (name, mods = []) => ({ t: "key", key: name, mods });
const edit = (remove, s) => ({ t: "edit", delete: remove, s });

test("a shortcut presses and lets go of everything", async () => {
  const { keyboard, done, short } = make();
  keyboard.handle(key("c", ["ctrl", "cmd"]));
  await done();
  assert.deepEqual(short(), ["down 17", "down 91", "down 67", "up 67", "up 91", "up 17"]);
});

test("a character that needs Shift gets it, and an unknown one does nothing", async () => {
  const { keyboard, done, short } = make();
  keyboard.handle(key("é", ["ctrl"]));
  keyboard.handle(key("+", ["ctrl"]));
  await done();
  assert.deepEqual(short(), ["down 17", "down 16", "down 187", "up 187", "up 16", "up 17"]);
});

test("arrows are the real arrow keys", async () => {
  const { keyboard, posted, done } = make();
  keyboard.handle(key("left", ["opt"]));
  await done();
  assert.deepEqual(posted[1], { type: "down", vk: 0x25, extended: true });
  assert.deepEqual(posted.at(-1), { type: "up", vk: 0x12 });
});

test("an edit deletes then types, and new lines and tabs are real keys", async () => {
  const { keyboard, done, short } = make();
  keyboard.handle(edit(2, "a\nb\t"));
  keyboard.handle(edit(0, " end"));
  await done();
  assert.deepEqual(short(), [
    "down 8", "up 8", "down 8", "up 8", "a", "down 13", "up 13", "b", "down 9", "up 9", " end",
  ]);
});

test("text is cut into small parts without breaking emoji", async () => {
  const { keyboard, posted, done } = make();
  const family = "👨‍👩‍👧‍👦";
  const text = `Grüße an euch ${family}${family} 日本語 und noch mehr Text`;
  keyboard.handle(edit(0, text));
  await done();
  const parts = posted.map((one) => one.text);
  assert.equal(parts.join(""), text);
  assert.equal(parts.filter((part) => part.includes(family)).length, 2);
});

test("nothing is typed after a disconnect", async () => {
  const { keyboard, posted, done } = make();
  keyboard.handle(edit(0, "x".repeat(500)));
  keyboard.stop();
  await done();
  assert.equal(posted.length, 1);
  keyboard.handle(key("esc"));
  await done();
  assert.equal(posted.length, 3, "and it still works for the next phone");
});

test("Windows gets the right events", () => {
  const inputs = (event) => keyInputs(event, (vk) => vk + 1000).map((one) => one.u.ki);
  assert.deepEqual(inputs({ type: "up", vk: 0x25, extended: true }), [
    { wVk: 0x25, wScan: 1037, dwFlags: KEY.up | KEY.extended, time: 0, dwExtraInfo: 0 },
  ]);
  const text = inputs({ type: "text", text: "é👍" });
  assert.deepEqual(text.map((one) => one.wScan), [0xe9, 0xe9, 0xd83d, 0xd83d, 0xdc4d, 0xdc4d]);
  assert.ok(text.every((one, i) => one.wVk === 0 && one.dwFlags === KEY.unicode + (i % 2 ? KEY.up : 0)));
});

test("characters are found on the layout", () => {
  assert.deepEqual(keyFor("c", 0x43), { vk: 0x43, modifiers: [] });
  assert.deepEqual(keyFor("@", 0x0651), { vk: 0x51, modifiers: ["ctrl", "opt"] }, "AltGr");
  assert.deepEqual(keyFor("c", -1), { vk: 0x43, modifiers: [] }, "a layout without Latin letters");
  assert.equal(keyFor("é", -1), null);
  // The real layout of this laptop knows the usual shortcuts.
  for (const character of "cvzas") assert.equal(keyboardSystem.find(character)?.vk, character.toUpperCase().charCodeAt(0));
});
