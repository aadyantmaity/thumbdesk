/** Below this speed, in points per millisecond, thrown pages stop. */
const FLING_END = 0.02;
const FLING_SLOWDOWN = 325;
/** Slower than this, lifting the fingers just stops. */
const FLING_START = 0.25;
/** The Mac refuses more pixels than this at once. */
const SCROLL_LIMIT = 2000;
/** The Mac lets go of the button if it hears nothing for 3 seconds. */
const STILL_HERE = 1000;

/** How far the cursor goes for a finger movement. Slow is exact, fast is far. From Couchpad. */
export function gain(speed) {
  return 1.6 * (0.4 + 1.2 * Math.min(speed, 2.5));
}

/** Makes all scrolling slower or faster. Chosen by feel. */
const SCROLL_SPEED = 0.65;

/** How many pixels the Mac scrolls for each point of a finger. It does not depend on the size of the picture,
 * which is about four times smaller than the Mac's screen on an upright iPhone. */
export function scrollGain(speed) {
  return SCROLL_SPEED * (1 + Math.min(speed, 1.5));
}

/**
 * Turns gestures into messages for the Mac.
 *
 * - "direct": tap where you want to click. One finger drags the picture. With `isTouchLike`, it
 *   scrolls like on a phone instead, and drags the picture only while that is zoomed in. Holding and
 *   then sliding drags, for scroll bars and the edges of panels.
 * - "trackpad": one finger moves the cursor, from anywhere.
 */
export class Mouse {
  mode = "trackpad";
  /** The user chose the normal direction by feel. This turns it around. */
  isScrollReversed = false;
  /** True for a Windows laptop, which also changes the keys for switching desktops. */
  isTouchLike = false;
  /** Whether this one-finger slide scrolls. */
  #isSwiping = false;
  /** False until the Mac says that it may control the mouse. */
  isAllowed = false;
  isPaused = false;
  #pending = null;
  #frame = 0;
  #fling = null;
  #isHolding = false;
  #alive;

  /** `screen` has `positionAt`, `sizeOfDisplay`, `move` and `reveal`. `onBlocked` explains why nothing happens.
   * `takeModifiers` gives held keys such as "cmd". `onPress` is told about every click and drag, and `onSwipe` when something else comes to the front. */
  constructor({ send, screen, onBlocked, takeModifiers = () => [], onPress = () => {}, onSwipe = () => {}, frames = globalThis }) {
    Object.assign(this, { send, screen, onBlocked, takeModifiers, onPress, onSwipe, frames });
  }

