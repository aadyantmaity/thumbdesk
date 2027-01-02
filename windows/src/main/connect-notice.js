// When to say that a phone is watching, like the Mac: not again if the same phone only comes back.
export const QUIET = 5 * 60 * 1000;

export class ConnectNotice {
  #left = new Map();

  constructor(clock = () => Date.now()) {
    this.clock = clock;
  }

  /** True if this is worth a notice. */
  joined(phoneId) {
    const left = this.#left.get(phoneId);
    return left === undefined || this.clock() - left > QUIET;
  }

  left(phoneId) {
    this.#left.set(phoneId, this.clock());
  }
}
