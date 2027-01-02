// Clicks and types for real into a window of its own, to show that Windows understands us. It acts
// only while that window is the one under the pointer and has the keyboard.
import { app, BrowserWindow, clipboard, screen } from "electron";
import koffi from "koffi";
import { KeyboardController } from "../../src/input/keyboard.js";
import { MouseController } from "../../src/input/mouse.js";
import { keyboardSystem, mouseSystem } from "../../src/input/windows-input.js";

const user32 = koffi.load("user32.dll");
const WindowFromPoint = user32.func("void * __stdcall WindowFromPoint(int64 point)");
const GetAncestor = user32.func("void * __stdcall GetAncestor(void *window, uint32 how)");
const GetForegroundWindow = user32.func("void * __stdcall GetForegroundWindow()");
const pause = (ms) => new Promise((done) => setTimeout(done, ms));

const PAGE = `<meta charset="utf-8"><body style="margin:0"><textarea style="width:100vw;height:100vh"></textarea>
<script>
  window.seen = [];
  for (const name of ["click", "dblclick", "contextmenu", "wheel"]) addEventListener(name, (e) => seen.push(name + (name === "wheel" ? Math.sign(e.deltaY) : "")));
</script>`;

const run = async () => {
  const window = new BrowserWindow({ width: 600, height: 400, center: true, alwaysOnTop: true, autoHideMenuBar: true });
  window.setMenu(null);
  await window.loadURL(`data:text/html,${encodeURIComponent(PAGE)}`);
  window.focus();
  await pause(800);
  const handle = window.getNativeWindowHandle().readBigUInt64LE();
  const address = (pointer) => (pointer ? koffi.address(pointer) : 0n);
  const isOurs = (point) =>
    address(GetAncestor(WindowFromPoint(BigInt(point.x) | (BigInt(point.y) << 32n)), 2)) === handle;

  const bounds = screen.dipToScreenRect(window, window.getContentBounds());
  const middle = { x: bounds.x + Math.round(bounds.width / 2), y: bounds.y + Math.round(bounds.height / 2) };
  if (!isOurs(middle)) throw new Error("Another window covers the test window");
  const display = mouseSystem.display();
  const at = { x: middle.x / (display.width - 1), y: middle.y / (display.height - 1) };
  const before = mouseSystem.cursor();
  const mouse = new MouseController(mouseSystem);
  const result = {};

  mouse.handle({ t: "to", ...at });
  await pause(100);
  const moved = mouseSystem.cursor();
  result.off = { x: moved.x - middle.x, y: moved.y - middle.y };
  mouse.handle({ t: "click", b: "left", n: 1 });
  await pause(100);
  mouse.handle({ t: "click", b: "left", n: 2 });
  await pause(700);
  mouse.handle({ t: "scroll", x: 0, y: -200 });
  await pause(300);

  if (address(GetForegroundWindow()) !== handle) throw new Error("The test window does not have the keyboard");
  const keyboard = new KeyboardController(keyboardSystem);
  keyboard.handle({ t: "edit", delete: 0, s: "Hello wörld 👍\n日本" });
  keyboard.handle({ t: "edit", delete: 1, s: "!" });
  keyboard.handle({ t: "key", key: "a", mods: ["ctrl"] });
  keyboard.handle({ t: "key", key: "c", mods: ["ctrl"] });
  keyboard.handle({ t: "key", key: "right", mods: [] });
  keyboard.handle({ t: "key", key: "v", mods: ["ctrl"] });
  await pause(800);
  result.text = await window.webContents.executeJavaScript("document.querySelector('textarea').value");

  mouse.handle({ t: "click", b: "right", n: 1, ...at });
  await pause(400);
  result.seen = await window.webContents.executeJavaScript("seen");
  mouseSystem.post({ type: "move", ...before });
  return result;
};

app.whenReady().then(async () => {
  const saved = await clipboard.readText();
  try {
    console.log(`RESULT ${JSON.stringify(await run())}`);
  } catch (error) {
    console.log(`RESULT ${JSON.stringify({ problem: error.message })}`);
  } finally {
    await Promise.resolve(clipboard.writeText(saved)).catch(() => console.log("The clipboard could not be put back"));
    app.quit();
  }
});
