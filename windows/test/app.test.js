// Starts the real app, and looks at its window through Chromium's debugging port, which only this
// test opens. It uses its own settings folder, so it changes nothing.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { createRequire } from "node:module";
import { networkInterfaces, tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";
import { tailscaleAddresses } from "../src/server/addresses.js";

const electron = createRequire(import.meta.url)("electron");
const root = fileURLToPath(new URL("..", import.meta.url));
const pause = (ms) => new Promise((done) => setTimeout(done, ms));

/** Asks until `check` likes the answer, or fails. */
async function until(check) {
  for (let i = 0; i < 100; i++) {
    const found = await check().catch(() => null);
    if (found) return found;
    await pause(200);
  }
  throw new Error("The app did not get there in time");
}

async function evaluate(address, expression) {
  const socket = new WebSocket(address);
  try {
    await new Promise((resolve, reject) => {
      socket.onopen = resolve;
      socket.onerror = reject;
    });
    socket.send(JSON.stringify({ id: 1, method: "Runtime.evaluate", params: { expression, returnByValue: true } }));
    const message = await new Promise((resolve) => (socket.onmessage = resolve));
    return JSON.parse(message.data).result.result.value;
  } finally {
    socket.close();
  }
}

test("the app shows its address, serves the page there, and has Wi-Fi off", { timeout: 60000 }, async (t) => {
  const folder = mkdtempSync(join(tmpdir(), "thumbdesk-app-"));
  const app = spawn(electron, [root, "--remote-debugging-port=0", `--user-data-dir=${folder}`], {
    stdio: ["ignore", "ignore", "pipe"],
  });
  const gone = new Promise((done) => app.on("close", done));
  t.after(async () => {
    app.kill();
    await gone;
    rmSync(folder, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  });
  let log = "";
  app.stderr.on("data", (part) => (log += part));
  const debugging = await until(async () => /DevTools listening on ws:\/\/([^/]+)/.exec(log)?.[1]);
  const target = await until(async () =>
    (await (await fetch(`http://${debugging}/json`)).json()).find((one) => one.url.endsWith("/ui/index.html")),
  );
  const read = (selector) =>
    evaluate(target.webSocketDebuggerUrl, `document.querySelector("${selector}").textContent`);

  const hasTailscale = tailscaleAddresses(networkInterfaces()).length > 0;
  const shown = await until(async () => {
    const text = await read("#tailscale");
    return text !== "Looking…" && text;
  });
  if (hasTailscale) {
    assert.match(shown, /^http:\/\/100\.\d+\.\d+\.\d+:\d+$/);
    assert.equal((await fetch(shown)).status, 200);
  } else assert.match(shown, /Tailscale is off/);

  // The Wi-Fi switch can be used once Windows has reported, and starts off.
  const wifi = await until(async () => {
    const text = await read("#wifi-state");
    return !["", "Checking your network…"].includes(text) && text;
  });
  assert.match(wifi, /Off on this network|not on a private|can’t be recognized/);
  assert.equal(await evaluate(target.webSocketDebuggerUrl, `document.querySelector("#wifi").checked`), false);
  assert.equal(await read("#wifi-address"), "");
});
