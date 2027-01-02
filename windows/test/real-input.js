// `npm run test:input`: real clicks and keys into a window of the test's own. Do not touch the mouse or
// keyboard for the few seconds it takes. It puts the pointer and the clipboard's text back.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import test from "node:test";

const electron = createRequire(import.meta.url)("electron");

test("Windows moves, clicks, scrolls and types what the phone asks for", { timeout: 60000 }, async () => {
  const folder = fileURLToPath(new URL("input-window", import.meta.url));
  const app = spawn(electron, [folder], { stdio: ["ignore", "pipe", "ignore"] });
  let output = "";
  app.stdout.on("data", (part) => (output += part));
  // Never left running: it types for real.
  const limit = setTimeout(() => app.kill(), 30000);
  await new Promise((done) => app.on("close", done));
  clearTimeout(limit);
  const result = JSON.parse(/RESULT (.*)/.exec(output)?.[1] ?? '{"problem":"no result"}');
  assert.equal(result.problem, undefined);
  assert.deepEqual(result.off, { x: 0, y: 0 }, "the pointer lands on the right pixel");
  const text = "Hello wörld 👍\n日!";
  assert.equal(result.text, text + text);
  assert.deepEqual(result.seen.filter((one) => one !== "wheel1"), ["click", "click", "dblclick", "contextmenu"]);
  assert.ok(result.seen.includes("wheel1"), "a negative scroll moves down the page");
});
