import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { Guide } from "../js/guide.js";

function make(seen = []) {
  const parts = ["trackpad", "direct"].map((mode) => ({ hidden: true, dataset: { guide: mode } }));
  const button = {};
  const guide = { hidden: true, focus() {}, querySelector: () => button, querySelectorAll: () => parts };
  const behind = { inert: false };
  const saved = [];
  const it = new Guide({ guide, behind, isSeen: (mode) => seen.includes(mode), onSeen: (mode) => saved.push(mode) });
  return { it, guide, behind, saved, button, shown: () => parts.filter((part) => !part.hidden).map((part) => part.dataset.guide) };
}

test("the guide comes up once for each mode", () => {
  const { it, guide, behind, saved, button, shown } = make();
  it.offer("trackpad");
  assert.equal(guide.hidden, false);
  assert.equal(behind.inert, true);
  assert.deepEqual(shown(), ["trackpad"]);
  assert.deepEqual(saved, []);
  button.onclick();
  assert.equal(guide.hidden, true);
  assert.equal(behind.inert, false);
  it.offer("trackpad");
  assert.equal(guide.hidden, true);
  it.offer("direct");
  assert.deepEqual(shown(), ["direct"]);
  button.onclick();
  assert.deepEqual(saved, ["trackpad", "direct"]);
});

test("the guide can be opened again", () => {
  const { it, guide, saved, button } = make(["trackpad"]);
  it.offer("trackpad");
  assert.equal(guide.hidden, true);
  it.open("trackpad");
  assert.equal(guide.hidden, false);
  button.onclick();
  assert.deepEqual(saved, []);
});

test("the page has a guide for both modes", async () => {
  const html = await readFile(new URL("../index.html", import.meta.url), "utf8");
  for (const mode of ["trackpad", "direct"]) assert.match(html, new RegExp(`data-guide="${mode}"`));
});
