import assert from "node:assert/strict";
import { test } from "node:test";
import { reloadWhenChanged } from "../js/fresh.js";

test("the page reloads only when the Mac has another one", () => {
  let reloads = 0;
  const check = reloadWhenChanged(() => reloads++);
  assert.equal(check({ t: "page", id: "a" }), false);
  assert.equal(check({ t: "control", allowed: true }), false);
  assert.equal(check({ t: "page", id: "a" }), false, "the same Mac came back");
  assert.equal(reloads, 0);
  assert.equal(check({ t: "page", id: "b" }), true);
  assert.equal(reloads, 1);
});
