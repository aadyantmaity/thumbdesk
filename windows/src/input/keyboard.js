// Turns what the phone wants typed into key events, in order, like `KeyboardController.swift`. Every
// key is let go in the same step that pressed it, so nothing can stay held.
//
// Based on the input code of Couchpad for Mac, by way of Thumbdesk. See THIRD_PARTY.md.

/** More than anybody types. Protects the laptop from a phone that never stops. */
export const MAX_WAITING = 5000;
/** How much text goes in one step. */
const CHUNK = 16;

/** The phone's names for the modifiers, in the order they are pressed. Command is the Windows key. */
const MODIFIERS = [
  ["ctrl", { vk: 0x11 }],
  ["opt", { vk: 0x12 }],
  ["shift", { vk: 0x10 }],
  ["cmd", { vk: 0x5b, extended: true }],
];
/** Keys that sit in the same place on every keyboard. The phone's Delete deletes backwards. */
const SPECIAL = {
  enter: { vk: 0x0d }, tab: { vk: 0x09 }, space: { vk: 0x20 }, delete: { vk: 0x08 }, esc: { vk: 0x1b },
  left: { vk: 0x25, extended: true }, up: { vk: 0x26, extended: true },
  right: { vk: 0x27, extended: true }, down: { vk: 0x28, extended: true },
};

export const heldFor = (modifiers) =>
  MODIFIERS.filter(([name]) => modifiers.includes(name)).map(([, key]) => key);

function press(key, held) {
  return [
    ...held.map((one) => ({ type: "down", ...one })),
    { type: "down", ...key },
    { type: "up", ...key },
    ...[...held].reverse().map((one) => ({ type: "up", ...one })),
  ];
}

/** Text goes as characters, whatever the layout. Return and Tab have to be real keys. */
function typed(text) {
  const steps = [];
  let part = "";
  const finish = () => {
    if (part) steps.push([{ type: "text", text: part }]);
    part = "";
  };
  // Characters as people count them, so an emoji of several parts stays together.
  for (const { segment } of new Intl.Segmenter().segment(text)) {
    if (/^(\r?\n|\t)$/.test(segment)) {
      finish();
      steps.push(press(segment === "\t" ? SPECIAL.tab : SPECIAL.enter, []));
      continue;
    }
    if (part.length + segment.length > CHUNK) finish();
    part += segment;
    if (part.length >= CHUNK) finish();
  }
  finish();
  return steps;
}

/**
 * `system` has:
 * - `post(events)`: `{ type: "down" | "up", vk, extended }` and `{ type: "text", text }`.
 * - `find(character)`: the key for a character on the current keyboard layout, as
 *   `{ vk, modifiers }`, or null.
 */
export class KeyboardController {
  #waiting = [];
  #isWorking = false;

  constructor(system, pause = () => new Promise((done) => setTimeout(done, 8))) {
    Object.assign(this, { system, pause });
  }

  /** `message` is a checked `key` or `edit` message from the phone. */
  handle(message) {
    if (this.#waiting.length >= MAX_WAITING) return;
    if (message.t === "key") {
      const special = Object.hasOwn(SPECIAL, message.key) && SPECIAL[message.key];
      const found = special ? { vk: special.vk, modifiers: [] } : this.system.find(message.key);
      if (!found) return;
      const key = special || { vk: found.vk };
      this.#waiting.push(press(key, heldFor([...message.mods, ...found.modifiers])));
    } else {
      for (let i = 0; i < message.delete; i++) this.#waiting.push(press(SPECIAL.delete, []));
      this.#waiting.push(...typed(message.s));
    }
    this.#work();
  }

  /** Call when the phone is gone. Forgets what was not typed yet. */
  stop() {
    this.#waiting = [];
  }

  /** Some apps lose text that comes faster than this. */
  async #work() {
    if (this.#isWorking) return;
    this.#isWorking = true;
    while (this.#waiting.length) {
      this.system.post(this.#waiting.shift());
      await this.pause();
    }
    this.#isWorking = false;
  }
}
