import { canRetry, codeFromTyping, deviceName, messageFor, needsCode, pair, savedKey } from "./pairing.js";
import { watchGestures } from "./gestures.js";
import { Apps } from "./apps.js";
import { Keyboard } from "./keyboard.js";
import { Mouse } from "./mouse.js";
import { Panel } from "./panel.js";
import { connect } from "./rtc.js";
import { followKeyboard, Screen } from "./screen.js";
import { savedMode, savedSwitch, saveMode, saveSwitch } from "./settings.js";
import { setLowBuffer, SpeedTest } from "./speedtest.js";

const video = document.querySelector("#screen");
const notice = document.querySelector("#notice");
const message = document.querySelector("#message");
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
  onBlocked: explainPermission,
  takeModifiers: () => keyboard.modifiers.take(),
  onPress: () => keyboard.reset(),
});
const typeButton = document.querySelector("#type");
const keyboard = new Keyboard({
  field: document.querySelector("#field"),
  keys: document.querySelector("#keys"),
  send: (message) => connection?.send(message),
  onBlocked: explainPermission,
  onChange(isOpen) {
    document.documentElement.classList.toggle("typing", isOpen);
    typedField = undefined;
    if (isOpen) {
      panel.close();
      apps.close();
    }
    if (!isOpen) screen.stopTyping();
  },
});
typeButton.onclick = () => keyboard.open();
/** The number of the Mac's text field that the view went to. */
let typedField;
const follow = document.querySelector("#follow");
follow.checked = savedSwitch("follow");
follow.onchange = () => saveSwitch("follow", follow.checked);
const correct = document.querySelector("#correct");
correct.checked = keyboard.correctsText = savedSwitch("correct");
correct.onchange = () => {
  keyboard.correctsText = correct.checked;
  saveSwitch("correct", correct.checked);
};

function showTyping(message) {
  if (message.t !== "focus" || !keyboard.isOpen || !follow.checked) return;
  // Without a field the view goes to the mouse pointer.
  const field = message.field ?? 0;
  screen.showTyping(message, { isNew: field !== typedField });
  typedField = field;
}

const apps = new Apps({
  row: document.querySelector("#app-row"),
  buttons: document.querySelector("#app-buttons"),
  opener: document.querySelector("#opener"),
  sheet: document.querySelector("#sheet"),
  send: (message) => connection?.send(message),
  press: (key, mods) => keyboard.press(key, mods),
  onBlocked: explainPermission,
  // The other app can be anywhere on the screen.
  onSwitch: () => screen.reset(),
  onOpen: () => panel.close(),
  onLock: () => showHint("Your Mac is locking. You may have to unlock it at the Mac."),
});

function explainPermission() {
  showHint(
    "To control your Mac, allow it there first: click the Thumbdesk icon, then Allow Mouse and Keyboard.",
  );
}
const endGesture = watchGestures(stage, mouse.gestures);
const panel = new Panel({
  onOpen: () => apps.close(),
  onTest(isRunning) {
    endGesture();
    mouse.isPaused = keyboard.isPaused = isRunning;
    screen.pause(isRunning);
  },
});
zoomOut.onclick = () => {
  screen.reset();
  panel.close();
};
let connection;
let test;
let key = savedKey.read();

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

const entry = document.querySelector("#code");
entry.addEventListener("input", () => {
  const typed = codeFromTyping(entry.value);
  if (!typed) return;
  entry.blur();
  approve(typed);
});

function show(text, { button, onPress, asksCode = false } = {}) {
  entry.hidden = !asksCode;
  entry.value = "";
  message.textContent = text;
  action.hidden = !button;
  action.textContent = button ?? "";
  action.onclick = onPress ?? null;
  notice.hidden = false;
}

function fail(reason) {
  video.srcObject = null;
  endGesture();
  mouse.reset();
  stopTyping();
  panel.use(null);
  if (reason === "wrong-key") {
    // The Mac removed this phone.
    key = null;
    savedKey.remove();
  }
  show(messageFor(reason), {
    ...(canRetry(reason) && { button: "Try Again", onPress: start }),
    asksCode: needsCode(reason),
  });
}

function stopTyping() {
  apps.reset();
  keyboard.close();
  keyboard.isAllowed = false;
  typeButton.hidden = true;
}

async function approve(code) {
  show("Connecting to your Mac…");
  try {
    key = await pair(code, deviceName(navigator));
    savedKey.write(key);
    start();
  } catch (error) {
    fail(error.code ?? "failed");
  }
}

function start() {
  connection?.close();
  mouse.reset();
  stopTyping();
  screen.restart();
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
          show("Your Mac’s screen is ready.", { button: "Show Screen", onPress: () => video.play() });
        }
      });
    },
    onMessage(message) {
      screen.handle(message);
      mouse.handle(message);
      keyboard.handle(message);
      apps.handle(message);
      showTyping(message);
      test?.handle(message);
    },
    onEnd: fail,
  });
  test = new SpeedTest({ pc: connection.pc, video, send: connection.send, regionOf: () => screen.region });
}

video.addEventListener("playing", () => {
  notice.hidden = true;
  panel.use({ pc: connection.pc, test });
  typeButton.hidden = false;
  screen.refresh();
});
followKeyboard(document.documentElement);
// Leaving Safari in the middle of a drag must not leave the button down.
document.addEventListener("visibilitychange", () => document.hidden && endGesture());
addEventListener("pagehide", () => connection?.close());
addEventListener("pageshow", (event) => event.persisted && start());
start();
