/**
 * What changed in a text, as numbers and letters. No page elements here.
 *
 * Autocorrect, dictation, emoji and other languages all change text in their own way. Comparing
 * the text before and after works for every one of them, and `keydown` does not.
 */
const segmenter = globalThis.Intl?.Segmenter && new Intl.Segmenter();

/** Characters as people count them: an emoji made of several parts is one. */
export function characters(text) {
  return segmenter ? [...segmenter.segment(text)].map(({ segment }) => segment) : [...text];
}

/** How to turn `before` into `after` when the cursor is at the end: delete some, then type. */
export function difference(before, after) {
  const old = characters(before);
  const now = characters(after);
  let same = 0;
  while (same < old.length && same < now.length && old[same] === now[same]) same++;
  return { delete: old.length - same, s: now.slice(same).join("") };
}

/** The Mac refuses messages over 1024 bytes, so long text goes in several. */
const MAX_BYTES = 700;
const encoder = new TextEncoder();

export function pieces(edit) {
  const result = [];
  let { delete: rest } = edit;
  for (; rest > 1000; rest -= 1000) result.push({ delete: 1000, s: "" });
  let part = "";
  let size = 0;
  for (const character of characters(edit.s)) {
    const bytes = encoder.encode(JSON.stringify(character)).length;
    if (size + bytes > MAX_BYTES) {
      result.push({ delete: rest, s: part });
      [rest, part, size] = [0, "", 0];
    }
    part += character;
    size += bytes;
  }
  if (rest || part) result.push({ delete: rest, s: part });
  return result;
}

const PLAIN = { "“": '"', "”": '"', "„": '"', "‘": "'", "’": "'", "—": "--", "–": "-", "…": "..." };

/** iPhones turn quotes and dashes into nicer ones. Commands in Terminal need the plain ones. */
export function plain(text) {
  return text.replace(/[“”„‘’—–…]/g, (character) => PLAIN[character]);
}

/** Command, Option, Control and Shift. One tap holds a key for the next one, a double tap locks it. */
export class Modifiers {
  #states = new Map();
  #tapped = { name: "", time: -Infinity };

  constructor(onChange = () => {}) {
    this.onChange = onChange;
  }

  /** "once", "locked" or undefined. */
  state(name) {
    return this.#states.get(name);
  }

  get active() {
    return [...this.#states.keys()];
  }

  tap(name, time) {
    const state = this.state(name);
    const isDouble = this.#tapped.name === name && time - this.#tapped.time < 400;
    this.#tapped = { name, time };
    if (!state) this.#states.set(name, "once");
    else if (state === "once" && isDouble) this.#states.set(name, "locked");
    else this.#states.delete(name);
    this.onChange();
  }

  /** The keys to use now. Lets go of the ones that were not locked. */
  take() {
    const { active } = this;
    if (!active.length) return active;
    for (const name of active) if (this.state(name) === "once") this.#states.delete(name);
    this.onChange();
    return active;
  }

  clear() {
    this.#states.clear();
    this.onChange();
  }
}
