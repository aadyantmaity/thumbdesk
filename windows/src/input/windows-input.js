// Sends mouse and key events to Windows with `SendInput`. Windows ignores them over windows that run as
// administrator, over security prompts and on the lock screen.
import koffi from "koffi";

const user32 = koffi.load("user32.dll");
const MouseInput = koffi.struct("MOUSEINPUT", {
  dx: "int32", dy: "int32", mouseData: "int32", dwFlags: "uint32", time: "uint32", dwExtraInfo: "uintptr_t",
});
const KeyInput = koffi.struct("KEYBDINPUT", {
  wVk: "uint16", wScan: "uint16", dwFlags: "uint32", time: "uint32", dwExtraInfo: "uintptr_t",
});
const InputUnion = koffi.union("INPUT_UNION", { mi: MouseInput, ki: KeyInput });
export const Input = koffi.struct("INPUT", { type: "uint32", u: InputUnion });
const Point = koffi.struct("POINT", { x: "int32", y: "int32" });
const SendInput = user32.func("uint32 __stdcall SendInput(uint32 count, INPUT *inputs, int size)");
const GetCursorPos = user32.func("bool __stdcall GetCursorPos(_Out_ POINT *point)");
const GetSystemMetrics = user32.func("int __stdcall GetSystemMetrics(int index)");

const MapVirtualKeyW = user32.func("uint32 __stdcall MapVirtualKeyW(uint32 code, uint32 how)");
const VkKeyScanExW = user32.func("int16 __stdcall VkKeyScanExW(uint16 character, void *layout)");
const GetKeyboardLayout = user32.func("void * __stdcall GetKeyboardLayout(uint32 thread)");
const GetForegroundWindow = user32.func("void * __stdcall GetForegroundWindow()");
const GetWindowThreadProcessId = user32.func("uint32 __stdcall GetWindowThreadProcessId(void *window, void *process)");

const METRIC = { width: 0, height: 1, swapped: 23, left: 76, top: 77, fullWidth: 78, fullHeight: 79 };
export const FLAG = {
  move: 0x0001, leftDown: 0x0002, leftUp: 0x0004, rightDown: 0x0008, rightUp: 0x0010,
  wheel: 0x0800, sideWheel: 0x1000, wholeDesktop: 0x4000, absolute: 0x8000,
};

const mouse = (dwFlags, more = {}) => ({
  type: 0, u: { mi: { dx: 0, dy: 0, mouseData: 0, time: 0, dwExtraInfo: 0, ...more, dwFlags } },
});

/**
 * What to hand to Windows for one event. `desktop` is all displays together, and `isSwapped` says
 * that the buttons are swapped for a left hand, which Windows applies to these events too.
 */
export function mouseInputs(event, { desktop, isSwapped }) {
  if (event.type === "move") {
    // From 0 to 65535 across all displays. Rounded up, so Windows rounds back to the same pixel.
    const scale = (place, size) => Math.ceil((place * 65536) / size);
    return [mouse(FLAG.move | FLAG.absolute | FLAG.wholeDesktop, {
      dx: scale(event.x - desktop.x, desktop.width),
      dy: scale(event.y - desktop.y, desktop.height),
    })];
  }
  if (event.type === "scroll") {
    // A positive wheel moves the content down, and a positive side wheel moves it left.
    return [
      ...(event.y ? [mouse(FLAG.wheel, { mouseData: event.y })] : []),
      ...(event.x ? [mouse(FLAG.sideWheel, { mouseData: -event.x })] : []),
    ];
  }
  const button = (event.button === "right") !== isSwapped ? "right" : "left";
  return [mouse(FLAG[`${button}${event.type === "down" ? "Down" : "Up"}`])];
}

function send(inputs) {
  if (inputs.length) SendInput(inputs.length, inputs, koffi.sizeof(Input));
}

const layout = () => ({
  desktop: {
    x: GetSystemMetrics(METRIC.left), y: GetSystemMetrics(METRIC.top),
    width: GetSystemMetrics(METRIC.fullWidth), height: GetSystemMetrics(METRIC.fullHeight),
  },
  isSwapped: GetSystemMetrics(METRIC.swapped) !== 0,
});

/** What `MouseController` needs. The shared display is the main one, in real pixels. */
export const mouseSystem = {
  post: (event) => send(mouseInputs(event, layout())),
  display: () => ({ x: 0, y: 0, width: GetSystemMetrics(METRIC.width), height: GetSystemMetrics(METRIC.height) }),
  cursor() {
    const point = {};
    return GetCursorPos(point) ? point : { x: 0, y: 0 };
  },
};

export const KEY = { extended: 0x0001, up: 0x0002, unicode: 0x0004 };

const key = (ki) => ({ type: 1, u: { ki: { wVk: 0, wScan: 0, time: 0, dwExtraInfo: 0, ...ki } } });

/** What to hand to Windows for one key event. `scan` gives a key's place on the keyboard. */
export function keyInputs(event, scan = () => 0) {
  if (event.type !== "text") {
    const flags = (event.extended ? KEY.extended : 0) | (event.type === "up" ? KEY.up : 0);
    return [key({ wVk: event.vk, wScan: scan(event.vk), dwFlags: flags })];
  }
  // One UTF-16 unit at a time. Windows puts the two halves of an emoji together again.
  return Array.from({ length: event.text.length }, (_, i) => event.text.charCodeAt(i)).flatMap((unit) => [
    key({ wScan: unit, dwFlags: KEY.unicode }),
    key({ wScan: unit, dwFlags: KEY.unicode | KEY.up }),
  ]);
}

/**
 * The key for a character on a layout, from what `VkKeyScanExW` says: the key in the low byte, and
 * Shift, Ctrl and Alt in the high one.
 */
export function keyFor(character, scanned) {
  if (scanned !== -1) {
    const names = [[1, "shift"], [2, "ctrl"], [4, "opt"]];
    return { vk: scanned & 0xff, modifiers: names.filter(([bit]) => (scanned >> 8) & bit).map(([, name]) => name) };
  }
  // Greek or Russian layouts have no C. Shortcuts then use the key with that name.
  return /^[a-z0-9]$/i.test(character) ? { vk: character.toUpperCase().charCodeAt(0), modifiers: [] } : null;
}

/** What `KeyboardController` needs. */
export const keyboardSystem = {
  post: (events) => send(events.flatMap((event) => keyInputs(event, (vk) => MapVirtualKeyW(vk, 0)))),
  find(character) {
    if (character.length !== 1) return null;
    // The layout of the window that will get the keys.
    const layout = GetKeyboardLayout(GetWindowThreadProcessId(GetForegroundWindow(), null));
    return keyFor(character, VkKeyScanExW(character.charCodeAt(0), layout));
  },
};
