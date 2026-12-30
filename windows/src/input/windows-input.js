// Sends mouse events to Windows with `SendInput`. Windows ignores them over windows that run as
// administrator, over security prompts and on the lock screen.
import koffi from "koffi";

const user32 = koffi.load("user32.dll");
const MouseInput = koffi.struct("MOUSEINPUT", {
  dx: "int32", dy: "int32", mouseData: "int32", dwFlags: "uint32", time: "uint32", dwExtraInfo: "uintptr_t",
});
const InputUnion = koffi.union("INPUT_UNION", { mi: MouseInput });
export const Input = koffi.struct("INPUT", { type: "uint32", u: InputUnion });
const Point = koffi.struct("POINT", { x: "int32", y: "int32" });
const SendInput = user32.func("uint32 __stdcall SendInput(uint32 count, INPUT *inputs, int size)");
const GetCursorPos = user32.func("bool __stdcall GetCursorPos(_Out_ POINT *point)");
const GetSystemMetrics = user32.func("int __stdcall GetSystemMetrics(int index)");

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
