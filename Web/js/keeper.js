/** While the page is visible, ask this often whether the Mac is still there. */
const BEAT = 1500;
/** Without an answer for this long, the picture is old and touches would hit the wrong thing. */
const SLOW = 3000;
/** Then the connection counts as dead. WebRTC itself takes about 10 seconds to notice. */
const DEAD = 6000;
/** After coming back to the page, a living connection answers much faster than this. */
const DEAD_ON_RETURN = 1500;
const DELAYS = [0, 1000, 2000, 3000, 5000];

/** Problems that can pass by themselves. The others need somebody to do something. */
const PASSING = ["lost", "unreachable", "asleep"];

/**
 * Notices when the connection is dead and brings it back, as long as the page is visible.
 *
 * iOS stops pages in the background, often without telling them that the connection died.
 */
export class Keeper {
  /** off, connecting, live or waiting: for the next try. */
  #state = "off";
  #tries = 0;
  #lastHeard = 0;
  #isSlow = false;
  #isVisible = true;
  #canReturn = true;
  #beat;
  #timer;

  /**
   * - `connect()` starts a new connection.
   * - `ping()` asks the Mac to answer, and returns false if it cannot be asked.
   * - `onSlow(isSlow)` says that the Mac stopped answering, or answers again.
   * - `onDead()` says that the connection has to be replaced. It must call `ended("lost")`.
   */
  constructor({ connect, ping, onSlow, onDead, clock = globalThis }) {
    Object.assign(this, { connect, ping, onSlow, onDead, clock });
  }

  /** Whether it failed often enough to say why. The first failures are normal while Wi-Fi wakes up. */
  get isStuck() {
    return this.#tries > 1;
  }

  /** Somebody asked for a connection, or this did. */
  connecting() {
    this.#stop();
    this.#state = "connecting";
  }

  /** The Mac answers. The picture may come later, or not at all while the Mac's screen is off. */
  live() {
    if (this.#state === "live") return;
    this.#stop();
    this.#state = "live";
    this.#tries = 0;
    this.heard();
    if (this.#isVisible) this.#watch();
  }

  /** Any message shows that the Mac is there. */
  heard() {
    this.#lastHeard = this.clock.performance.now();
    this.#setSlow(false);
  }

  /** The connection is gone. `canReturn` is false if only a person can solve it. */
  ended(reason, canReturn) {
    this.#stop();
    this.#state = "off";
    this.#canReturn = canReturn;
    if (!PASSING.includes(reason)) return void (this.#tries = 0);
    // Asking at once would only disturb a Mac that is about to sleep.
    if (reason === "asleep") this.#tries = DELAYS.length - 1;
    const delay = DELAYS[Math.min(this.#tries++, DELAYS.length - 1)];
    this.#state = "waiting";
    if (this.#isVisible) this.#timer = this.clock.setTimeout(() => this.connect(), delay);
  }

  /** The page is visible again, or the network is back. */
  wake({ byPerson = true } = {}) {
    this.#isVisible = true;
    if (this.#state === "live") {
      // Whatever arrived before the pause proves nothing.
      this.#check(DEAD_ON_RETURN);
      this.#watch();
    } else if (this.#state === "waiting" || (byPerson && this.#state === "off" && this.#canReturn)) {
      this.#tries = 0;
      this.connect();
    }
  }

  /** The page is hidden. Trying now would only use the battery. */
  sleep() {
    this.#isVisible = false;
    // Stays slow if it was, so that the next answer brings the picture back.
    this.clock.clearInterval(this.#beat);
    this.clock.clearTimeout(this.#timer);
  }

  #watch() {
    this.clock.clearInterval(this.#beat);
    let last = this.clock.performance.now();
    this.#beat = this.clock.setInterval(() => {
      const now = this.clock.performance.now();
      const wasPaused = now - last > 3 * BEAT;
      last = now;
      // iOS can also pause a page without saying so.
      if (wasPaused) return this.#check(DEAD_ON_RETURN);
      const silence = now - this.#lastHeard;
      if (silence > DEAD) return this.onDead();
      this.#setSlow(silence > SLOW);
      this.ping();
    }, BEAT);
  }

  /** Asks now, and gives up after `limit` instead of the usual time. */
  #check(limit) {
    this.clock.clearTimeout(this.#timer);
    const asked = this.clock.performance.now();
    this.#lastHeard = asked - 0.001;
    if (!this.ping()) return this.onDead();
    this.#timer = this.clock.setTimeout(() => this.#lastHeard < asked && this.onDead(), limit);
  }

  #setSlow(isSlow) {
    if (this.#isSlow === isSlow) return;
    this.#isSlow = isSlow;
    this.onSlow(isSlow);
  }

  #stop() {
    this.clock.clearInterval(this.#beat);
    this.clock.clearTimeout(this.#timer);
    this.#isSlow = false;
  }
}
