import { canRetry, codeFromTyping, deviceName, messageFor, needsCode, pair, savedPhone } from "./pairing.js";
import { watchGestures } from "./gestures.js";
import { Guide } from "./guide.js";
import { Keeper } from "./keeper.js";
import { Keyboard } from "./keyboard.js";
import { Menu } from "./menu.js";
import { Mouse } from "./mouse.js";
import { Panel } from "./panel.js";
import { connect } from "./rtc.js";
import { followKeyboard, Screen } from "./screen.js";
import {
  savedMode,
  savedQuality,
  savedSwitch,
  savedView,
  saveMode,
  saveQuality,
  saveSwitch,
  saveView,
} from "./settings.js";
import { setLowBuffer, SpeedTest } from "./speedtest.js";

/** A Windows laptop marks the page that it serves. A Mac does not. */
const isWindows = document.documentElement.dataset.host === "windows";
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
  onZoom: (isZoomed) => (zoomOut.disabled = !isZoomed),
});
const mouse = new Mouse({
  screen,
  send: (message) => connection?.send(message),
  onBlocked: explainPermission,
  takeModifiers: () => keyboard.modifiers.take(),
  onPress: () => keyboard.reset(),
  onSwipe: () => screen.reset(),
});
const bar = document.querySelector("#bar");
/** An iPhone on its side. An iPad has room for its keyboard. */
const sideways = matchMedia("(orientation: landscape) and (max-height: 500px)");
const TURN = "Turn your iPhone upright to type.";
const keyboard = new Keyboard({
  field: document.querySelector("#field"),
  keys: document.querySelector("#keys"),
  sideways,
  send: (message) => connection?.send(message),
  onBlocked: explainPermission,
  onSideways: () => showHint(TURN),
  onChange(isOpen) {
    document.documentElement.classList.toggle("typing", isOpen);
    typedField = undefined;
    if (isOpen) {
      menu.close();
      if (!follow.checked) screen.showWhole();
    } else screen.stopTyping();
  },
});
document.querySelector("#type").onclick = () => keyboard.open();
sideways.addEventListener("change", () => {
  if (!sideways.matches && hint.textContent === TURN) hint.hidden = true;
});
/** The number of the Mac's text field that the view went to. */
let typedField;
const follow = document.querySelector("#follow");
follow.checked = savedSwitch("follow", false);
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

const menu = new Menu({
  menu: document.querySelector("#menu"),
  opener: document.querySelector("#more"),
  nextDisplay: document.querySelector("#next-display"),
  onDisplay: (name) => showHint(name, 1500),
  send: (message) => connection?.send(message),
  onBlocked: explainPermission,
  // The other app can be anywhere on the screen.
  onSwitch: () => screen.reset(),
});

function explainPermission() {
  showHint(
    "To control your Mac, allow it there first: click the Thumbdesk icon, then Allow Mouse and Keyboard.",
  );
}
const endGesture = watchGestures(stage, mouse.gestures);
const panel = new Panel({
  onTest(isRunning) {
    endGesture();
    mouse.isPaused = keyboard.isPaused = isRunning;
    screen.pause(isRunning);
  },
});
zoomOut.onclick = () => {
  screen.reset();
  menu.close();
};
let connection;
let test;
let phone = savedPhone.read();

let hintTimer;
function showHint(text, time = 5000) {
  hint.textContent = text;
  hint.hidden = false;
  clearTimeout(hintTimer);
  hintTimer = setTimeout(() => (hint.hidden = true), time);
}

const reverse = document.querySelector("#reverse");
reverse.checked = mouse.isScrollReversed = savedSwitch("reverse", false);
reverse.onchange = () => {
  mouse.isScrollReversed = reverse.checked;
  saveSwitch("reverse", reverse.checked);
};

const guide = new Guide({ guide: document.querySelector("#guide"), behind: document.querySelector("#app") });
/** For someone new: once there is a picture, and their fingers do something. */
function offerGuide() {
  if (hasPicture && notice.hidden && mouse.isAllowed && !keyboard.isOpen) guide.offer(mouse.mode);
}
document.querySelector("#how-to").onclick = () => {
  menu.close();
  guide.open(mouse.mode);
};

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
    guide.offer(button.dataset.mode);
  };
}
// On Windows, the screen works like a touchscreen, unless somebody chose the trackpad.
mouse.isTouchLike = isWindows;
setMode(savedMode(isWindows ? "direct" : "trackpad"));
if (isWindows) {
  for (const entry of document.querySelectorAll('#guide dl[data-guide="direct"] div')) {
    const [gesture, does] = entry.children;
    if (gesture.textContent === "One finger") does.textContent = "Scrolls. Drags the picture when zoomed";
    if (gesture.textContent === "Hold") does.textContent = "Right-clicks when you lift. Slide instead to drag";
  }
}

let quality = savedQuality();
const qualityButtons = document.querySelectorAll("#qualities button");
function showQuality() {
  for (const button of qualityButtons) {
    button.setAttribute("aria-pressed", String(button.dataset.quality === quality));
  }
}
for (const button of qualityButtons) {
  button.onclick = () => {
    quality = button.dataset.quality;
    saveQuality(quality);
    showQuality();
    connection?.send({ t: "mode", mode: quality });
  };
}
showQuality();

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
  // The last picture stays visible underneath. It also takes no touches, because this covers it.
  notice.classList.toggle("clear", screen.hasPicture);
  notice.hidden = false;
}

/** The Mac said that it goes to sleep, and has not answered since. */
let isAsleep = false;

