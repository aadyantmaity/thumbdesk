import { ask, ConnectionError } from "./api.js";

const KEY_NAME = "thumbdesk.key";

/** The four digits somebody typed, or null while they are not complete. */
export function codeFromTyping(text) {
  const digits = text.replace(/\D/g, "");
  return digits.length === 4 ? digits : null;
}

/** This phone's key. Safari can refuse storage, and then the phone needs a new code next time. */
export const savedKey = {
  read() {
    try {
      const key = localStorage.getItem(KEY_NAME) ?? "";
      return /^[A-Za-z0-9_-]{43}$/.test(key) ? key : null;
    } catch {
      return null;
    }
  },
  write(key) {
    try {
      localStorage.setItem(KEY_NAME, key);
    } catch {
      // Works until the page is closed.
    }
  },
  remove() {
    try {
      localStorage.removeItem(KEY_NAME);
    } catch {
      // There was nothing to remove.
    }
  },
};

/** Safari does not tell pages the name its owner gave the device. */
export function deviceName({ userAgent, maxTouchPoints }) {
  if (/iPhone/.test(userAgent)) return "iPhone";
  // An iPad says that it is a Mac, but no Mac has a touch screen.
  if (/iPad/.test(userAgent) || (/Macintosh/.test(userAgent) && maxTouchPoints > 1)) return "iPad";
  return "Browser";
}

/** Sends the code and returns a key for this phone. */
export async function pair(code, name, asker = ask) {
  const { key } = await asker("/api/pair", { code, name });
  if (typeof key !== "string") throw new ConnectionError("failed");
  return key;
}

const messages = {
  "no-key": "In Thumbdesk on your Mac, choose Connect iPhone. Then enter the code it shows.",
  "wrong-key": "Your Mac does not know this phone any more. In Thumbdesk on your Mac, choose Connect iPhone and enter the code.",
  "wrong-code": "That code is wrong or too old. Enter the one Thumbdesk shows now on your Mac.",
  "too-many": "Too many wrong tries. Wait 5 minutes, then show a new code on your Mac and reload this page.",
  foreign: "This page was opened with the wrong address. Open the one Thumbdesk shows on your Mac.",
  permission: "Thumbdesk needs permission to show your Mac’s screen. Allow it on your Mac, then try again.",
  unreachable:
    "Your Mac can’t be reached. Check that Thumbdesk is open and that both devices use the same Wi-Fi. If that does not help, open the address Thumbdesk shows on your Mac.",
  tailscale:
    "Your Mac can’t be reached. Check that Tailscale is on, on this iPhone and on your Mac, and that Thumbdesk is open and your Mac is awake.",
  ended: "Your Mac ended the connection.",
  asleep: "Your Mac is asleep. Wake it at the Mac, and your screen comes back here.",
  replaced: "Your Mac is showing its screen on another device or in another tab.",
  dark: "Your Mac’s screen is off. Turn it on at the Mac, or try again.",
};

/** `host` is the address of this page. Tailscale's start with 100. */
export function messageFor(code, host = globalThis.location?.hostname ?? "") {
  if (code === "unreachable" && host.startsWith("100.")) return messages.tailscale;
  return messages[code] ?? "Your Mac could not start the picture. Try again.";
}

/** When the phone needs a new code, which can be typed on the page. */
export function needsCode(code) {
  return ["no-key", "wrong-key", "wrong-code"].includes(code);
}

/** Trying again cannot help when a new code is needed. */
export function canRetry(code) {
  return !needsCode(code) && !["too-many", "foreign"].includes(code);
}
