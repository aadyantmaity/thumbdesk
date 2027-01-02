import { compareStats, describeStats, readStats } from "./stats.js";

const $ = (id) => document.getElementById(id);
const whole = (number) => Math.round(number);

/** The connection numbers and speed tests in the settings. Measures only while they are open. */
export class Panel {
  #timer;
  #last;
  #isTesting = false;
  #connection;
  #giveUp = () => {};

  #onTest;
  #words;

  /** `say` changes the words for a Windows laptop. */
  constructor({ onTest, say = (text) => text }) {
    this.#words = say;
    this.#onTest = onTest;
    $("connection").ontoggle = () => this.#measure($("connection").open);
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
    if (!connection) this.#giveUp();
    this.#last = null;
  }

  #measure(isOpen) {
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
    $("result").textContent = this.#words(text);
  }

  async #run(work) {
    if (this.#isTesting || !this.#connection) return;
    this.#isTesting = true;
    $("test").disabled = $("compare").disabled = true;
    this.#say("Starting the test…");
    this.#onTest(true);
    try {
      const isGone = new Promise((_, reject) => (this.#giveUp = reject));
      this.#say(await Promise.race([work(this.#connection.test), isGone]));
    } catch {
      this.#say("The test did not finish. Keep this page open and try again.");
    }
    this.#onTest(false);
    this.#isTesting = false;
    $("test").disabled = $("compare").disabled = false;
  }
}