/** The connection is over. Brings it back if that can work, and says why if it does not. */
function fail(reason) {
  leave();
  // A sleeping Mac cannot be reached. That says less than what it told us.
  if (reason === "asleep") isAsleep = true;
  else if (isAsleep && (reason === "unreachable" || reason === "lost")) reason = "asleep";
  // Anything at the Mac's address can say "wrong-key", so the key is kept until a new one replaces it.
  if (reason === "wrong-key" || reason === "removed") phone = null;
  // Only the Mac itself can say this.
  if (reason === "removed") savedPhone.remove();
  if (needsCode(reason)) {
    screen.clear();
    bar.hidden = true;
  }
  const isQuiet = reason === "lost" || (reason === "unreachable" && !keeper.isStuck);
  if (isQuiet) showConnecting();
  else {
    show(messageFor(reason), {
      ...((canRetry(reason) || (["wrong-key", "too-many"].includes(reason) && savedPhone.read())) && { button: "Try Again", onPress: retry }),
      asksCode: needsCode(reason),
    });
  }
  keeper.ended(reason, canRetry(reason));
}

function showConnecting() {
  show(screen.hasPicture ? "Reconnecting…" : "Connecting to your Mac…");
}

/** Lets go of the old connection and keeps only its last picture. */
function leave() {
  keepPicture();
  screen.freeze();
  connection?.close();
  connection = null;
  hasPicture = isLocked = isDark = false;
  video.srcObject = null;
  endGesture();
  mouse.reset();
  menu.reset();
  keyboard.close();
  keyboard.isAllowed = false;
  panel.use(null);
}

async function approve(code) {
  show("Connecting to your Mac…");
  try {
    phone = await pair(code, deviceName(navigator));
    savedPhone.write(phone);
    start();
  } catch (error) {
    const reason = error.code ?? "failed";
    if (phone || !canRetry(reason)) return fail(reason);
    // The Mac could not be asked, so the same code may still work.
    show(messageFor(reason), { asksCode: true });
  }
}

function retry() {
  phone ??= savedPhone.read();
  showConnecting();
  start();
}

/** Connects. The page keeps showing what it says until there is a picture. */
function start() {
  leave();
  screen.restart();
  if (!phone) return fail("no-key");
  keeper.connecting();
  connection = connect({
    phone,
    onOpen() {
      isAsleep = false;
      keeper.live();
      connection.send({ t: "mode", mode: quality });
    },
    onStream(stream) {
      video.srcObject = stream;
      setLowBuffer(connection.pc);
      play();
    },
    onMessage(message) {
      keeper.heard();
      isOld = false;
      screen.handle(message);
      mouse.handle(message);
      keyboard.handle(message);
      menu.handle(message);
      showTyping(message);
      handleStatus(message);
      offerGuide();
      test?.handle(message);
    },
    onEnd: fail,
  });
  test = new SpeedTest({ pc: connection.pc, video, send: connection.send, regionOf: () => screen.region });
}

function play() {
  // Safari can refuse to play by itself, for example in Low Power Mode.
  video.play().catch((error) => {
    if (error.name === "NotAllowedError") {
      show("Your Mac’s screen is ready.", { button: "Show Screen", onPress: () => video.play() });
    }
  });
}

/** Whether this connection has shown a picture yet. */
let hasPicture = false;
/** After a break the video can be blank, until the Mac answers again. */
let isOld = false;

function keepPicture() {
  if (hasPicture && !isOld && !isDark) screen.keepPicture();
}

let isLocked = false;
let isDark = false;

/** Says what the picture cannot say itself. */
function handleStatus({ t, locked, dark }) {
  if (t !== "status") return;
  if (locked && !isLocked) {
    showHint("Your Mac is locked. If you can’t unlock it here, unlock it at the Mac.");
  }
  isLocked = locked;
  if (dark === isDark) return;
  if (dark) keepPicture();
  isDark = dark;
  if (dark) {
    endGesture();
    screen.freeze();
    show(messageFor("dark"), { button: "Try Again", onPress: retry });
  } else if (hasPicture) showPicture();
}

function showPicture() {
  // The person still has to start it.
  if (video.paused) return play();
  screen.thaw();
  notice.hidden = true;
}

const keeper = new Keeper({
  connect: start,
  ping: () => connection?.send({ t: "ping" }) ?? false,
  onSlow(isSlow) {
    if (!hasPicture || isDark) return;
    if (!isSlow) return showPicture();
    endGesture();
    keepPicture();
    screen.freeze();
    showConnecting();
  },
  onDead: () => fail("lost"),
});

video.addEventListener("playing", () => {
  if (!connection) return;
  // Also after a pause in the background, where the connection survived.
  const isNew = !hasPicture;
  hasPicture = true;
  if (!isDark) showPicture();
  if (!isNew) return;
  panel.use({ pc: connection.pc, test });
  bar.hidden = false;
  screen.refresh();
  offerGuide();
});
followKeyboard(document.documentElement);

function goAway() {
  // Leaving Safari in the middle of a drag must not leave the button down.
  endGesture();
  if (hasPicture) {
    keepPicture();
    saveView(screen.view);
  }
  isOld = true;
  keeper.sleep();
}
function comeBack(how) {
  if (document.hidden) return;
  // iOS pauses the video in the background.
  if (hasPicture && video.paused) play();
  keeper.wake(how);
}
document.addEventListener("visibilitychange", () => (document.hidden ? goAway() : comeBack()));
addEventListener("online", () => comeBack({ byPerson: false }));
addEventListener("pagehide", () => {
  goAway();
  // Safari may keep the page for the Back button, but not its connection.
  if (connection) fail("lost");
});
addEventListener("pageshow", (event) => event.persisted && comeBack());

const view = savedView();
if (phone && view) {
  // Takes its space already, so the zoom fits exactly as before.
  bar.hidden = false;
  screen.view = view;
}
showConnecting();
start();
