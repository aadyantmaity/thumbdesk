// The display that the phone sees, like `DisplayChoice.swift`. Capture and the mouse both ask here, so
// they never disagree.

/** `screen` is Electron's. */
export class DisplayChoice {
  #chosen = null;

  constructor(screen) {
    this.screen = screen;
  }

  /** The chosen display, or the main one while that is not connected. */
  get current() {
    const chosen = this.screen.getAllDisplays().find((one) => one.id === this.#chosen);
    return chosen ?? this.screen.getPrimaryDisplay();
  }

  /** The number that the phone knows it by. */
  get id() {
    return this.current.id >>> 0;
  }

  /** In real pixels, which is what the mouse needs. Other displays can have negative places. */
  get bounds() {
    return this.screen.dipToScreenRect(null, this.current.bounds);
  }

  /** The main display comes first, then the others from left to right. */
  get items() {
    const main = this.screen.getPrimaryDisplay().id;
    const rank = (one) => (one.id === main ? 0 : 1);
    return this.screen
      .getAllDisplays()
      .toSorted((a, b) => rank(a) - rank(b) || a.bounds.x - b.bounds.x)
      .slice(0, 8)
      .map((one, i) => ({ id: one.id >>> 0, name: (one.label || `Display ${i + 1}`).slice(0, 40) }));
  }

  /** False if there is no such display. */
  choose(id) {
    const display = this.screen.getAllDisplays().find((one) => one.id >>> 0 === id);
    if (display) this.#chosen = display.id;
    return Boolean(display);
  }
}
