// Chooses the size and number of pictures that a connection can carry, like `PictureChoice.swift`.
// WebRTC already lowers the bitrate, but keeps many large pictures a second, which turns text to mush.

/** Less than the connection allows. Filling it makes pictures wait in line and arrive unevenly. */
export const MBPS = 12;

/** `needs`: below this many Mbps the next step looks better. */
const step = (size, fps, needs) => ({ size, fps, needs });
const STEPS = {
  auto: [step(1920, 60, 3.5), step(1920, 30, 1.4), step(1280, 30, 0.6), step(960, 30, 0)],
  sharp: [step(1920, 60, 6), step(1920, 30, 1.4), step(1920, 15, 0)],
  smooth: [step(1920, 60, 3.5), step(1280, 60, 1.6), step(1280, 30, 0.6), step(960, 30, 0)],
};

const SECONDS_TO_GO_DOWN = 2;
const SECONDS_TO_GO_UP = 4;
const LONGEST_WAIT = 32;

export class PictureChoice {
  index = 0;
  #badSeconds = 0;
  #goodSeconds = 0;
  #secondsSinceUp = Infinity;
  #wait = SECONDS_TO_GO_UP;

  constructor(mode = "auto") {
    this.mode = mode;
  }

  get settings() {
    const { size, fps } = STEPS[this.mode][this.index];
    return { size, fps, mbps: MBPS };
  }

  /**
   * Call once a second with `{ target, coarseness, offered, sent }`: the Mbps WebRTC thinks the
   * connection can carry, how coarse the picture is from 0 to 51, and pictures a second.
   * Returns true if the settings changed.
   */
  update({ target, coarseness, offered, sent }) {
    const steps = STEPS[this.mode];
    this.#secondsSinceUp++;

    // A still screen is always sharp in the end, so only movement can show a problem.
    const isMoving = offered >= 4;
    const isPoor = coarseness > 42 || sent < offered * 0.7;
    const isBad = isMoving && isPoor && target < steps[this.index].needs;
    this.#badSeconds = isBad ? this.#badSeconds + 1 : 0;
    if (this.#badSeconds >= SECONDS_TO_GO_DOWN && this.index < steps.length - 1) {
      let fitting = steps.findIndex((one) => one.needs <= target);
      if (fitting < 0) fitting = steps.length - 1;
      // The last step up was a mistake, so wait longer before the next one.
      this.#wait = this.#secondsSinceUp <= 10 ? Math.min(LONGEST_WAIT, this.#wait * 2) : SECONDS_TO_GO_UP;
      return this.#go(Math.max(this.index + 1, fitting));
    }

    const isGood = this.index > 0 && target >= steps[this.index - 1].needs * 1.4;
    this.#goodSeconds = isGood ? this.#goodSeconds + 1 : 0;
    if (this.#goodSeconds >= this.#wait) {
      this.#secondsSinceUp = 0;
      return this.#go(this.index - 1);
    }
    return false;
  }

  #go(index) {
    this.index = index;
    this.#badSeconds = 0;
    this.#goodSeconds = 0;
    return true;
  }
}

/**
 * How fast to start sending. Too fast floods a weak connection, and it can take 20 seconds to recover.
 * A good connection reaches full speed within about a second anyway.
 */
export class StartRate {
  #last = null;

  constructor(clock = () => performance.now()) {
    this.clock = clock;
  }

  remember(target) {
    if (target > 0) this.#last = { target, time: this.clock() };
  }

  /** In Mbps. A connection that was weak a moment ago is probably still weak. */
  mbps() {
    if (!this.#last || this.clock() - this.#last.time >= 10 * 60 * 1000) return 2.5;
    return Math.min(2.5, Math.max(0.6, this.#last.target * 0.8));
  }
}
