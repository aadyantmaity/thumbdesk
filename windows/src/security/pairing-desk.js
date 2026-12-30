// Lets a new phone in with a 4-digit code that is only shown on the laptop's screen, like
// `PairingDesk.swift`. Four digits can be guessed, so few wrong tries are allowed, from all phones
// together.
import { randomInt } from "node:crypto";
import { RequestError } from "../server/request-handler.js";

export const CODE_LIFE = 5 * 60 * 1000;
export const MAX_WRONG_TRIES = 10;

export class PairingDesk {
  /** "closed", "showing", "added" or "blocked". */
  stage = "closed";
  code = null;
  name = null;
  #expires = 0;
  #wrongTries = 0;

  constructor({ clock = Date.now, onChange = () => {} } = {}) {
    Object.assign(this, { clock, onChange });
  }

  /** Someone at the laptop asked for a code. */
  open() {
    this.#wrongTries = 0;
    this.#showCode();
  }

  close() {
    this.#become("closed");
  }

  /**
   * Replaces an expired code. Call about once a second while a code is on screen.
   * Wrong tries keep counting, or waiting would give more of them.
   */
  tick() {
    if (this.stage === "showing" && this.clock() >= this.#expires) this.#showCode();
  }

  /**
   * Returns the name for the new phone. The right code works once. The phone proves that it has the
   * code without sending it, so `isRight` compares.
   */
  submit(name, isRight) {
    if (this.stage === "blocked") throw new RequestError("too-many");
    if (this.stage !== "showing" || this.clock() >= this.#expires) throw new RequestError("wrong-code");
    if (!isRight(this.code)) {
      if (++this.#wrongTries >= MAX_WRONG_TRIES) this.#become("blocked");
      throw new RequestError("wrong-code");
    }
    const plain = cleaned(name);
    this.#become("added", { name: plain });
    return plain;
  }

  #showCode() {
    this.#expires = this.clock() + CODE_LIFE;
    this.#become("showing", { code: String(randomInt(10000)).padStart(4, "0") });
  }

  #become(stage, { code = null, name = null } = {}) {
    Object.assign(this, { stage, code, name });
    this.onChange();
  }
}

/** The phone chooses this text and it appears on the laptop, so it must stay short and plain. */
export function cleaned(name) {
  const plain = String(name).replace(/[^\p{L}\p{M}\p{N} \-'’.]/gu, "").trim();
  // One visible character can hold thousands of accents, so count the parts.
  return plain ? [...plain].slice(0, 30).join("") : "iPhone";
}
