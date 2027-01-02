// The hidden window that holds the connections, and the only one that may capture the screen.
import { BrowserWindow, desktopCapturer, ipcMain, session } from "electron";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { RequestError } from "../server/request-handler.js";

const folder = fileURLToPath(new URL("../peer", import.meta.url));
const page = join(folder, "index.html");

/** Returns `openPeer` for `Sessions`. `displays` is the `DisplayChoice`. */
export async function createPeerWindow(displays) {
  // Its own session, so that no other window gets these permissions. With "media", Chromium offers
  // every network adapter to WebRTC, and not only the one that leads to the internet.
  const own = session.fromPartition("peer");
  const isAllowed = (permission) => permission === "media" || permission === "display-capture";
  own.setPermissionCheckHandler((_, permission) => isAllowed(permission));
  own.setPermissionRequestHandler((_, permission, done) => done(isAllowed(permission)));
  own.setDisplayMediaRequestHandler(async (_, done) => {
    const sources = await desktopCapturer.getSources({ types: ["screen"], thumbnailSize: { width: 0, height: 0 } });
    const chosen = String(displays.current.id);
    done({ video: sources.find((one) => one.display_id === chosen) ?? sources[0] });
  });

  const window = new BrowserWindow({
    show: false,
    webPreferences: { preload: join(folder, "preload.cjs"), session: own, backgroundThrottling: false },
  });
  window.webContents.on("will-navigate", (event) => event.preventDefault());
  window.webContents.setWindowOpenHandler(() => ({ action: "deny" }));
  await window.loadFile(page);

  const listeners = new Map();
  ipcMain.on("peer-event", (event, id, value) => {
    if (event.senderFrame?.url === pathToFileURL(page).href) listeners.get(id)?.(value);
  });

  // As if a person had asked: screen capture needs that. JSON is safe to put into a script.
  const call = (name, ...values) =>
    window.isDestroyed()
      ? Promise.resolve()
      : window.webContents.executeJavaScript(`window.peer.${name}(...${JSON.stringify(values)})`, true);
  const quietly = (name, ...values) => call(name, ...values).catch(() => {});

  let count = 0;
  return ({ startMbps, onEvent }) => {
    const id = ++count;
    listeners.set(id, onEvent);
    return {
      async answer(sdp, address) {
        const answer = await call("answer", id, sdp, address, { startMbps, display: displays.id }).catch(() => undefined);
        if (answer === null) throw new RequestError("malformed");
        if (typeof answer !== "string") throw new RequestError("failed");
        return answer;
      },
      send: (text) => quietly("send", id, text),
      apply: (settings) => quietly("apply", id, settings),
      show: () => quietly("show", id, displays.id),
      close(goodbye) {
        listeners.delete(id);
        quietly("close", id, goodbye);
      },
    };
  };
}
