const MODE = "thumbdesk.mode";

/** Safari can refuse storage. Then the choice lasts until the page is closed. */
export function savedMode(start = "trackpad") {
  try {
    const saved = localStorage.getItem(MODE);
    return ["direct", "trackpad"].includes(saved) ? saved : start;
  } catch {
    return start;
  }
}

export function saveMode(mode) {
  try {
    localStorage.setItem(MODE, mode);
  } catch {
    // Not important enough to mention.
  }
}

const QUALITY = "thumbdesk.quality";

export function savedQuality() {
  try {
    const saved = localStorage.getItem(QUALITY);
    return ["sharp", "smooth"].includes(saved) ? saved : "auto";
  } catch {
    return "auto";
  }
}

export function saveQuality(quality) {
  try {
    localStorage.setItem(QUALITY, quality);
  } catch {
    // Not important enough to mention.
  }
}

const VIEW = "thumbdesk.view";

/** The zoom, in this tab only. iOS often throws away a page that was in the background. */
export function savedView() {
  try {
    const { zoom, x, y } = JSON.parse(sessionStorage.getItem(VIEW));
    return [zoom, x, y].every(Number.isFinite) && zoom >= 1 ? { zoom, x, y } : null;
  } catch {
    return null;
  }
}

export function saveView({ zoom, x, y }) {
  try {
    sessionStorage.setItem(VIEW, JSON.stringify({ zoom, x, y }));
  } catch {
    // Not important enough to mention.
  }
}

/** What somebody chose for a switch, or how it starts. */
export function savedSwitch(name, start = true) {
  try {
    const saved = localStorage.getItem(`thumbdesk.${name}`);
    return saved ? saved === "on" : start;
  } catch {
    return start;
  }
}

export function saveSwitch(name, isOn) {
  try {
    localStorage.setItem(`thumbdesk.${name}`, isOn ? "on" : "off");
  } catch {
    // Not important enough to mention.
  }
}
