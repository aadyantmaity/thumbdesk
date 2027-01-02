// The open apps, and Lock and Sleep, like `Desktop.swift`. Windows has no list of apps, so it is put
// together from the windows that are on the taskbar.
import { spawn } from "node:child_process";
import { basename, join } from "node:path";
import koffi from "koffi";

const user32 = koffi.load("user32.dll");
const kernel32 = koffi.load("kernel32.dll");
const dwmapi = koffi.load("dwmapi.dll");
const version = koffi.load("version.dll");

koffi.proto("bool __stdcall ThumbdeskEnumProc(intptr_t window, intptr_t param)");
const EnumWindows = user32.func("bool __stdcall EnumWindows(ThumbdeskEnumProc *action, intptr_t param)");
const IsWindowVisible = user32.func("bool __stdcall IsWindowVisible(intptr_t window)");
const IsIconic = user32.func("bool __stdcall IsIconic(intptr_t window)");
const GetWindowTextW = user32.func("int __stdcall GetWindowTextW(intptr_t window, void *text, int size)");
const GetWindowLongW = user32.func("int32 __stdcall GetWindowLongW(intptr_t window, int index)");
const GetWindow = user32.func("intptr_t __stdcall GetWindow(intptr_t window, uint32 which)");
const GetShellWindow = user32.func("intptr_t __stdcall GetShellWindow()");
const GetForeground = user32.func("intptr_t __stdcall GetForegroundWindow()");
const GetProcess = user32.func("uint32 __stdcall GetWindowThreadProcessId(intptr_t window, _Out_ uint32 *process)");
const ShowWindow = user32.func("bool __stdcall ShowWindow(intptr_t window, int how)");
const SetForegroundWindow = user32.func("bool __stdcall SetForegroundWindow(intptr_t window)");
const SwitchToThisWindow = user32.func("void __stdcall SwitchToThisWindow(intptr_t window, bool isAltTab)");
const mouseEvent = user32.func("void __stdcall mouse_event(uint32 flags, int32 x, int32 y, int32 data, uintptr_t extra)");
const LockWorkStation = user32.func("bool __stdcall LockWorkStation()");
const DwmGetWindowAttribute = dwmapi.func("int32 __stdcall DwmGetWindowAttribute(intptr_t window, uint32 which, _Out_ int32 *value, uint32 size)");
const OpenProcess = kernel32.func("intptr_t __stdcall OpenProcess(uint32 access, bool inherit, uint32 process)");
const CloseHandle = kernel32.func("bool __stdcall CloseHandle(intptr_t handle)");
const QueryFullProcessImageNameW = kernel32.func("bool __stdcall QueryFullProcessImageNameW(intptr_t process, uint32 flags, void *path, _Inout_ uint32 *size)");
const GetFileVersionInfoSizeW = version.func("uint32 __stdcall GetFileVersionInfoSizeW(str16 path, _Out_ uint32 *ignored)");
const GetFileVersionInfoW = version.func("bool __stdcall GetFileVersionInfoW(str16 path, uint32 ignored, uint32 size, void *data)");
const VerQueryValueW = version.func("bool __stdcall VerQueryValueW(void *data, str16 block, _Out_ void **value, _Out_ uint32 *size)");

const EXSTYLE = -20;
const OWNER = 4;
const TOOL_WINDOW = 0x80;
const APP_WINDOW = 0x40000;
const CLOAKED = 14;

function titleOf(window) {
  const text = Buffer.alloc(512);
  return text.toString("utf16le", 0, GetWindowTextW(window, text, 256) * 2);
}

/** Empty for a program that runs as administrator. */
function pathOf(process) {
  const handle = OpenProcess(0x1000, false, process);
  if (!handle) return "";
  const path = Buffer.alloc(2048);
  const size = [1024];
  const isRead = QueryFullProcessImageNameW(handle, 0, path, size);
  CloseHandle(handle);
  return isRead ? path.toString("utf16le", 0, size[0] * 2) : "";
}

