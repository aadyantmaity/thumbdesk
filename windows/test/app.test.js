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
/** Set this to try the built app instead, as `npm run test:installer` does. */
const built = process.env.THUMBDESK_EXE;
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
    socket.send(JSON.stringify({ id: 1, method: "Runtime.evaluate", params: { expression, returnByValue: true, awaitPromise: true } }));
    const message = await new Promise((resolve) => (socket.onmessage = resolve));
    return JSON.parse(message.data).result.result.value;
  } finally {
    socket.close();
  }
}

/** Starts an Electron app, and returns ways to look into its window. */
async function launch(running, args, isItsPage, program = electron) {
  const app = spawn(program, [...args, "--remote-debugging-port=0"], { stdio: ["ignore", "ignore", "pipe"] });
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
    (await (await fetch(`http://${debugging}/json`)).json()).find((one) => isItsPage(one.url)),
  );
  const run = (expression) => evaluate(target.webSocketDebuggerUrl, expression);
  const read = (selector) => run(`document.querySelector("${selector}").textContent`);
  const press = (selector) => run(`document.querySelector("${selector}").click()`);
  // What the X in the corner does. A page's own `window.close()` is not the same.
  const closeWindow = () =>
    new Promise((done) =>
      spawn("powershell.exe", ["-NoProfile", "-Command", `(Get-Process -Id ${app.pid}).CloseMainWindow()`]).on("close", done),
    );
  return { run, read, press, stop, closeWindow };
}

/** Starts Thumbdesk with its settings in `folder`. */
async function start(running, folder) {
  const window = await launch(
    running, [...(built ? [] : [root]), `--user-data-dir=${folder}`], (url) => url.endsWith("/ui/index.html"), built || electron,
  );
  const address = await until(async () => {
    const text = await window.read("#tailscale");
    return text !== "Looking…" && text;
  });
  return { ...window, address };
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

  // Closing the window only hides it, and the phone can still get the page.
  await first.closeWindow();
  await pause(1000);
  assert.equal((await fetch(first.address)).status, 200);
  await first.press("#keep-awake");
  await until(() => first.run(`window.thumbdesk.state().then((one) => one.keepAwake)`));

  // Saved, and encrypted by Windows. The app is then killed, as a crash would.
  const saved = readFileSync(join(folder, "phones.bin"), "latin1");
  assert.ok(!saved.includes("iPhone") && !saved.includes(phone.id));
  await first.stop();

  const second = await start(running, folder);
  assert.equal(await second.run(`document.querySelector("#keep-awake").checked`), true);
  assert.match(await second.read("#phones"), /^iPhoneAdded /);
  // The key still works, and only the made-up offer is refused.
  await assert.rejects(phoneAt(second.address).connect(phone), { code: "malformed" });
  await second.press("#phones button");
  await until(async () => (await second.read("#phones")) === "None yet.");
  await assert.rejects(phoneAt(second.address).connect(phone), { code: "wrong-key" });
});

test("the real phone page shows the laptop's screen, stays connected and hears goodbye", { timeout: 90000 }, async (t) => {
  if (!tailscaleAddresses(networkInterfaces()).length) return t.skip("Tailscale is off");
  const folder = mkdtempSync(join(tmpdir(), "thumbdesk-app-"));
  const running = [];
  t.after(async () => {
    await Promise.all(running.map((stop) => stop()));
    rmSync(folder, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
  });
  const laptop = await start(running, join(folder, "laptop"));
  const phonePage = fileURLToPath(new URL("phone", import.meta.url));
  const phone = await launch(
    running, [phonePage, `--user-data-dir=${join(folder, "phone")}`, `--page=${laptop.address}`],
    (url) => url.startsWith(laptop.address),
  );
  const video = (what) => phone.run(`document.querySelector("#screen").${what}`);
  const isShowing = () => phone.run(`document.querySelector("#notice").hidden`);

  await laptop.press("#connect");
  const code = await until(async () => /^\d{4}$/.exec(await laptop.read("#code"))?.[0]);
  await until(() => phone.run(`!document.querySelector("#code").hidden`));
  await phone.run(`const field = document.querySelector("#code");
    field.value = "${code}"; field.dispatchEvent(new Event("input"))`);

  await until(async () => (await video("videoWidth")) > 0 && (await isShowing()));
  assert.ok((await video("videoWidth")) >= 960);
  await until(async () => (await laptop.read("#watching-text")) === "Browser is watching your screen.");
  // Longer than the page waits for an answer before it gives up.
  await pause(9000);
  assert.ok(await isShowing(), await phone.read("#message"));

  // The page knows that this is Windows.
  assert.deepEqual(
    await phone.run(`[...document.querySelectorAll("#keys [data-mod]")].map((one) => one.textContent)`),
    ["Win", "Alt", "Ctrl", "Shift"],
  );
  // The menu lists this app at least, with its icon. Nothing is pressed here.
  await phone.press("#more");
  await until(() => phone.run(`document.querySelector("#app-list img")?.naturalWidth > 0`));
  await phone.press("#more");

  await laptop.press("#disconnect");
  await until(async () => (await phone.read("#message")) === "Your laptop ended the connection.");
  // What the laptop answers to an offer like Safari's: only the address the phone came in on, which
  // is the Tailscale one, and only H.264.
  const answer = await phone.run(`(async () => {
    const { askHello, requestAnswer, waitForGathering } = await import("/js/rtc.js");
    const { savedPhone } = await import("/js/pairing.js");
    const pc = new RTCPeerConnection();
    pc.createDataChannel("control");
    pc.addTransceiver("video", { direction: "recvonly" });
    await pc.setLocalDescription(await pc.createOffer());
    await waitForGathering(pc);
    const sdp = await requestAnswer(await askHello(), savedPhone.read(), pc.localDescription.sdp);
    pc.close();
    return sdp;
  })()`);
  const candidates = answer.split("\r\n").filter((line) => line.startsWith("a=candidate:"));
  assert.ok(candidates.length, "the Tailscale adapter is offered");
  for (const line of candidates) assert.equal(line.split(" ")[4], new URL(laptop.address).hostname);
  assert.match(answer, /a=rtpmap:\d+ H264/);
  assert.doesNotMatch(answer, /VP8|VP9|AV1/);

  await phone.press("#action");
  await until(isShowing);

  await laptop.press("#phones button");
  await until(async () => (await phone.read("#message")).startsWith("This phone was removed"));
});
