// Starts the real app, and looks at its window through Chromium's debugging port, which only this
// test opens. It uses its own settings folder, so it changes nothing.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createRequire } from "node:module";
import { networkInterfaces, tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import test from "node:test";
import { ask } from "../../Web/js/api.js";
import { pair } from "../../Web/js/pairing.js";
import { askHello, requestAnswer } from "../../Web/js/rtc.js";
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

/** Starts the app with its settings in `folder`, and returns ways to look into its window. */
async function start(running, folder) {
  const app = spawn(electron, [root, "--remote-debugging-port=0", `--user-data-dir=${folder}`], {
    stdio: ["ignore", "ignore", "pipe"],
  });
  const gone = new Promise((done) => app.on("close", done));
  let log = "";
  app.stderr.on("data", (part) => (log += part));
  const stop = async () => {
    app.kill();
    await gone;
  };
  running.push(stop);
  const debugging = await until(async () => /DevTools listening on ws:\/\/([^/]+)/.exec(log)?.[1]);
  const target = await until(async () =>
    (await (await fetch(`http://${debugging}/json`)).json()).find((one) => one.url.endsWith("/ui/index.html")),
  );
  const run = (expression) => evaluate(target.webSocketDebuggerUrl, expression);
  const read = (selector) => run(`document.querySelector("${selector}").textContent`);
  const press = (selector) => run(`document.querySelector("${selector}").click()`);
  const address = await until(async () => {
    const text = await read("#tailscale");
    return text !== "Looking…" && text;
  });
  return { run, read, press, address, stop };
}

/** What the phone does, with its own code from `Web/`. */
function phoneAt(address) {
  const host = new URL(address).host;
  const fetcher = (path, options) =>
    fetch(address + path, { ...options, headers: { ...options.headers, Origin: address } });
  const asker = (path, body) => ask(path, body, fetcher);
  return {
    pair: (code) => pair(code, "iPhone", asker, host),
    connect: async (phone) =>
      requestAnswer(await askHello(asker), phone, "v=0\r\nm=video 9 X 96\r\n", asker, host),
  };
}

test("the app serves the page, pairs a phone, remembers it and removes it", { timeout: 90000 }, async (t) => {
  const folder = mkdtempSync(join(tmpdir(), "thumbdesk-app-"));
  const running = [];
  // In this order: the folder can only go when no app uses it any more.
  t.after(async () => {
    await Promise.all(running.map((stop) => stop()));
    rmSync(folder, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  });
  const first = await start(running, folder);

  // The Wi-Fi switch can be used once Windows has reported, and starts off.
  const wifi = await until(async () => {
    const text = await first.read("#wifi-state");
    return !["", "Checking your network…"].includes(text) && text;
  });
  assert.match(wifi, /Off on this network|not on a private|can’t be recognized/);
  assert.equal(await first.run(`document.querySelector("#wifi").checked`), false);

  // With Wi-Fi off, there is only an address to test with if Tailscale is on.
  if (!tailscaleAddresses(networkInterfaces()).length) return t.skip("Tailscale is off");
  assert.match(first.address, /^http:\/\/100\.\d+\.\d+\.\d+:\d+$/);
  assert.equal((await fetch(first.address)).status, 200);

  await first.press("#connect");
  const code = await until(async () => /^\d{4}$/.exec(await first.read("#code"))?.[0]);
  assert.equal(await first.read("#pairing-address"), first.address);
  assert.ok(await until(() => first.run(`document.querySelector("#qr").naturalWidth > 0`)), "the QR code shows");
  const phone = await phoneAt(first.address).pair(code);
  await until(async () => (await first.read("#pairing-text")) === "iPhone was added.");
  assert.match(await first.read("#phones"), /^iPhoneAdded /);

  // Saved, and encrypted by Windows. The app is then killed, as a crash would.
  const saved = readFileSync(join(folder, "phones.bin"), "latin1");
  assert.ok(!saved.includes("iPhone") && !saved.includes(phone.id));
  await first.stop();

  const second = await start(running, folder);
  assert.match(await second.read("#phones"), /^iPhoneAdded /);
  // The key still works. Only the screen is missing until step 3.
  await assert.rejects(phoneAt(second.address).connect(phone), { code: "failed" });
  await second.press("#phones button");
  await until(async () => (await second.read("#phones")) === "None yet.");
  await assert.rejects(phoneAt(second.address).connect(phone), { code: "wrong-key" });
});
