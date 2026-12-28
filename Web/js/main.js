import { canRetry, keyFromHash, messageFor } from "./pairing.js";
import { Panel } from "./panel.js";
import { connect } from "./rtc.js";
import { followKeyboard, Screen } from "./screen.js";
import { setBuffer, SpeedTest } from "./speedtest.js";

const video = document.querySelector("#screen");
const notice = document.querySelector("#notice");
const message = document.querySelector("#message");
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

function show(text, button, onPress) {
  message.textContent = text;
  action.hidden = !button;
  action.textContent = button ?? "";
  action.onclick = onPress ?? null;
  notice.hidden = false;
}

function fail(code) {
  video.srcObject = null;
  panel.use(null);
  show(messageFor(code), canRetry(code) ? "Try Again" : null, start);
}

function start() {
  connection?.close();
  screen.restart();
  const key = keyFromHash(location.hash);
  if (!key) return fail("no-key");
  show("Connecting to your Mac…");
  connection = connect({
    key,
    onStream(stream) {
      video.srcObject = stream;
      setBuffer(connection.pc, { isSmooth: panel.isSmooth });
      // Safari can refuse to play by itself, for example in Low Power Mode.
      video.play().catch((error) => {
        if (error.name === "NotAllowedError") {
          show("Your Mac’s screen is ready.", "Show Screen", () => video.play());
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
  panel.use({ pc: connection.pc, test });
  screen.refresh();
});
// A newly scanned code can open in a tab that is already on this page.
followKeyboard(document.documentElement);
addEventListener("hashchange", start);
addEventListener("pagehide", () => connection?.close());
addEventListener("pageshow", (event) => event.persisted && start());
start();
