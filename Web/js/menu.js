/** The one menu: open apps, volume, a few Mac controls, and the settings. */
export class Menu {
  isAllowed = false;
  #icons = new Map();
  #hasAsked = false;
  #displays = [];
  #display;

  /** `onSwitch` is told when something else comes to the front, and `onDisplay` the name of the next display. */
  constructor({ menu, opener, nextDisplay, send, onBlocked, onSwitch, onDisplay }) {
    Object.assign(this, { menu, opener, nextDisplay, send, onBlocked, onSwitch, onDisplay });
    nextDisplay.onclick = () => this.#goToNextDisplay();
    const find = (selector) => menu.querySelector(selector);
    this.main = find("#menu-main");
    this.settings = find("#settings");
    this.apps = find("#app-list");
    this.displays = find("#displays");
    this.volume = find("#volume");
    this.slider = find("#volume input");
    this.question = find("#sleep-question");
    this.connection = find("#connection");
    opener.onclick = () => (menu.hidden ? this.open() : this.close());
    this.slider.oninput = () => {
      if (!this.isAllowed) return this.#block();
      this.#showVolume(this.slider.value / 100);
      this.send({ t: "volume", level: this.slider.value / 100 });
    };
    for (const button of menu.querySelectorAll("[data-do]")) button.onclick = () => this.#do(button.dataset.do);
    find("#sleep").onclick = () => {
      this.question.hidden = false;
      this.question.scrollIntoView({ block: "nearest" });
    };
    find("#stay").onclick = () => (this.question.hidden = true);
    find("#open-settings").onclick = () => this.#showSettings(true);
    find("#close-settings").onclick = () => this.#showSettings(false);
  }

  handle(message) {
    if (message.t === "control") {
      this.isAllowed = message.allowed === true;
      // Asks once in advance, so the icons are there when the menu opens.
      if (!this.#hasAsked) this.send({ t: "menu" });
      this.#hasAsked = true;
    } else if (message.t === "menu") {
      this.#showApps(message.apps, message.front);
      this.#showDisplays(message.displays ?? [], message.display);
      this.volume.hidden = typeof message.volume !== "number";
      if (!this.volume.hidden) this.#showVolume(message.volume);
    } else if (message.t === "displays") {
      this.#showDisplays(message.displays, message.display);
    } else if (message.t === "icon") {
      this.#icons.set(message.id, `data:image/png;base64,${message.png}`);
      const image = this.apps.querySelector(`[data-app="${Number(message.id)}"] img`);
      if (image) image.src = this.#icons.get(message.id);
    }
  }

  open() {
    this.send({ t: "menu" });
    this.#showSettings(false);
    this.question.hidden = true;
    this.#setOpen(true);
  }

  close() {
    // Also stops the measuring there.
    this.connection.open = false;
    this.#setOpen(false);
  }

  /** The connection is gone. */
  reset() {
    this.close();
    this.isAllowed = false;
    this.#hasAsked = false;
    this.#icons.clear();
    this.#showDisplays([]);
  }

  #setOpen(isOpen) {
    this.menu.hidden = !isOpen;
    this.opener.setAttribute("aria-expanded", String(isOpen));
  }

  #showSettings(isShown) {
    this.settings.hidden = !isShown;
    this.main.hidden = isShown;
  }

  #showVolume(level) {
    this.slider.value = Math.round(level * 100);
    this.slider.style.setProperty("--level", `${this.slider.value}%`);
  }

  #do(action) {
    if (!this.isAllowed) return this.#block();
    this.send({ t: "mac", do: action });
    this.#leave();
  }

  #block() {
    this.close();
    this.onBlocked();
  }

  #leave() {
    this.close();
    this.onSwitch();
  }

  /** The Mac answers with the display it really shows. Quick taps go on from the one asked for last. */
  #goToNextDisplay() {
    const place = this.#displays.findIndex(({ id }) => id === this.#display);
    const next = this.#displays[(place + 1) % this.#displays.length];
    this.#display = next.id;
    this.send({ t: "display", id: next.id });
    this.close();
    this.onDisplay(next.name);
  }

  /** With one display there is nothing to choose. */
  #showDisplays(displays, current) {
    this.#displays = displays;
    this.#display = current;
    this.displays.hidden = this.nextDisplay.hidden = displays.length < 2;
    const buttons = displays.map(({ id, name }) => {
      const button = document.createElement("button");
      button.type = "button";
      button.textContent = name;
      button.setAttribute("aria-pressed", String(id === current));
      button.onclick = () => {
        if (id !== current) this.send({ t: "display", id });
        this.close();
      };
      return button;
    });
    this.displays.replaceChildren(...buttons);
  }

  #showApps(apps, front) {
    const items = apps.map(({ id, name }) => {
      const button = document.createElement("button");
      button.type = "button";
      button.dataset.app = id;
      if (id === front) button.setAttribute("aria-current", "true");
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
    this.apps.replaceChildren(...items);
  }
}
