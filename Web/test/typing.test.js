import assert from "node:assert/strict";
import { test } from "node:test";
import { Keyboard } from "../js/keyboard.js";
import { characters, difference, Modifiers, pieces, plain } from "../js/typing.js";
import { fit, toStage, typingSpot, zoomToTyping } from "../js/view.js";

test("only what changed is sent", () => {
  assert.deepEqual(difference("I am", "I am here"), { delete: 0, s: " here" });
  assert.deepEqual(difference("helo", "hello "), { delete: 1, s: "lo " });
  assert.deepEqual(difference("teh", "the "), { delete: 2, s: "he " });
  assert.deepEqual(difference("abc", "ab"), { delete: 1, s: "" });
  assert.deepEqual(difference("same", "same"), { delete: 0, s: "" });
  assert.deepEqual(difference("日本", "日本語"), { delete: 0, s: "語" });
});

test("an emoji of several parts is one character to delete", () => {
  assert.deepEqual(difference("hi 👨‍👩‍👧", "hi "), { delete: 1, s: "" });
  assert.deepEqual(difference("👍", "👍🏽"), { delete: 1, s: "👍🏽" });
  assert.equal(characters("e\u0301🇩🇪").length, 2);
});

test("long text goes in messages the Mac accepts, and nothing is lost", () => {
  const text = 'Say "hello" 👨‍👩‍👧 \n'.repeat(200);
  const parts = pieces({ delete: 2500, s: text });
  assert.equal(parts.map(({ s }) => s).join(""), text);
  assert.equal(parts.reduce((sum, part) => sum + part.delete, 0), 2500);
  assert.ok(parts.findIndex(({ s }) => s) >= parts.findLastIndex((part) => part.delete), "deletes come first");
  for (const part of parts) {
    assert.ok(new TextEncoder().encode(JSON.stringify({ v: 1, t: "edit", ...part })).length <= 1024);
    assert.ok(part.delete <= 1000);
  }
  assert.deepEqual(pieces({ delete: 0, s: "" }), []);
});

test("plain text for Terminal", () => {
  assert.equal(plain("echo “it’s” —help…"), `echo "it's" --help...`);
});

test("a modifier works once, a double tap locks it, another tap lets go", () => {
  const modifiers = new Modifiers();
  modifiers.tap("cmd", 0);
  assert.deepEqual(modifiers.take(), ["cmd"]);
  assert.deepEqual(modifiers.take(), []);
  modifiers.tap("cmd", 1000), modifiers.tap("cmd", 1200);
  assert.equal(modifiers.state("cmd"), "locked");
  modifiers.tap("shift", 1300);
  assert.deepEqual(modifiers.take(), ["cmd", "shift"]);
  assert.deepEqual(modifiers.take(), ["cmd"]);
  modifiers.tap("cmd", 5000);
  assert.deepEqual(modifiers.active, []);
  modifiers.tap("opt", 6000), modifiers.tap("opt", 7000);
  assert.deepEqual(modifiers.active, [], "two slow taps turn it on and off");
});

/** A pretend field and pretend buttons. */
function setUp(buttons = []) {
  const field = Object.assign(new EventTarget(), {
    value: "",
    setSelectionRange() {},
    setAttribute(name, value) {
      this[name] = value;
    },
    focus: () => field.dispatchEvent(new Event("focus")),
    blur: () => field.dispatchEvent(new Event("blur")),
  });
  const keys = { hidden: true, querySelectorAll: () => buttons };
  const sent = [];
  const sideways = Object.assign(new EventTarget(), { matches: false });
  const turn = (isSideways) => {
    sideways.matches = isSideways;
    sideways.dispatchEvent(new Event("change"));
  };
  const told = [];
  const keyboard = new Keyboard({
    field,
    keys,
    sideways,
    send: (message) => sent.push(message),
    onBlocked: () => told.push("blocked"),
    onSideways: () => told.push("sideways"),
    onChange() {},
  });
  keyboard.handle({ t: "control", allowed: true });
  keyboard.open();
  sent.length = 0;
  const change = (edit) => {
    field.value = edit(field.value);
    field.dispatchEvent(new Event("input"));
  };
  const type = (text) => change((value) => value + text);
  return { field, keyboard, sent, change, type, turn, told };
}

test("typing is for an upright iPhone: turning it closes the keyboard", () => {
  const { keyboard, sent, turn, told } = setUp();
  turn(true);
  assert.equal(keyboard.isOpen, false);
  assert.deepEqual(sent, [{ t: "typing", on: false }]);
  keyboard.open();
  assert.equal(keyboard.isOpen, false);
  assert.deepEqual(told, ["sideways"]);
  turn(false);
  assert.equal(keyboard.isOpen, false, "Safari needs a new touch");
  keyboard.open();
  assert.equal(keyboard.isOpen, true);
});

test("typing, autocorrect and deleting reach the Mac", () => {
  const { sent, type, change } = setUp();
  type("t"), type("e"), type("h");
  change((value) => value.slice(0, -3) + "the ");
  change((value) => value.slice(0, -1));
  assert.deepEqual(sent.slice(3), [{ t: "edit", delete: 2, s: "he " }, { t: "edit", delete: 1, s: "" }]);
});

