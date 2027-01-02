import { app, BrowserWindow, ipcMain, powerMonitor, powerSaveBlocker, screen } from "electron";
import { networkInterfaces } from "node:os";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { renderSVG } from "uqr";
import { DisplayChoice } from "../desktop/displays.js";
import { MenuReporter } from "../desktop/menu.js";
import { windowsDesktop } from "../desktop/windows-desktop.js";
import { KeyboardController } from "../input/keyboard.js";
import { MouseController } from "../input/mouse.js";
import { keyboardSystem, mouseSystem } from "../input/windows-input.js";
import { FailureLimit } from "../security/failure-limit.js";
import { Handshake } from "../security/handshake.js";
import { createHost } from "../security/host.js";
import { PairingDesk } from "../security/pairing-desk.js";
import { PhoneList } from "../security/phone-list.js";
import { isTailscale } from "../server/addresses.js";
import { NetworkAccess } from "../server/network-access.js";
import { createHandler } from "../server/request-handler.js";
import { Sessions } from "../stream/sessions.js";
import { watchAdapters } from "../server/windows-adapters.js";
import { pageId, readWebPage } from "../server/web-page.js";
import { WebServer } from "../server/web-server.js";
import { ConnectNotice } from "./connect-notice.js";
import { createPeerWindow } from "./peer-window.js";
import { phoneStore } from "./phone-store.js";
import { settingsStore } from "./settings.js";
import { createTray } from "./tray.js";

const here = fileURLToPath(new URL(".", import.meta.url));
const windowFile = join(here, "../ui/index.html");
/** The installer puts the phone page next to the app. */
const webFolder = app.isPackaged ? join(process.resourcesPath, "Web") : join(here, "../../../Web");
/** How Windows starts Lapkite when somebody signs in: without its window. */
const AT_LOGIN = { args: ["--hidden"] };

let window;
let adapters;
let server;
let timer;
let codeTimer;
let tray;
let disconnect = () => {};
let isQuitting = false;

/** Says goodbye to the phone, and then stops. */
function quit() {
  if (isQuitting) return;
  isQuitting = true;
  disconnect();
  setTimeout(() => app.quit(), 400);
}

// Chromium hides local addresses behind names that only work on the same network, never over
// Tailscale. And it asks the phone to show each picture at once, instead of holding it back to even
// out the motion, as `PinnedWebRTCOptions` does on the Mac.
app.commandLine.appendSwitch("disable-features", "WebRtcHideLocalIpsWithMdns");
app.commandLine.appendSwitch("force-fieldtrials", "WebRTC-ForceSendPlayoutDelay/min_ms:0,max_ms:0/");

