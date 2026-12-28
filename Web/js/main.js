import { canRetry, keyFromHash, messageFor } from "./pairing.js";
import { connect } from "./rtc.js";

const video = document.querySelector("#screen");
const notice = document.querySelector("#notice");
const message = document.querySelector("#message");
const action = document.querySelector("#action");
let connection;

function show(text, button, onPress) {
  message.textContent = text;
  action.hidden = !button;
  action.textContent = button ?? "";
  action.onclick = onPress ?? null;
  notice.hidden = false;
}

function fail(code) {
  video.srcObject = null;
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
      // Safari can refuse to play by itself, for example in Low Power Mode.
      video.play().catch((error) => {
        if (error.name === "NotAllowedError") {
          show("Your Mac’s screen is ready.", "Show Screen", () => video.play());
        }
      });
    },
    onEnd: fail,
  });
}

video.addEventListener("playing", () => (notice.hidden = true));
// A newly scanned code can open in a tab that is already on this page.
addEventListener("hashchange", start);
addEventListener("pagehide", () => connection?.close());
addEventListener("pageshow", (event) => event.persisted && start());
start();
