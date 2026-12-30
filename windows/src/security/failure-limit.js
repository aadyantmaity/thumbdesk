// Stops an address that keeps sending wrong codes or keys, like `FailureLimit.swift`.

/** Fewer than the wrong tries that all addresses share, so one can not stop the owner. */
export const ALLOWED = 5;
export const PERIOD = 5 * 60 * 1000;
export const MAX_ADDRESSES = 500;

export class FailureLimit {
  #failures = new Map();

  constructor(clock = () => performance.now()) {
    this.clock = clock;
  }

  /**
   * Counts a try as wrong before it is checked, so many at once can not get past the limit.
   * False if the address has to wait.
   */
  begin(address) {
    const now = this.clock();
    const recent = (this.#failures.get(address) ?? []).filter((time) => now - time < PERIOD);
    if (recent.length >= ALLOWED) return false;
    // Put at the end, so the first one has been quiet the longest.
    this.#failures.delete(address);
    this.#failures.set(address, [...recent, now]);
    if (this.#failures.size > MAX_ADDRESSES) this.#failures.delete(this.#failures.keys().next().value);
    return true;
  }

  /** The try was not a wrong code or key after all. */
  takeBack(address) {
    this.#failures.get(address)?.pop();
  }

  recordSuccess(address) {
    this.#failures.delete(address);
  }
}
