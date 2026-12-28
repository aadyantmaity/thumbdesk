import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const html = await readFile(new URL("../index.html", import.meta.url), "utf8");

test("the page fits the whole iPhone screen", () => {
  assert.match(html, /viewport-fit=cover/);
});

test("the page loads nothing from other servers", () => {
  assert.doesNotMatch(html, /(?:src|href)\s*=\s*["']?(?:https?:)?\/\//i);
});