test("Delete works in an empty field, also when the iPhone deletes a whole word at once", () => {
  const { sent, change, field } = setUp();
  change((value) => value.slice(0, -1));
  change(() => "");
  change((value) => value.slice(0, -1));
  assert.deepEqual(sent, Array(3).fill({ t: "edit", delete: 1, s: "" }));
  assert.equal(field.value.length, 8);
});

test("a letter with a held modifier is a shortcut, and is not typed", () => {
  const { sent, type, change, keyboard } = setUp();
  type("hi");
  keyboard.modifiers.tap("ctrl", 0);
  type("C");
  type("x");
  keyboard.modifiers.tap("opt", 0);
  change((value) => value.slice(0, -1));
  keyboard.modifiers.tap("shift", 0);
  type("\n");
  assert.deepEqual(sent.slice(1), [
    { t: "key", key: "c", mods: ["ctrl"] },
    { t: "edit", delete: 0, s: "x" },
    { t: "key", key: "delete", mods: ["opt"] },
    { t: "key", key: "enter", mods: ["shift"] },
  ]);
});

test("a dictated sentence is typed, even with a modifier held", () => {
  const { sent, type, keyboard } = setUp();
  keyboard.modifiers.tap("cmd", 0);
  type("hello there");
  assert.deepEqual(sent, [{ t: "edit", delete: 0, s: "hello there" }]);
  assert.deepEqual(keyboard.modifiers.active, []);
});

test("a modifier is not lost when the iPhone corrects the word before it", () => {
  const button = Object.assign(new EventTarget(), {
    dataset: { mod: "shift" }, setAttribute() {}, classList: { toggle() {} },
  });
  const { sent, type, field, keyboard } = setUp([button]);
  type("teh");
  button.dispatchEvent(new Event("pointerdown"));
  assert.ok(!field.value.includes("teh"), "no word is left to correct");
  assert.deepEqual(keyboard.modifiers.active, ["shift"]);
  sent.length = 0;
  type("\n");
  assert.deepEqual(sent, [{ t: "key", key: "enter", mods: ["shift"] }]);
});

test("text being composed is sent once, when it is chosen", () => {
  const { sent, type, change, field, keyboard } = setUp();
  field.dispatchEvent(new Event("compositionstart"));
  type("n"), type("i");
  keyboard.reset();
  change((value) => value.slice(0, -2) + "日");
  assert.deepEqual(sent, []);
  field.dispatchEvent(new Event("compositionend"));
  assert.deepEqual(sent, [{ t: "edit", delete: 0, s: "日" }]);
});

test("it never deletes text that it did not type", () => {
  const { sent, type, change, keyboard, field } = setUp();
  keyboard.handle({ t: "focus", editing: true, field: 1 });
  type("abc");
  keyboard.handle({ t: "focus", editing: true, field: 1 });
  assert.ok(field.value.endsWith("abc"), "the same field keeps its text for autocorrect");
  keyboard.handle({ t: "focus", editing: true, field: 2 });
  change(() => "");
  assert.deepEqual(sent.at(-1), { t: "edit", delete: 1, s: "" });
});

test("nothing is typed without permission", () => {
  const { sent, keyboard } = setUp();
  keyboard.handle({ t: "control", allowed: false });
  assert.deepEqual(sent, [{ t: "typing", on: false }]);
  keyboard.open();
  keyboard.press("esc");
  assert.equal(sent.length, 1);
});

test("the view zooms to the cursor until text is readable, and never out", () => {
  const stage = { width: 393, height: 240 };
  const shape = 1.54;
  const whole = { zoom: 1, x: 0.5, y: 0.5 };
  const place = { editing: true, x: 0.1, y: 0.4, w: 0.8, h: 0.5, caret: { x: 0.6, y: 0.5, h: 0.018 } };
  const view = zoomToTyping(whole, place, stage, shape);
  const line = 0.018 * fit(stage, shape).height * view.zoom;
  assert.ok(line > 13 && line < 15, `a line is ${line} points tall`);
  const spot = toStage(typingSpot(place), view, stage, shape);
  assert.ok(Math.abs(spot.x - 196.5) < 1 && Math.abs(spot.y - 120) < 1);
  assert.equal(zoomToTyping({ ...whole, zoom: 6 }, place, stage, shape).zoom, 6);
  assert.deepEqual(typingSpot({ editing: false, x: 0.3, y: 0.2, w: 0, h: 0 }), { x: 0.3, y: 0.2 });
  assert.deepEqual(typingSpot({ editing: true, x: 0.2, y: 0.2, w: 0.04, h: 0.02 }), { x: 0.22, y: 0.21000000000000002 });
});

test("an undo by the iPhone deletes nothing on the Mac", () => {
  const { field, sent, type } = setUp();
  type("hello");
  sent.length = 0;
  field.value = field.value.slice(0, -5);
  field.dispatchEvent(Object.assign(new Event("input"), { inputType: "historyUndo" }));
  assert.deepEqual(sent, []);
  type("a");
  assert.deepEqual(sent, [{ t: "edit", delete: 0, s: "a" }]);
});
