import { ask, ConnectionError } from "./api.js";

const KEY_NAME = "thumbdesk.key";
const ASK_EVERY = 1000;

/** Reads the one-time code after `#` in the link, which is never sent when the page loads. */
export function codeFromHash(hash) {
  const code = new URLSearchParams(hash.replace(/^#/, "")).get("c") ?? "";
  return /^[A-Za-z0-9_-]{22}$/.test(code) ? code : null;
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

/**
 * Sends the code, shows the number with `onNumber`, and waits for someone to click Allow.
 * Returns this phone's key. Stops with the code "cancelled" when `signal` is aborted.
 */
export async function pair(code, name, { onNumber, signal, asker = ask, wait = ASK_EVERY }) {
  const check = () => {
    if (signal?.aborted) throw new ConnectionError("cancelled");
  };
  const { ticket, number } = await asker("/api/pair", { code, name });
  check();
  onNumber(number);
  let failures = 0;
  for (;;) {
    await new Promise((resolve) => setTimeout(resolve, wait));
    check();
    let decision;
    try {
      decision = await asker("/api/decision", { ticket });
      failures = 0;
    } catch (error) {
      // One lost request must not end the wait.
      if (error.code === "unreachable" && ++failures < 5) continue;
      throw new ConnectionError(error.code === "wrong-code" ? "expired" : error.code);
    }
    check();
    if (decision.state === "allowed" && decision.key) return decision.key;
    if (decision.state === "denied") throw new ConnectionError("denied");
  }
}

const messages = {
  "no-key": "In Thumbdesk on your Mac, choose Connect iPhone. Then scan the QR code with your iPhone’s camera.",
  "wrong-key": "Your Mac does not allow this phone any more. In Thumbdesk on your Mac, choose Connect iPhone and scan the QR code.",
  "wrong-code": "This QR code was already used or is too old. Scan the one Thumbdesk shows now on your Mac.",
  expired: "Nobody clicked Allow in time. Scan the new QR code on your Mac.",
  denied: "Your Mac did not allow this phone.",
  "too-many": "Too many wrong tries. Wait 5 minutes, then scan a new QR code.",
  foreign: "This page was opened with the wrong address. Scan the QR code in Thumbdesk on your Mac.",
  permission: "Thumbdesk needs permission to show your Mac’s screen. Allow it on your Mac, then try again.",
  unreachable:
    "Your Mac can’t be reached. Check that Thumbdesk is open and that both devices use the same Wi-Fi.",
  ended: "The connection to your Mac ended.",
};

export function messageFor(code) {
  return messages[code] ?? "Your Mac could not start the picture. Try again.";
}

/** Trying again cannot help when a new code or a decision at the Mac is needed. */
export function canRetry(code) {
  return !["no-key", "wrong-key", "wrong-code", "expired", "denied", "too-many", "foreign"].includes(code);
}
