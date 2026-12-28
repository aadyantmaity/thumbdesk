/** Reads the key from the part of the link after `#`, which is never sent when the page loads. */
export function keyFromHash(hash) {
  const key = new URLSearchParams(hash.replace(/^#/, "")).get("k") ?? "";
  return /^[A-Za-z0-9_-]{22}$/.test(key) ? key : null;
}

const messages = {
  "no-key": "Scan the QR code in Thumbdesk on your Mac.",
  "wrong-key": "This code no longer works. Scan the new QR code in Thumbdesk on your Mac.",
  permission: "Thumbdesk needs permission to show your Mac’s screen. Allow it on your Mac, then try again.",
  unreachable:
    "Your Mac can’t be reached. Check that Thumbdesk is open and that both devices use the same Wi-Fi.",
  ended: "The connection to your Mac ended.",
};

export function messageFor(code) {
  return messages[code] ?? "Your Mac could not start the picture. Try again.";
}

/** Trying again cannot help when the code itself is the problem. */
export function canRetry(code) {
  return code !== "no-key" && code !== "wrong-key";
}
