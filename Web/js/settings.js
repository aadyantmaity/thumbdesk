const MODE = "thumbdesk.mode";

/** Safari can refuse storage. Then the choice lasts until the page is closed. */
export function savedMode() {
  try {
    return localStorage.getItem(MODE) === "trackpad" ? "trackpad" : "direct";
  } catch {
    return "direct";
  }
}

export function saveMode(mode) {
  try {
    localStorage.setItem(MODE, mode);
  } catch {
    // Not important enough to mention.
  }
}