  get #isOn() {
    return this.isAllowed && !this.isPaused;
  }

  /** What `watchGestures` calls. */
  get gestures() {
    return {
      touch: () => {
        this.#fling = null;
        this.#isSwiping = false;
      },
      tap: ({ point, count }) => this.#click("left", point, count),
      longPress: ({ point }) => this.#click("right", point, 1),
      waitsAfterLongPress: () => this.#scrollsLikeAPhone && this.#isOn,
      pressed: ({ point }) => this.#pointAt(point),
      move: (step) => this.#move(step),
      moveEnd: (speed) => this.#isSwiping && this.#startFling(speed),
      holdStart: ({ point }) => this.#press(point),
      holdMove: (step) => this.#drag(step),
      holdEnd: () => this.release(),
      scrollStart: ({ point }) => this.#startScroll(point),
      scroll: (step) => this.#scroll(step),
      fling: (speed) => this.#startFling(speed),
      swipe: (swipe) => this.#swipe(swipe),
      zoom: (change) => this.isPaused || this.screen.move(change),
    };
  }

  handle(message) {
    if (message.t === "control") {
      this.isAllowed = message.allowed === true;
      if (!this.isAllowed) this.release();
    }
    if (message.t === "cursor" && this.mode === "trackpad") this.screen.reveal(message);
  }

  /** Forgets everything, because the connection is gone. The Mac lets go by itself. */
  reset() {
    this.isAllowed = false;
    this.#stop();
  }

  release() {
    if (this.#isHolding) {
      this.#flush();
      this.send({ t: "release" });
    }
    this.#stop();
  }

  #stop() {
    this.#isHolding = false;
    this.#pending = null;
    this.#fling = null;
    clearInterval(this.#alive);
  }

  /** The position under a finger, or null outside the picture. In trackpad mode, the cursor counts. */
  #target(point) {
    return this.mode === "direct" ? this.screen.positionAt(point) : {};
  }

  #click(button, point, count) {
    if (this.isPaused) return;
    if (!this.isAllowed) return this.onBlocked();
    const target = this.#target(point);
    if (!target) return;
    this.#flush();
    const mods = this.takeModifiers();
    this.send({ t: "click", b: button, n: count, ...target, ...(mods.length && { mods }) });
    this.onPress();
  }

  /** Puts the cursor there, so that the laptop shows what a slide would drag. */
  #pointAt(point) {
    const target = this.screen.positionAt(point);
    if (target) this.#queue({ ...this.#pending, to: target });
  }

  #press(point) {
    if (this.isPaused) return;
    if (!this.isAllowed) return this.onBlocked();
    const target = this.#target(point);
    if (!target) return;
    this.#flush();
    this.send({ t: "press", ...target });
    this.onPress();
    this.#isHolding = true;
    clearInterval(this.#alive);
    this.#alive = setInterval(() => this.send({ t: "alive" }), STILL_HERE);
  }

  #move(step) {
    if (this.mode === "trackpad" && this.#isOn) return this.#moveCursor(step);
    if (this.isPaused) return;
    // Without permission there is no cursor to move, so the finger drags the picture in both modes.
    if (this.#swipeToScroll(step)) return;
    this.screen.move({ from: step.from, to: step.to, factor: 1 });
  }

  get #scrollsLikeAPhone() {
    return this.isTouchLike && this.mode === "direct";
  }

  /** Laptop pixels under one point of the phone, so that the page keeps up with the finger. */
  get #pixelsPerPoint() {
    return this.screen.pixelsAcross / this.screen.sizeOfDisplay.width;
  }

  /** Scrolls what is under the finger. False if the finger should drag the picture instead. */
  #swipeToScroll({ from, to }) {
    if (!this.#scrollsLikeAPhone || !this.isAllowed) return false;
    if (!this.#isSwiping) {
      // A zoomed picture is dragged, like a zoomed photo. Two fingers still scroll then.
      const target = !this.screen.isZoomed && this.screen.positionAt(from);
      if (!target) return false;
      this.#isSwiping = true;
      this.#queue({ ...this.#pending, to: target });
    }
    this.#scroll({ x: to.x - from.x, y: to.y - from.y });
    return true;
  }

  #drag(step) {
    if (!this.#isHolding) return;
    if (this.mode === "trackpad") return this.#moveCursor(step);
    const target = this.screen.positionAt(step.to, { isClamped: true });
    this.#queue({ ...this.#pending, to: target });
  }

  #moveCursor({ from, to, time }) {
    const x = to.x - from.x;
    const y = to.y - from.y;
    const size = this.screen.sizeOfDisplay;
    const factor = gain(Math.hypot(x, y) / time);
    const by = this.#pending?.by ?? { x: 0, y: 0 };
    this.#queue({
      ...this.#pending,
      by: { x: by.x + (x * factor) / size.width, y: by.y + (y * factor) / size.height },
    });
  }

  #startScroll(point) {
    if (this.isPaused) return;
    if (!this.isAllowed) return this.onBlocked();
    // macOS scrolls whatever is under the cursor.
    const target = this.mode === "direct" && this.screen.positionAt(point);
    if (target) this.#queue({ ...this.#pending, to: target });
  }

  /** Like on a Mac's trackpad: the desktops follow the fingers, so left shows the next one. */
  #swipe({ way, point }) {
    if (this.isPaused) return;
    if (!this.isAllowed) return this.onBlocked();
    // With two displays, macOS switches the one with the cursor.
    const target = this.mode === "direct" && this.screen.positionAt(point);
    if (target) this.#queue({ ...this.#pending, to: target });
    this.#flush();
    // Windows switches desktops with the Windows key too. `isTouchLike` means that it is Windows.
    const mods = this.isTouchLike ? ["ctrl", "cmd"] : ["ctrl"];
    if (way === "up") this.send({ t: "mac", do: "mission-control" });
    else this.send({ t: "key", key: way === "left" ? "right" : "left", mods });
    this.onPress();
    this.onSwipe();
  }

  #scroll({ x, y, speed }) {
    if (!this.#isOn) return;
    const scroll = this.#pending?.scroll ?? { x: 0, y: 0 };
    // Like on a phone, the page goes with the finger. Otherwise the Mac's way of scrolling.
    const way = (this.isScrollReversed ? 1 : -1) * (this.#scrollsLikeAPhone ? -1 : 1);
    const factor = way * (this.#scrollsLikeAPhone ? this.#pixelsPerPoint : scrollGain(speed));
    this.#queue({
      ...this.#pending,
      scroll: { x: scroll.x + factor * x, y: scroll.y + factor * y },
    });
  }

  #startFling(speed) {
    if (!this.#isOn || Math.hypot(speed.x, speed.y) < FLING_START) return;
    const fling = { ...speed };
    this.#fling = fling;
    let last = this.frames.performance.now();
    const step = (now) => {
      if (this.#fling !== fling || !this.#isOn) return;
      const time = Math.min(50, Math.max(0, now - last));
      last = now;
      this.#scroll({ x: fling.x * time, y: fling.y * time, speed: Math.hypot(fling.x, fling.y) });
      const slow = Math.exp(-time / FLING_SLOWDOWN);
      fling.x *= slow;
      fling.y *= slow;
      if (Math.hypot(fling.x, fling.y) < FLING_END) this.#fling = null;
      else this.frames.requestAnimationFrame(step);
    };
    this.frames.requestAnimationFrame(step);
  }

  /** Sends the first movement at once, then once per frame. Fingers report more often than that. */
  #queue(pending) {
    this.#pending = pending;
    if (this.#frame) return;
    this.#flush();
    const next = () => {
      this.#frame = 0;
      if (!this.#pending) return;
      this.#flush();
      this.#frame = this.frames.requestAnimationFrame(next);
    };
    this.#frame = this.frames.requestAnimationFrame(next);
  }

  #flush() {
    const pending = this.#pending;
    this.#pending = null;
    if (!pending) return;
    const limit = ({ x, y }, most) => ({ x: Math.min(most, Math.max(-most, x)), y: Math.min(most, Math.max(-most, y)) });
    if (pending.to) this.send({ t: "to", ...pending.to });
    if (pending.by) this.send({ t: "by", ...limit(pending.by, 1) });
    if (pending.scroll) this.send({ t: "scroll", ...limit(pending.scroll, SCROLL_LIMIT) });
  }
}
