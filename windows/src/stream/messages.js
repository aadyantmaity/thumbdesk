// What a phone may ask for, like `PhoneMessage` in `Messages.swift`. Anything that does not fit exactly
// is refused. Extra fields are ignored, as there.

export const MAX_SIZE = 1024;

const MODIFIERS = ["cmd", "opt", "ctrl", "shift"];
const SPECIAL_KEYS = ["enter", "tab", "space", "delete", "esc", "left", "right", "up", "down"];
const PICTURE_MODES = ["auto", "sharp", "smooth"];
const ACTIONS = ["mission-control", "lock", "sleep"];

const isNumber = (value, low, high) => typeof value === "number" && value >= low && value <= high;
const isWhole = (value, low, high) => Number.isInteger(value) && isNumber(value, low, high);
const isBoolean = (value) => typeof value === "boolean";
const isText = (value) => typeof value === "string";
/** Control characters do things in some apps that nobody typed. */
const isTypable = (text) => !/\p{Cc}/u.test(text);
const hasModifiers = (mods) => Array.isArray(mods) && mods.length <= 4 && mods.every((one) => MODIFIERS.includes(one));

/** A position is both numbers or neither. */
const mayHavePosition = ({ x, y }) => (x == null && y == null) || (isNumber(x, 0, 1) && isNumber(y, 0, 1));
/** In displays, so at most the whole one at once. Scrolling has its own limit, in pixels. */
const isDistance = ({ x, y }, most = 1) => isNumber(x, -most, most) && isNumber(y, -most, most);

/** One measurement for the log. All of it is numbers except the name of the setting. */
const isResult = (m) =>
  isText(m.label) && /^[A-Za-z0-9 .,]{1,40}$/.test(m.label) &&
  [m.middle, m.worst, m.fps, m.mbps, m.rtt, m.uneven].every((one) => isNumber(one, 0, 100000)) &&
  isWhole(m.missed, 0, 1000) && isWhole(m.dropped, 0, 1000000);

const CHECKS = {
  flash: (m) => isWhole(m.n, 0, 1000000),
  test: (m) => isBoolean(m.on),
  tune: (m) => isWhole(m.size, 640, 1920) && isWhole(m.fps, 10, 60) && isWhole(m.mbps, 1, 50),
  mode: (m) => PICTURE_MODES.includes(m.mode),
  view: ({ x, y, w, h }) =>
    isNumber(x, 0, 1) && isNumber(y, 0, 1) && isNumber(w, 0.01, 1) && isNumber(h, 0.01, 1) &&
    // A little slack, because the phone rounds.
    x + w <= 1.001 && y + h <= 1.001,
  to: (m) => m.x != null && mayHavePosition(m),
  by: (m) => isDistance(m),
  scroll: (m) => isDistance(m, 2000),
  click: (m) => ["left", "right"].includes(m.b) && isWhole(m.n, 1, 3) && hasModifiers(m.mods ?? []) && mayHavePosition(m),
  press: mayHavePosition,
  release: () => true,
  ping: () => true,
  alive: () => true,
  // One character as people count them, or the name of a key.
  key: (m) =>
    hasModifiers(m.mods) && isText(m.key) &&
    (SPECIAL_KEYS.includes(m.key) || ([...new Intl.Segmenter().segment(m.key)].length === 1 && isTypable(m.key))),
  edit: (m) => isWhole(m.delete, 0, 1000) && isText(m.s) && isTypable(m.s.replace(/[\n\t]/g, "")),
  typing: (m) => isBoolean(m.on),
  menu: () => true,
  volume: (m) => isNumber(m.level, 0, 1),
  activate: (m) => isWhole(m.id, -(2 ** 31), 2 ** 31 - 1),
  display: (m) => isWhole(m.id, 0, 2 ** 32 - 1),
  mac: (m) => ACTIONS.includes(m.do),
  result: isResult,
};

/** The message as an object, or null if it is refused. */
export function readMessage(text) {
  if (typeof text !== "string" || Buffer.byteLength(text) > MAX_SIZE) return null;
  let message;
  try {
    message = JSON.parse(text);
  } catch {
    return null;
  }
  if (message?.v !== 1 || !Object.hasOwn(CHECKS, message.t)) return null;
  return CHECKS[message.t](message) ? message : null;
}

/** Limits how many messages are read in one second. */
export class RateLimit {
  #start = -Infinity;
  #count = 0;

  constructor(perSecond, clock = () => performance.now()) {
    Object.assign(this, { perSecond, clock });
  }

  allows() {
    const now = this.clock();
    if (now - this.#start >= 1000) {
      this.#start = now;
      this.#count = 0;
    }
    return ++this.#count <= this.perSecond;
  }
}
