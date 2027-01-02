import { changeStage, contains, fit, keepInside, move, reveal, toDisplay, typingSpot, visibleRegion, WHOLE, zoomToTyping } from "./view.js";

const EVERYTHING = { x: 0, y: 0, w: 1, h: 1 };
/** Asking for another part costs a whole new picture, so wait until the fingers rest. */
const REST = 250;
/** While dragging past the edge of the sharp part, ask at most this often. */
const HURRY = 400;

/**
 * Shows the Mac's display, zoomed and moved.
 *
 * The video may hold only a part of the display, so that part is sharp. An older picture of the
 * rest lies under it, so dragging never shows a hole.
 */
export class Screen {
  #view = WHOLE;
  #stage = { width: 1, height: 1 };
  #shape = 1.6;
  #across;
  /** The Mac's number for the display in the picture. */
  #display;
  /** What pictures of each size show, as "1920x1248" → region. The Mac announces every size. */
  #regions = new Map();
  #region = EVERYTHING;
  #asked = EVERYTHING;
  #askedAt = 0;
  #timer;
  #isPaused = false;
  #hasKept = false;
  /** Where text goes while the keyboard is open, as the Mac described it. */
  #typing = null;
  /** What the person looked at before typing zoomed in. */
  #before = null;

  constructor({ stage, video, backdrop, onAsk, onZoom = () => {} }) {
    Object.assign(this, { stage, video, backdrop, onAsk, onZoom });
    // Safari ignores "no zoom" in the page's settings, but not this.
    for (const name of ["gesturestart", "gesturechange", "dblclick", "contextmenu"]) {
      stage.addEventListener(name, (event) => event.preventDefault());
    }
    stage.addEventListener("touchstart", (event) => event.preventDefault(), { passive: false });
    video.addEventListener("resize", () => this.#matchPicture());
    new ResizeObserver(() => this.#measure()).observe(stage);
    this.#measure();
  }

  get region() {
    return this.#region;
  }

  get isZoomed() {
    return this.#view.zoom > 1;
  }

  /** How many pixels wide the display itself is. Only a Windows host says. */
  get pixelsAcross() {
    return this.#across ?? 1920;
  }

  /** Size of the whole display as it appears now, in points. Most of it can be outside the stage. */
  get sizeOfDisplay() {
    const { width, height } = fit(this.#stage, this.#shape);
    return { width: width * this.#view.zoom, height: height * this.#view.zoom };
  }

  /** The display position under a point on the stage, or null if it is beside the picture. */
  positionAt(point, { isClamped = false } = {}) {
    const { x, y } = toDisplay(point, this.#view, this.#stage, this.#shape);
    const inside = { x: Math.min(1, Math.max(0, x)), y: Math.min(1, Math.max(0, y)) };
    return isClamped || (inside.x === x && inside.y === y) ? inside : null;
  }

  /** Zooms and drags the view. See `move` in view.js. */
  move(change) {
    // The person looks somewhere else now. The next change in the text brings the view back.
    this.#typing = this.#before = null;
    this.#show(move(this.#view, change, this.#stage, this.#shape));
  }

  /** Shows where the text goes. Zooms in for a new field, and only follows after that. */
  showTyping(place, { isNew }) {
    this.#typing = place;
    if (isNew) {
      this.#remember();
      this.#show(zoomToTyping(this.#view, place, this.#stage, this.#shape));
    } else this.reveal(typingSpot(place));
  }

  /** Shows everything while typing, until `stopTyping`. */
  showWhole() {
    this.#remember();
    this.#show(WHOLE);
  }

  /** With the size of the stage, because the keyboard is about to change it. */
  #remember() {
    this.#before ??= { view: this.#view, stage: this.#stage };
  }

  /** Goes back to the earlier view, unless the person moved it meanwhile. */
  stopTyping() {
    const { view } = this;
    const wasChanged = this.#before !== null;
    this.#typing = this.#before = null;
    if (wasChanged) this.#show(view);
  }

  reveal(position) {
    // Everything is visible already.
    if (this.#view.zoom === 1) return;
    const view = reveal(this.#view, position, this.#stage, this.#shape);
    if (view !== this.#view) this.#show(view);
  }

  /** The Mac says which part of the display pictures of one size show. */
  handle(message) {
    if (message.t !== "picture") return;
    const { width, height, x, y, w, h, shape, display, across } = message;
    this.#across = across;
    const isOther = this.#display !== undefined && display !== this.#display;
    this.#display = display;
    // Nothing of the old display may stay, not even under the picture.
    if (isOther) this.#forget();
    const key = `${width}x${height}`;
    this.#regions.delete(key);
    this.#regions.set(key, { x, y, w, h });
    if (this.#regions.size > 8) this.#regions.delete(this.#regions.keys().next().value);
    if (shape > 0) this.#shape = shape;
    this.#matchPicture();
    this.#show(isOther ? WHOLE : keepInside(this.#view, this.#stage, this.#shape));
  }

  #forget() {
    this.#regions.clear();
    this.#typing = this.#before = null;
    this.#hasKept = false;
    this.backdrop.width = this.backdrop.height = 0;
  }

  /** What the person looks at, to come back to it after the page was closed. */
  get view() {
    if (!this.#before) return this.#view;
    return changeStage(this.#before.view, this.#before.stage, this.#stage, this.#shape);
  }

  set view(view) {
    // The stage may have changed just now.
    this.#measure();
    this.#show(keepInside(view, this.#stage, this.#shape));
  }

  /** Hides the video. The picture from `keepPicture` stays. */
  freeze() {
    this.video.style.visibility = "hidden";
  }

  /** Shows the video again. */
  thaw() {
    this.video.style.visibility = "";
  }

  /** Removes the picture, for example when this phone may not see it any more. */
  clear() {
    this.#hasKept = false;
    this.backdrop.width = this.backdrop.height = 0;
    this.#show(WHOLE);
  }

  get hasPicture() {
    return this.#hasKept;
  }

  /** A new connection starts with the whole display. */
  restart() {
    this.#regions.clear();
    this.#region = this.#asked = EVERYTHING;
    this.#draw();
  }

  /** Asks again for the part on screen, for example after connecting. */
  refresh() {
    this.#askSoon();
  }

  reset() {
    this.#typing = this.#before = null;
    this.#show(WHOLE);
  }

  /** The speed test needs the whole display and no changes. */
  pause(isPaused) {
    this.#isPaused = isPaused;
    if (isPaused) {
      this.reset();
      clearTimeout(this.#timer?.id);
      this.#timer = undefined;
      this.#ask(EVERYTHING);
    } else {
      this.#askSoon();
    }
  }

  #measure() {
    const stage = { width: this.stage.clientWidth, height: this.stage.clientHeight };
    if (stage.width < 1 || stage.height < 1) return;
    const view = changeStage(this.#view, this.#stage, stage, this.#shape);
    this.#stage = stage;
    this.#show(view);
    // The keyboard takes half of the stage while it opens.
    if (this.#typing) this.reveal(typingSpot(this.#typing));
  }

  #matchPicture() {
    const region = this.#regions.get(`${this.video.videoWidth}x${this.video.videoHeight}`);
    // An unknown size means the Mac's message is still on its way.
    if (!region) return;
    this.#region = region;
    this.#draw();
  }

  #show(view) {
    this.#view = view;
    this.onZoom(view.zoom > 1);
    this.#draw();
    this.#askSoon();
  }

  #draw() {
    const { zoom, x, y } = this.#view;
    const { width, height } = this.#stage;
    const fitted = Math.min(width, height * this.#shape);
    const shownWidth = fitted * zoom;
    const shownHeight = shownWidth / this.#shape;
    const place = (element, region) => {
      const left = width / 2 + (region.x - x) * shownWidth;
      const top = height / 2 + (region.y - y) * shownHeight;
      // The element keeps the size of the stage, and is only stretched. That is smooth.
      element.style.transform = `translate(${left}px, ${top}px) scale(${(region.w * shownWidth) / width}, ${(region.h * shownHeight) / height})`;
    };
    place(this.video, this.#region);
    place(this.backdrop, EVERYTHING);
  }

  #askSoon() {
    if (this.#isPaused) return;
    const visible = visibleRegion(this.#view, this.#stage, this.#shape);
    const isOutside = !contains(this.#region, visible);
    const wait = isOutside ? Math.max(0, this.#askedAt + HURRY - performance.now()) : REST;
    if (isOutside && this.#timer?.isHurried) return;
    clearTimeout(this.#timer?.id);
    const id = setTimeout(() => {
      this.#timer = undefined;
      this.#ask(visibleRegion(this.#view, this.#stage, this.#shape));
    }, wait);
    this.#timer = { id, isHurried: isOutside };
  }

  #ask(visible) {
    const { x, y, w, h } = this.#asked;
    if (x === visible.x && y === visible.y && w === visible.w && h === visible.h) return;
    this.keepPicture();
    // Sent even if nothing seems to change: only the Mac knows whether it can be sharper.
    if (!this.onAsk(visible)) return;
    this.#asked = visible;
    this.#askedAt = performance.now();
  }

  /** Copies the newest picture to the layer underneath, before the video moves elsewhere. */
  keepPicture() {
    const { videoWidth, videoHeight } = this.video;
    if (!videoWidth || !this.#regions.has(`${videoWidth}x${videoHeight}`)) return;
    const { backdrop } = this;
    this.#hasKept = true;
    const height = Math.round(1920 / this.#shape);
    if (backdrop.width !== 1920 || backdrop.height !== height) {
      backdrop.width = 1920;
      backdrop.height = height;
    }
    const { x, y, w, h } = this.#region;
    backdrop.getContext("2d").drawImage(this.video, x * 1920, y * height, w * 1920, h * height);
  }
}

/** Keeps the page inside the part of the window that the iPhone keyboard leaves free. */
export function followKeyboard(root) {
  const area = window.visualViewport;
  if (!area) return;
  const update = () => {
    const height = area.height * (area.scale ?? 1);
    const isOpen = window.innerHeight - height > 120;
    // iOS can leave the page scrolled after the iPhone turns, which pushes the buttons off the screen.
    if (!isOpen && area.offsetTop) window.scrollTo(0, 0);
    root.style.setProperty("--top", `${isOpen ? area.offsetTop : 0}px`);
    root.style.setProperty("--height", `${height}px`);
    root.classList.toggle("keyboard", isOpen);
  };
  area.addEventListener("resize", update);
  area.addEventListener("scroll", update);
  update();
}
