import { compareStats, describeStats, readStats } from "./stats.js";

const $ = (id) => document.getElementById(id);
const whole = (number) => Math.round(number);

/** The label with connection numbers, and the speed test buttons under it. */
export class Panel {
  #timer;
  #last;
  #isTesting = false;
  #connection;

  #onTest;

  constructor({ onTest, onOpen }) {
    this.#onTest = onTest;
    $("stats-toggle").onclick = () => {
      if ($("panel").hidden) onOpen();
      this.#setOpen($("panel").hidden);
    };
    $("test").onclick = () =>
      this.#run(async (test) => {
        const result = await test.run("Current settings", {
          onProgress: (done, all) => this.#say(`Testing ${done} of ${all}`),
        });
        return `Delay ${whole(result.middle)} ms, worst ${whole(result.worst)} ms\n${whole(result.fps)} frames a second, uneven by ${whole(result.uneven)} ms`;
      });
    $("compare").onclick = () =>
      this.#run(async (test) => {
        const results = await test.compare((done, all) =>
          this.#say(`Testing setting ${done} of ${all}. Keep this page open.`),
        );
        const lines = results.map(
          (result) => `${result.label}: ${whole(result.middle)} ms, ${whole(result.fps)} fps`,
        );
        return `Done. The results are on your Mac.\n${lines.join("\n")}`;
      });
  }

  /** `connection` has `pc` and `test`, or is null when there is none. */
  use(connection) {
    this.#connection = connection;
    this.#last = null;
    $("stats-toggle").hidden = !connection;
    if (!connection) this.#setOpen(false);
  }

  close() {
    this.#setOpen(false);
  }

  #setOpen(isOpen) {
    $("panel").hidden = !isOpen;
    $("stats-toggle").setAttribute("aria-expanded", String(isOpen));
    clearInterval(this.#timer);
    this.#last = null;
    if (isOpen) {
      this.#update();
      this.#timer = setInterval(() => this.#update(), 1000);
    }
  }

  async #update() {
    const connection = this.#connection;
    if (!connection) return;
    const stats = readStats(await connection.pc.getStats());
    if (stats && this.#last) $("stats").textContent = describeStats(compareStats(this.#last, stats));
    this.#last = stats;
  }

  #say(text) {
    $("result").textContent = text;
  }

  async #run(work) {
    if (this.#isTesting || !this.#connection) return;
    this.#isTesting = true;
    $("test").disabled = $("compare").disabled = true;
    this.#say("Starting the test…");
    this.#onTest(true);
    try {
      this.#say(await work(this.#connection.test));
    } catch {
      this.#say("The test did not finish. Keep this page open and try again.");
    }
    this.#onTest(false);
    this.#isTesting = false;
    $("test").disabled = $("compare").disabled = false;
  }
}
