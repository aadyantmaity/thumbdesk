import { ask, ConnectionError } from "./api.js";
import { pairing } from "./proof.js";

const NAME = "thumbdesk.phone";
/** From before version 0.4. It was sent over the network, so it is not used any more. */
const OLD_NAME = "thumbdesk.key";

/** The four digits somebody typed, or null while they are not complete. */
export function codeFromTyping(text) {
  const digits = text
    .replace(/[٠-٩۰-۹]/g, (digit) => digit.charCodeAt(0) & 15)
    .replace(/\D/g, "");
  return digits.length === 4 ? digits : null;
}

/** What this phone proves itself with. Safari can refuse storage, and then the phone needs a new code next time. */
export const savedPhone = {
  read() {
    try {
      localStorage.removeItem(OLD_NAME);
      const { id, key } = JSON.parse(localStorage.getItem(NAME)) ?? {};
      return typeof id === "string" && /^[A-Za-z0-9_-]{43}$/.test(key) ? { id, key } : null;
    } catch {
      return null;
    }
  },
  write(phone) {
    try {
      localStorage.setItem(NAME, JSON.stringify(phone));
    } catch {
      // Works until the page is closed.
    }
  },
  remove() {
    try {
      localStorage.removeItem(NAME);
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

/** Proves that somebody typed the code, and returns what this phone needs from now on. */
export async function pair(code, name, asker = ask, host = location.host) {
  const { request, finish } = pairing(await asker("/api/hello", {}), { code, name, host });
  const phone = finish(await asker("/api/pair", request));
  if (!phone) throw new ConnectionError("impostor");
  return phone;
}

const messages = {
  "no-key": "In Thumbdesk on your Mac, choose Connect iPhone. Then enter the code it shows.",
  "wrong-key": "Your Mac does not know this phone any more. In Thumbdesk on your Mac, choose Connect iPhone and enter the code.",
  removed: "This phone was removed on your Mac. To add it again, choose Connect iPhone in Thumbdesk there and enter the code.",
  stale: "That took too long. Enter the code again.",
  "wrong-code": "That code is wrong or too old. Enter the one Thumbdesk shows now on your Mac.",
  "too-many": "Too many wrong tries. Wait 5 minutes, then show a new code on your Mac and enter it.",
  foreign: "This page was opened with the wrong address. Open the one Thumbdesk shows on your Mac.",
  impostor:
    "Something else answered at your Mac’s address. Check which network your iPhone is on, then try again.",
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
  return ["no-key", "wrong-key", "removed", "wrong-code", "too-many"].includes(code);
}

/** Trying again cannot help when a new code is needed. */
export function canRetry(code) {
  return !needsCode(code) && code !== "foreign";
}
