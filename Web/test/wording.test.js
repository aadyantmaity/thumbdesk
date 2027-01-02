import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { messageFor } from "../js/pairing.js";
import { windowsWords } from "../js/wording.js";

test("no message on a Windows laptop speaks of a Mac", () => {
  for (const reason of ["no-key", "wrong-key", "removed", "wrong-code", "foreign", "permission", "ended", "asleep", "dark", "other"]) {
    assert.doesNotMatch(windowsWords(messageFor(reason)), /\bMac\b/, reason);
  }
  assert.equal(windowsWords("Your Mac ended the connection."), "Your laptop ended the connection.");
  assert.equal(windowsWords("Mission Control"), "Task View");
  assert.equal(windowsWords("Done. The results are on your Mac.\nA: 1 ms"), "Done.\nA: 1 ms");
  assert.equal(windowsWords("Macro"), "Macro");
});

test("the sentences that are replaced whole are still the ones on the page", async () => {
  const page = await readFile(new URL("../index.html", import.meta.url), "utf8");
  const main = await readFile(new URL("../js/main.js", import.meta.url), "utf8");
  for (const text of ["Mission Control", "Mac keys", "Swipe sideways to switch desktops"]) assert.ok(page.includes(text), text);
  assert.ok(main.includes("Your Mac is locked. If you can’t unlock it here, unlock it at the Mac."));
});
