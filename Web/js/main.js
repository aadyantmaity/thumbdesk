import { canRetry, keyFromHash, messageFor } from "./pairing.js";
import { Panel } from "./panel.js";
import { connect } from "./rtc.js";
import { setLowBuffer, SpeedTest } from "./speedtest.js";

const video = document.querySelector("#screen");
const notice = document.querySelector("#notice");
const message = document.querySelector("#message");
const action = document.querySelector("#action");
const panel = new Panel();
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
  const key = keyFromHash(location.hash);
  if (!key) return fail("no-key");
  show("Connecting to your Mac…");
  connection = connect({
    key,
    onStream(stream) {
      video.srcObject = stream;
      setLowBuffer(connection.pc);
      // Safari can refuse to play by itself, for example in Low Power Mode.
      video.play().catch((error) => {
        if (error.name === "NotAllowedError") {
          show("Your Mac’s screen is ready.", "Show Screen", () => video.play());
        }
      });
    },
    onMessage: (message) => test?.handle(message),
    onEnd: fail,
  });
  test = new SpeedTest({ pc: connection.pc, video, send: connection.send });
}

video.addEventListener("playing", () => {
  notice.hidden = true;
  panel.use({ pc: connection.pc, test });
});
// A newly scanned code can open in a tab that is already on this page.
addEventListener("hashchange", start);
addEventListener("pagehide", () => connection?.close());
addEventListener("pageshow", (event) => event.persisted && start());
start();
