import { canRetry, codeFromHash, deviceName, messageFor, pair, savedKey } from "./pairing.js";
import { Panel } from "./panel.js";
import { connect } from "./rtc.js";
import { followKeyboard, Screen } from "./screen.js";
import { setLowBuffer, SpeedTest } from "./speedtest.js";

const video = document.querySelector("#screen");
const notice = document.querySelector("#notice");
const message = document.querySelector("#message");
const number = document.querySelector("#number");
const action = document.querySelector("#action");
const screen = new Screen({
  stage: document.querySelector("#stage"),
  backdrop: document.querySelector("#backdrop"),
  video,
  onAsk: (region) => connection?.send({ t: "view", ...region }) ?? false,
});
const panel = new Panel({ onTest: (isRunning) => screen.pause(isRunning) });
let connection;
let test;
let key = savedKey.read();
/** The one-time code from the link, until it is used. */
let code;
let pairing;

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
addEventListener("pagehide", () => connection?.close());
addEventListener("pageshow", (event) => event.persisted && start());
takeCode();
start();
