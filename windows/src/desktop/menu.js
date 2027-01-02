// Fills one phone's menu, like `MenuReporter` in `Desktop.swift`. Icons are large, so each goes once
// per connection.

export class MenuReporter {
  #apps = [];
  #sentIcons = new Set();
  #sentDisplays = "";
  #round = 0;

  /** `desktop` is `windowsDesktop`, `iconOf(path)` gives a small PNG or null, and `send` takes a message. */
  constructor({ desktop, displays, iconOf, send }) {
    Object.assign(this, { desktop, displays, iconOf, send });
  }

  #shown() {
    return { displays: this.displays.items, display: this.displays.id };
  }

  /** Tells the phone when a display comes, goes or is switched. Its button depends on that. */
  reportDisplays() {
    const shown = this.#shown();
    if (JSON.stringify(shown) === this.#sentDisplays) return;
    this.#sentDisplays = JSON.stringify(shown);
    this.send({ t: "displays", ...shown });
  }

  async report() {
    const round = ++this.#round;
    const apps = (this.#apps = this.desktop.apps());
    const process = this.desktop.front();
    const front = apps.find((one) => this.desktop.processOf(one.window) === process)?.id;
    const shown = this.#shown();
    this.#sentDisplays = JSON.stringify(shown);
    this.send({ t: "menu", apps: apps.map(({ id, name }) => ({ id, name })), front, ...shown });
    for (const app of apps) {
      if (this.#sentIcons.has(app.id) || !app.path) continue;
      const png = await this.iconOf(app.path).catch(() => null);
      if (round !== this.#round) return;
      this.#sentIcons.add(app.id);
      if (png && png.length < 100_000) this.send({ t: "icon", id: app.id, png: png.toString("base64") });
    }
  }

  /** Only an app that the phone was told about can be brought to the front. */
  activate(id) {
    const app = this.#apps.find((one) => one.id === id);
    if (app) this.desktop.activate(app.window);
  }

  stop() {
    this.#round++;
  }
}
