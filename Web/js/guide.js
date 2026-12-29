import { savedSwitch, saveSwitch } from "./settings.js";

/** Says what the fingers do. Comes up once for each mode, and again from Settings. */
export class Guide {
  #seen;
  #mode;

  /** `behind` is everything that must wait while the guide is open. */
  constructor({ guide, behind, isSeen = (mode) => savedSwitch(`guide.${mode}`, false), onSeen = (mode) => saveSwitch(`guide.${mode}`, true) }) {
    Object.assign(this, { guide, behind, onSeen });
    this.#seen = { trackpad: isSeen("trackpad"), direct: isSeen("direct") };
    guide.querySelector("#guide-close").onclick = () => this.close();
  }

  offer(mode) {
    if (!this.#seen[mode] && this.guide.hidden) this.open(mode);
  }

  open(mode) {
    this.#mode = mode;
    for (const part of this.guide.querySelectorAll("[data-guide]")) part.hidden = part.dataset.guide !== mode;
    this.guide.hidden = false;
    this.guide.scrollTop = 0;
    this.behind.inert = true;
    this.guide.focus();
  }

  close() {
    this.guide.hidden = true;
    this.behind.inert = false;
    if (this.#seen[this.#mode]) return;
    this.#seen[this.#mode] = true;
    this.onSeen(this.#mode);
  }
}