async function start() {
  const page = readWebPage(webFolder);
  const settings = settingsStore(join(app.getPath("userData"), "settings.json"));
  const networks = new NetworkAccess({
    interfaces: networkInterfaces,
    adapters: () => adapters.adapters(),
    store: settings.allowedNetworks,
  });
  let shown = { tailscale: null, wifi: null, network: "checking" };
  // The code and the phones can change at any time, so they are added when the window is told.
  const state = () => ({
    ...shown,
    canStartAtLogin: app.isPackaged,
    startsAtLogin: app.isPackaged && app.getLoginItemSettings(AT_LOGIN).openAtLogin,
    keepAwake: settings.keepAwake.read(),
    pairing: { stage: desk.stage, code: desk.code, name: desk.name, ...invitation() },
    // Never the keys.
    phones: phones.phones.map(({ id, name, added, lastUsed }) => ({ id, name, added, lastUsed })),
    watching: phones.phones.find((one) => one.id === sessions.connectedPhoneId)?.name ?? null,
    problem: !phones.canBeRead
      ? "The list of phones can’t be read."
      : phones.hasSaveProblem ? "The list of phones could not be saved." : null,
  });
  const tell = () => {
    tray?.update(state().watching);
    if (window && !window.isDestroyed()) window.webContents.send("state", state());
  };
  /** What to open on the phone, also as a QR code. It holds only the address, never the code. */
  const invitation = () => {
    const address = desk.stage === "showing" ? (shown.tailscale ?? shown.wifi) : null;
    const qr = address && `data:image/svg+xml,${encodeURIComponent(renderSVG(address))}`;
    return { address, qr };
  };

  const desk = new PairingDesk({ onChange: () => phones && tell() });
  const phones = new PhoneList({
    store: phoneStore(join(app.getPath("userData"), "phones.bin")),
    onChange: () => phones && tell(),
  });
  let blocker = null;
  let awake = null;
  const notice = new ConnectNotice();
  let watcher = null;
  /** A laptop on its battery may sleep, whatever the setting says. */
  function stayAwake() {
    const isWanted = settings.keepAwake.read() && !powerMonitor.isOnBatteryPower();
    if (isWanted) awake ??= powerSaveBlocker.start("prevent-app-suspension");
    else if (awake !== null) {
      powerSaveBlocker.stop(awake);
      awake = null;
    }
  }
  const displays = new DisplayChoice(screen);
  const iconOf = async (path) => (await app.getFileIcon(path)).toPNG();
  const sessions = new Sessions({
    pageId: pageId(page),
    openPeer: await createPeerWindow(displays),
    phones,
    mouse: new MouseController({ ...mouseSystem, display: () => displays.bounds }),
    displays,
    desktop: windowsDesktop,
    createMenu: (send) => new MenuReporter({ desktop: windowsDesktop, displays, iconOf, send }),
    keyboard: new KeyboardController(keyboardSystem),
    onChange() {
      const id = sessions.connectedPhoneId;
      const isWatched = id !== null;
      if (id !== watcher) {
        if (watcher !== null) notice.left(watcher);
        if (isWatched && notice.joined(id)) tray?.notify(`${state().watching} is watching your screen.`);
        watcher = id;
      }
      if (isWatched) {
        // Nobody is about to enter the code any more. And the screen must stay on to be seen.
        desk.close();
        blocker ??= powerSaveBlocker.start("prevent-display-sleep");
      } else if (blocker !== null) {
        powerSaveBlocker.stop(blocker);
        blocker = null;
      }
      tell();
    },
  });
  for (const change of ["display-added", "display-removed"]) screen.on(change, () => sessions.displaysChanged());
  for (const change of ["on-ac", "on-battery"]) powerMonitor.on(change, stayAwake);
  stayAwake();
  powerMonitor.on("suspend", () => sessions.disconnect("asleep"));
  powerMonitor.on("lock-screen", () => sessions.setLocked(true));
  powerMonitor.on("unlock-screen", () => sessions.setLocked(false));
  disconnect = () => sessions.disconnect();
  const limit = new FailureLimit();
  const api = createHost({
    handshake: new Handshake(),
    desk,
    phones,
    isServed: (host) => server.addresses.includes(host.split(":")[0]),
    connect(phoneId, sdp, host, sender) {
      const address = host.split(":")[0];
      return sessions.connect({ phoneId, sdp, address, sender, isOnTailscale: isTailscale(address) });
    },
  });
  server = new WebServer({ makeHandler: (host) => createHandler({ page, host, api, limit }) });
  codeTimer = setInterval(() => desk.tick(), 1000);
  async function update() {
    await server.listen(networks.addresses());
    sessions.served(server.addresses);
    const url = (ip) => (ip ? `http://${ip}:${server.port}` : null);
    shown = {
      tailscale: url(server.addresses.find(isTailscale)),
      wifi: url(server.addresses.find((ip) => !isTailscale(ip))),
      network: adapters.hasReported() ? networks.state : "checking",
    };
    tell();
  }

  // Only our own window may ask for anything.
  const isOurs = (event) => event.senderFrame?.url === pathToFileURL(windowFile).href;
  ipcMain.handle("state", (event) => (isOurs(event) ? state() : null));
  ipcMain.handle("allow-wifi", async (event, isAllowed) => {
    if (!isOurs(event) || typeof isAllowed !== "boolean") return;
    networks.set(isAllowed);
    await update();
  });

  ipcMain.handle("start-at-login", (event, isOn) => {
    if (!isOurs(event) || typeof isOn !== "boolean" || !app.isPackaged) return;
    app.setLoginItemSettings({ ...AT_LOGIN, openAtLogin: isOn });
    tell();
  });
  ipcMain.handle("keep-awake", (event, isOn) => {
    if (!isOurs(event) || typeof isOn !== "boolean") return;
    settings.keepAwake.write(isOn);
    stayAwake();
    tell();
  });
  ipcMain.handle("pair-start", (event) => isOurs(event) && desk.open());
  ipcMain.handle("pair-stop", (event) => isOurs(event) && desk.close());
  ipcMain.handle("remove-phone", (event, id) => {
    if (!isOurs(event) || typeof id !== "string") return;
    phones.remove(id);
    sessions.remove(id);
  });
  ipcMain.handle("disconnect", (event) => isOurs(event) && sessions.disconnect());

  adapters = watchAdapters(update);
  // Tailscale coming and going shows up here, without waiting for Windows to report.
  timer = setInterval(update, 2000);
  tray = createTray({
    icon: join(webFolder, "icon.png"),
    open: showWindow,
    disconnect: () => sessions.disconnect(),
    quit,
  });
  await update();
  openWindow({ isShown: !process.argv.includes("--hidden") });
}

function showWindow() {
  if (window?.isMinimized()) window.restore();
  window?.show();
  window?.focus();
}

function openWindow({ isShown }) {
  window = new BrowserWindow({
    show: isShown,
    width: 460,
    height: 760,
    title: "Lapkite",
    autoHideMenuBar: true,
    webPreferences: { preload: join(here, "../ui/preload.cjs") },
  });
  window.webContents.on("will-navigate", (event) => event.preventDefault());
  window.webContents.setWindowOpenHandler(() => ({ action: "deny" }));
  window.loadFile(windowFile);
  // Closing only hides it. Lapkite stays by the clock.
  window.on("close", (event) => {
    if (isQuitting) return;
    event.preventDefault();
    window.hide();
  });
  // Windows is shutting down or signing out, which nothing should hold up.
  window.on("query-session-end", () => (isQuitting = true));
}

// Two copies would fight over the port.
if (!app.requestSingleInstanceLock()) app.quit();
else {
  // Starting it again opens the window. With `--quit` it stops the one that runs.
  app.on("second-instance", (_, args) => (args.includes("--quit") ? quit() : showWindow()));
  app.setAppUserModelId("app.lapkite.windows");
  app.on("will-quit", () => {
    clearInterval(timer);
    clearInterval(codeTimer);
    adapters?.stop();
    server?.stop();
    tray?.destroy();
  });
  if (process.argv.includes("--quit")) app.quit();
  else app.whenReady().then(start);
}
