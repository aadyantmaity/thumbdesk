import { canRetry, codeFromHash, deviceName, messageFor, pair, savedKey } from "./pairing.js";
import { watchGestures } from "./gestures.js";
import { Mouse } from "./mouse.js";
import { Panel } from "./panel.js";
import { connect } from "./rtc.js";
import { followKeyboard, Screen } from "./screen.js";
import { savedMode, saveMode } from "./settings.js";
import { setLowBuffer, SpeedTest } from "./speedtest.js";

const video = document.querySelector("#screen");
const notice = document.querySelector("#notice");
const message = document.querySelector("#message");
const number = document.querySelector("#number");
const action = document.querySelector("#action");
const stage = document.querySelector("#stage");
const hint = document.querySelector("#hint");
const zoomOut = document.querySelector("#zoom-out");
const screen = new Screen({
  stage,
  backdrop: document.querySelector("#backdrop"),
  video,
  onAsk: (region) => connection?.send({ t: "view", ...region }) ?? false,
  onZoom: (isZoomed) => (zoomOut.hidden = !isZoomed),
});
const mouse = new Mouse({
  screen,
  send: (message) => connection?.send(message),
  onBlocked: () =>
    showHint("To click and scroll, allow mouse control on your Mac: click the Thumbdesk icon, then Allow Mouse Control."),
});
const endGesture = watchGestures(stage, mouse.gestures);
const panel = new Panel({
  onTest(isRunning) {
    endGesture();
    mouse.isPaused = isRunning;
    screen.pause(isRunning);
  },
});
zoomOut.onclick = () => screen.reset();
let connection;
let test;
let key = savedKey.read();
/** The one-time code from the link, until it is used. */
let code;
let pairing;

let hintTimer;
function showHint(text) {
  hint.textContent = text;
  hint.hidden = false;
  clearTimeout(hintTimer);
  hintTimer = setTimeout(() => (hint.hidden = true), 5000);
}

const modeButtons = document.querySelectorAll("#modes button");
function setMode(mode) {
  endGesture();
  mouse.mode = mode;
  for (const button of modeButtons) button.setAttribute("aria-pressed", String(button.dataset.mode === mode));
}
for (const button of modeButtons) {
  button.onclick = () => {
    setMode(button.dataset.mode);
    saveMode(button.dataset.mode);
  };
}
setMode(savedMode());

function show(text, { button, onPress, digits } = {}) {
  message.textContent = text;
  number.textContent = digits ?? "";
  number.hidden = !digits;
  action.hidden = !button;
  action.textContent = button ?? "";
  action.onclick = onPress ?? null;
  notice.hidden = false;
}

function fail(reason) {
  video.srcObject = null;
  endGesture();
  mouse.reset();
  panel.use(null);
  if (reason === "wrong-key") {
    // The Mac removed this phone. A code scanned just now can approve it again.
    key = null;
    savedKey.remove();
    if (code) return start();
  }
  show(messageFor(reason), canRetry(reason) ? { button: "Try Again", onPress: start } : {});
}

/** Takes the code out of the address, so it is not kept in the history or shared by accident. */
function takeCode() {
  code = codeFromHash(location.hash) ?? code;
  if (location.hash) history.replaceState(null, "", location.pathname);
}

async function approve() {
  pairing = new AbortController();
  const { signal } = pairing;
  const used = code;
  code = null;
  show("Connecting to your Mac…");
  try {
    key = await pair(used, deviceName(navigator), {
      signal,
      onNumber: (digits) => show("If your Mac shows this number too, click Allow on your Mac.", { digits }),
    });
    savedKey.write(key);
    start();
  } catch (error) {
    if (!signal.aborted) fail(error.code ?? "failed");
  }
}

function start() {
  pairing?.abort();
  connection?.close();
  mouse.reset();
  screen.restart();
  if (!key) return code ? approve() : fail("no-key");
  show("Connecting to your Mac…");
  connection = connect({
    key,
    onStream(stream) {
      video.srcObject = stream;
      setLowBuffer(connection.pc);
      // Safari can refuse to play by itself, for example in Low Power Mode.
      video.play().catch((error) => {
        if (error.name === "NotAllowedError") {
          show("Your Mac’s screen is ready.", { button: "Show Screen", onPress: () => video.play() });
        }
      });
    },
    onMessage(message) {
      screen.handle(message);
      mouse.handle(message);
      test?.handle(message);
    },
    onEnd: fail,
  });
  test = new SpeedTest({ pc: connection.pc, video, send: connection.send, regionOf: () => screen.region });
}

video.addEventListener("playing", () => {
  notice.hidden = true;
  // The key still works, so the code is not needed.
  code = null;
  panel.use({ pc: connection.pc, test });
  screen.refresh();
});
// A newly scanned code can open in a tab that is already on this page.
followKeyboard(document.documentElement);
addEventListener("hashchange", () => {
  if (!location.hash) return;
  takeCode();
  start();
});
// Leaving Safari in the middle of a drag must not leave the button down.
document.addEventListener("visibilitychange", () => document.hidden && endGesture());
addEventListener("pagehide", () => connection?.close());
addEventListener("pageshow", (event) => event.persisted && start());
takeCode();
start();
