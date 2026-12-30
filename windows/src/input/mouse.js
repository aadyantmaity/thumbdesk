// Turns what the phone wants into mouse events, and never leaves a button held down, like
// `MouseController.swift`. Positions from the phone go from 0 to 1 across the shared display.
//
// Based on the input code of Couchpad for Mac, by way of Thumbdesk. See THIRD_PARTY.md.

/** If the phone is silent this long during a drag, the button is released. */
export const SILENCE_LIMIT = 3000;
/** Windows only sees a double-click if both clicks land nearly on the same spot. A finger does not. */
const DOUBLE_CLICK_REACH = 40;

const clamp = (value, low, high) => Math.min(Math.max(value, low), high);

/**
 * `system` has:
 * - `post(event)`: `{ type: "move", x, y }`, `{ type: "down" | "up", button, x, y, modifiers }` or
 *   `{ type: "scroll", x, y }`. Places are in screen pixels, and a positive scroll moves the content
 *   right and down.
 * - `display()`: the shared display as `{ x, y, width, height }`.
 * - `cursor()`: `{ x, y }`.
 */
export class MouseController {
  isHolding = false;
  #silence = null;
  /** Where we last put the pointer. Windows needs a moment to report it. */
  #lastPlace = null;
  #lastClick = null;
  #restOfScroll = { x: 0, y: 0 };

  constructor(system, clock = () => performance.now()) {
    Object.assign(this, { system, clock });
  }

  /** `message` is a checked message from the phone. */
  handle(message) {
    const at = message.x == null ? null : { x: message.x, y: message.y };
    if (message.t === "to") this.#move(this.#point(at));
    else if (message.t === "by") {
      const { width, height } = this.system.display();
      const from = this.#cursor();
      this.#move({ x: from.x + message.x * width, y: from.y + message.y * height });
    } else if (message.t === "click") {
      this.release();
      if (at) this.#move(this.#point(at));
      this.#click(message.b, message.n, message.mods ?? []);
    } else if (message.t === "press") {
      this.release();
      if (at) this.#move(this.#point(at));
      this.isHolding = true;
      this.system.post({ type: "down", button: "left", ...this.#keepOnDisplay(this.#cursor()), modifiers: [] });
    } else if (message.t === "release") this.release();
    else if (message.t === "scroll") this.#scroll(message);
    this.#watchForSilence();
  }

  /** Call when the phone is gone, for whatever reason. */
  release() {
    clearTimeout(this.#silence);
    if (!this.isHolding) return;
    this.isHolding = false;
    this.system.post({ type: "up", button: "left", ...this.#cursor(), modifiers: [] });
  }

  /** The pointer on the shared display, from 0 to 1. */
  get position() {
    const display = this.system.display();
    const place = this.#keepOnDisplay(this.#cursor());
    return {
      x: (place.x - display.x) / Math.max(1, display.width - 1),
      y: (place.y - display.y) / Math.max(1, display.height - 1),
    };
  }

  #click(button, count, modifiers) {
    let place = this.#keepOnDisplay(this.#cursor());
    const last = this.#lastClick;
    if (count > 1 && last && Math.hypot(place.x - last.x, place.y - last.y) <= DOUBLE_CLICK_REACH) {
      place = last;
      this.#move(place);
    }
    this.#lastClick = place;
    this.system.post({ type: "down", button, ...place, modifiers });
    this.system.post({ type: "up", button, ...place, modifiers });
  }

  #cursor() {
    if (this.#lastPlace && this.clock() - this.#lastPlace.time < 200) return this.#lastPlace.point;
    return this.system.cursor();
  }

  #point({ x, y }) {
    const display = this.system.display();
    return { x: display.x + x * (display.width - 1), y: display.y + y * (display.height - 1) };
  }

  /** The phone sees one display, so the pointer must not get lost on another. */
  #keepOnDisplay({ x, y }) {
    const display = this.system.display();
    return {
      x: Math.round(clamp(x, display.x, display.x + display.width - 1)),
      y: Math.round(clamp(y, display.y, display.y + display.height - 1)),
    };
  }

  #move(target) {
    const point = this.#keepOnDisplay(target);
    this.#lastPlace = { point, time: this.clock() };
    this.system.post({ type: "move", ...point });
  }

  #scroll({ x, y }) {
    const { width, height } = this.system.display();
    // Scrolling counts in whole steps, so keep the rest for the next time.
    this.#restOfScroll.x += x * width;
    this.#restOfScroll.y += y * height;
    const whole = { x: Math.trunc(this.#restOfScroll.x), y: Math.trunc(this.#restOfScroll.y) };
    if (!whole.x && !whole.y) return;
    this.#restOfScroll.x -= whole.x;
    this.#restOfScroll.y -= whole.y;
    this.system.post({ type: "scroll", ...whole });
  }

  #watchForSilence() {
    clearTimeout(this.#silence);
    if (this.isHolding) this.#silence = setTimeout(() => this.release(), SILENCE_LIMIT);
  }
}