/** What a program calls itself, such as "Google Chrome" for `chrome.exe`. */
// Until there is an installer, Thumbdesk runs inside Electron.
const names = new Map([[process.execPath, "Thumbdesk"]]);
function nameOf(path) {
  if (!names.has(path)) names.set(path, describe(path) || basename(path).replace(/\.exe$/i, ""));
  return names.get(path);
}

function describe(path) {
  const size = GetFileVersionInfoSizeW(path, [0]);
  if (!size) return "";
  const data = Buffer.alloc(size);
  if (!GetFileVersionInfoW(path, 0, size, data)) return "";
  const value = [null];
  const length = [0];
  if (!VerQueryValueW(data, "\\VarFileInfo\\Translation", value, length) || length[0] < 4) return "";
  const [language, page] = koffi.decode(value[0], koffi.array("uint16", 2));
  const hex = (number) => number.toString(16).padStart(4, "0");
  const block = `\\StringFileInfo\\${hex(language)}${hex(page)}\\FileDescription`;
  if (!VerQueryValueW(data, block, value, length) || !length[0]) return "";
  return koffi.decode(value[0], "char16", length[0]).replace(/\0.*$/s, "").trim();
}

/** All windows, the one in front first. */
function openWindows() {
  const all = [];
  const shell = Number(GetShellWindow());
  EnumWindows((window) => {
    if (Number(window) === shell || !IsWindowVisible(window)) return true;
    const title = titleOf(window);
    if (!title) return true;
    const style = GetWindowLongW(window, EXSTYLE);
    // Small helper windows, and windows that belong to another one, are not on the taskbar.
    if (!(style & APP_WINDOW) && (style & TOOL_WINDOW || Number(GetWindow(window, OWNER)))) return true;
    const cloaked = [0];
    DwmGetWindowAttribute(window, CLOAKED, cloaked, 4);
    // Hidden by Windows, for example on another virtual desktop.
    if (cloaked[0]) return true;
    const process = [0];
    GetProcess(window, process);
    all.push({ window: Number(window), process: process[0], title, path: pathOf(process[0]) });
    return true;
  }, 0);
  return all;
}

/** One entry for each program, in the order of its front window. At most 40. */
export function appsFrom(windows, nameFor) {
  const apps = new Map();
  for (const { window, process, title, path } of windows) {
    // Apps from the Store all run inside this one, so each of their windows counts for itself.
    const isHost = /\\ApplicationFrameHost\.exe$/i.test(path);
    const key = isHost ? window : path || process;
    if (apps.has(key)) continue;
    const name = isHost || !path ? title : nameFor(path);
    // The phone sends this number back. It is at most 32 bits, as the protocol asks.
    apps.set(key, { id: window | 0, name: name.slice(0, 60), path, window });
  }
  return [...apps.values()].slice(0, 40);
}

export const windowsDesktop = {
  apps: () => appsFrom(openWindows(), nameOf),
  /** The window in front, to mark its app. */
  front() {
    return this.processOf(GetForeground());
  },
  processOf(window) {
    const out = [0];
    GetProcess(window, out);
    return out[0];
  },
  activate(window) {
    if (IsIconic(window)) ShowWindow(window, 9);
    // Windows lets only the program with the latest input take the front. Moving the pointer by
    // nothing counts as input.
    mouseEvent(0x0001, 0, 0, 0, 0);
    if (!SetForegroundWindow(window)) SwitchToThisWindow(window, true);
  },
  lock: () => LockWorkStation(),
  sleep() {
    const powershell = join(process.env.SystemRoot, "System32", "WindowsPowerShell", "v1.0", "powershell.exe");
    const script = "Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.Application]::SetSuspendState('Suspend', $false, $false)";
    spawn(powershell, ["-NoProfile", "-NonInteractive", "-Command", script], { stdio: "ignore", windowsHide: true })
      .on("error", () => console.error("The laptop could not be put to sleep"));
  },
};
