import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { APPS, buttonsFor, SETS } from "../js/app-buttons.js";

/** Reads what the Mac accepts from its own source, so the two can not drift apart. */
const source = (name) => readFileSync(new URL(`../../HostCore/Sources/HostCore/${name}`, import.meta.url), "utf8");
const names = (text) => text.split(",").map((name) => name.trim());
const keys = names(source("Input/KeyboardController.swift").match(/enum Special: String \{\s*case ([^\n]+)/)[1]);
const mods = [...source("Input/KeyboardController.swift").matchAll(/"(\w+)": \./g)].map(([, name]) => name);
const cases = source("Desktop/Desktop.swift").match(/enum MacAction[^{]+\{([\s\S]*?)\n\n/)[1];
const actions = [...cases.matchAll(/case (.+)/g)].flatMap(([, list]) =>
  names(list).map((name) => name.match(/"(.+)"/)?.[1] ?? name),
);

test("the lists were found in the Mac's source", () => {
  assert.ok(keys.includes("esc") && keys.includes("up"));
  assert.deepEqual([...mods].sort(), ["cmd", "ctrl", "opt", "shift"]);
  assert.ok(actions.includes("mission-control") && actions.includes("play") && actions.includes("sleep"));
});

test("every shortcut is one the Mac accepts", () => {
  for (const bundleId of [...Object.keys(APPS), "unknown.app"]) {
    const buttons = buttonsFor(bundleId);
    assert.ok(buttons.length >= 3 && buttons.length <= 7, bundleId);
    for (const button of buttons) {
      const where = `${bundleId}: ${button.label}`;
      if (button.action) {
        assert.ok(actions.includes(button.action), where);
        assert.ok(!["sleep", "lock"].includes(button.action), `${where} needs its own place`);
        continue;
      }
      assert.ok(button.key.length === 1 || keys.includes(button.key), where);
      assert.equal(button.key, button.key.toLowerCase(), where);
      assert.ok(button.mods.every((mod) => mods.includes(mod)), where);
      assert.equal(new Set(button.mods).size, button.mods.length, where);
    }
  }
});

test("every app names a set, and every set is used", () => {
  const used = new Set(["other"]);
  for (const entry of Object.values(APPS)) {
    const [set, changes] = [entry].flat();
    assert.ok(SETS[set], set);
    for (const label of Object.keys(changes ?? {})) assert.ok(SETS[set][label], `${set}: ${label}`);
    used.add(set);
  }
  assert.deepEqual([...used].sort(), Object.keys(SETS).sort());
});

test("unknown apps get useful buttons, and own shortcuts replace the usual ones", () => {
  assert.deepEqual(buttonsFor("constructor"), buttonsFor("unknown.app"));
  assert.deepEqual(buttonsFor("unknown.app")[0], { label: "Copy", key: "c", mods: ["cmd"] });
  const start = buttonsFor("com.microsoft.Powerpoint").find(({ label }) => label === "Start");
  assert.deepEqual(start, { label: "Start", key: "enter", mods: ["cmd", "shift"] });
});
