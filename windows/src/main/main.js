import { app, BrowserWindow, ipcMain } from "electron";
import { networkInterfaces } from "node:os";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { isTailscale } from "../server/addresses.js";
import { NetworkAccess } from "../server/network-access.js";
import { createHandler, RequestError } from "../server/request-handler.js";
import { watchAdapters } from "../server/windows-adapters.js";
import { readWebPage } from "../server/web-page.js";
import { WebServer } from "../server/web-server.js";
import { settingsStore } from "./settings.js";

const here = fileURLToPath(new URL(".", import.meta.url));
const windowFile = join(here, "../ui/index.html");

let window;
let adapters;
let server;
let timer;

async function start() {
  const page = readWebPage(join(here, "../../../Web"));
  const networks = new NetworkAccess({
    interfaces: networkInterfaces,
    adapters: () => adapters.adapters(),
    store: settingsStore(join(app.getPath("userData"), "settings.json")).allowedNetworks,
  });
  server = new WebServer({
    makeHandler: (host) =>
      createHandler({
        page,
        host,
        // Pairing and connecting come in the next steps.
        api: async () => {
          throw new RequestError("failed");
        },
      }),
  });

  let shown = { tailscale: null, wifi: null, network: "checking" };
  async function update() {
    await server.listen(networks.addresses());
    const url = (ip) => (ip ? `http://${ip}:${server.port}` : null);
    shown = {
      tailscale: url(server.addresses.find(isTailscale)),
      wifi: url(server.addresses.find((ip) => !isTailscale(ip))),
      network: adapters.hasReported() ? networks.state : "checking",
    };
    if (window && !window.isDestroyed()) window.webContents.send("state", shown);
  }

  // Only our own window may ask for anything.
  const isOurs = (event) => event.senderFrame?.url === pathToFileURL(windowFile).href;
  ipcMain.handle("state", (event) => (isOurs(event) ? shown : null));
  ipcMain.handle("allow-wifi", async (event, isAllowed) => {
    if (!isOurs(event) || typeof isAllowed !== "boolean") return;
    networks.set(isAllowed);
    await update();
  });

  adapters = watchAdapters(update);
  // Tailscale coming and going shows up here, without waiting for Windows to report.
  timer = setInterval(update, 2000);
  await update();
  openWindow();
}

function openWindow() {
  window = new BrowserWindow({
    width: 460,
    height: 480,
    title: "Thumbdesk",
    autoHideMenuBar: true,
    webPreferences: { preload: join(here, "../ui/preload.cjs") },
  });
  window.webContents.on("will-navigate", (event) => event.preventDefault());
  window.webContents.setWindowOpenHandler(() => ({ action: "deny" }));
  window.loadFile(windowFile);
}

// Two copies would fight over the port.
if (!app.requestSingleInstanceLock()) app.quit();
else {
  app.on("second-instance", () => {
    window?.restore();
    window?.focus();
  });
  // There is no tray icon yet, so closing the window ends Thumbdesk.
  app.on("window-all-closed", () => app.quit());
  app.on("will-quit", () => {
    clearInterval(timer);
    adapters?.stop();
    server?.stop();
  });
  app.whenReady().then(start);
}
