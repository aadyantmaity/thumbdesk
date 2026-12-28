import { buttonsFor } from "./app-buttons.js";

/** The row of buttons for the app in front, and the sheet with all open apps and Mac controls. */
export class Apps {
  isAllowed = false;
  #front;
  #apps = [];
  #icons = new Map();

  /** `press(key, mods)` presses a key. `onSwitch` is told when another app was chosen. */
  constructor({ row, buttons, opener, sheet, send, press, onBlocked, onSwitch, onOpen, onLock }) {
    Object.assign(this, { row, buttons, opener, sheet, send, press, onBlocked, onSwitch, onOpen, onLock });
    this.list = sheet.querySelector("#app-list");
    this.question = sheet.querySelector("#sleep-question");
    opener.onclick = () => (sheet.hidden ? this.open() : this.close());
    for (const button of sheet.querySelectorAll("[data-do]")) button.onclick = () => this.#do(button.dataset.do);
    sheet.querySelector("#sleep").onclick = () => this.#ask(true);
    sheet.querySelector("#stay").onclick = () => this.#ask(false);
  }

  handle(message) {
    if (message.t === "control") {
      this.isAllowed = message.allowed === true;
      // The Mac also uses this to start telling which app is in front.
      if (this.row.hidden) this.send({ t: "apps" });
    } else if (message.t === "front") {
      this.#front = message;
      this.row.hidden = false;
      this.#drawRow();
      this.#drawList();
    } else if (message.t === "apps") {
      this.#apps = message.apps;
      this.#drawList();
    } else if (message.t === "icon") {
      this.#icons.set(message.id, `data:image/png;base64,${message.png}`);
      if (message.id === this.#front?.id) this.#drawOpener();
      const image = this.list.querySelector(`[data-app="${Number(message.id)}"] img`);
      if (image) image.src = this.#icons.get(message.id);
    }
  }

  open() {
    this.onOpen();
    this.send({ t: "apps" });
    this.#ask(false);
    this.sheet.hidden = false;
    this.opener.setAttribute("aria-expanded", "true");
  }

  close() {
    this.sheet.hidden = true;
    this.opener.setAttribute("aria-expanded", "false");
  }

  /** The connection is gone. */
  reset() {
    this.close();
    this.row.hidden = true;
    this.isAllowed = false;
    this.#front = undefined;
    this.#icons.clear();
  }

  #ask(isAsking) {
    this.question.hidden = !isAsking;
  }

  #do(action) {
    if (!this.isAllowed) return this.#block();
    this.send({ t: "mac", do: action });
    if (action === "mission-control") this.#leave();
    if (action === "lock") {
      this.#leave();
      this.onLock();
    }
  }

  #block() {
    this.close();
    this.onBlocked();
  }

  #leave() {
    this.close();
    this.onSwitch();
  }

  #drawRow() {
    this.#drawOpener();
    const buttons = buttonsFor(this.#front.bundleId).map(({ label, key, mods, action }) => {
      const button = document.createElement("button");
      button.type = "button";
      button.textContent = label;
      button.onclick = () => {
        if (!this.isAllowed) return this.#block();
        if (action) this.send({ t: "mac", do: action });
        else this.press(key, mods);
      };
      return button;
    });
    this.buttons.replaceChildren(...buttons);
    this.buttons.scrollTo(0, 0);
  }

  #drawOpener() {
    const image = this.opener.querySelector("img");
    const icon = this.#icons.get(this.#front.id);
    image.hidden = !icon;
    if (icon) image.src = icon;
  }

  #drawList() {
    const items = this.#apps.map(({ id, name }) => {
      const button = document.createElement("button");
      button.type = "button";
      button.dataset.app = id;
      if (id === this.#front?.id) button.setAttribute("aria-current", "true");
      const image = document.createElement("img");
      image.alt = "";
      if (this.#icons.has(id)) image.src = this.#icons.get(id);
      const label = document.createElement("span");
      label.textContent = name;
      button.append(image, label);
      button.onclick = () => {
        if (!this.isAllowed) return this.#block();
        this.send({ t: "activate", id });
        this.#leave();
      };
      return button;
    });
    this.list.replaceChildren(...items);
  }
}
