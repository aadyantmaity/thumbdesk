// The phones that may connect without a new code, like `PhoneList.swift`.
import { randomUUID } from "node:crypto";

/**
 * `store.load()` returns the saved text, or null if nothing was saved yet. It throws if that can't be
 * told. `store.save(text)` keeps it.
 */
export class PhoneList {
  phones = [];
  /** True if the last change could not be saved. */
  hasSaveProblem = false;
  #isLoaded = false;

  constructor({ store, clock = Date.now, onChange = () => {} }) {
    Object.assign(this, { store, clock, onChange });
    this.canBeRead;
  }

  /** If the list can not be read, nothing may be saved, or the old list would be lost. */
  #load() {
    if (this.#isLoaded) return;
    const text = this.store.load();
    if (text !== null) {
      const saved = JSON.parse(text);
      if (!Array.isArray(saved)) throw new Error("Not a list");
      this.phones = saved.filter(
        (one) => typeof one?.id === "string" && typeof one.name === "string" && typeof one.key === "string",
      );
    }
    this.#isLoaded = true;
  }

  /** False while reading fails. Then nobody can say that a key is wrong. */
  get canBeRead() {
    try {
      this.#load();
    } catch {
      // Tried again the next time.
    }
    return this.#isLoaded;
  }

  #save(phones) {
    try {
      this.store.save(JSON.stringify(phones));
      this.hasSaveProblem = false;
    } catch (error) {
      this.hasSaveProblem = true;
      this.onChange();
      throw error;
    }
  }

  add(name, key) {
    this.#load();
    const now = this.clock();
    const phone = { id: randomUUID(), name: this.#freeName(name), key: key.toString("base64"), added: now, lastUsed: now };
    this.#save([...this.phones, phone]);
    this.phones.push(phone);
    this.onChange();
    return phone;
  }

  /** The key of a phone as bytes, or undefined. */
  keyOf(id) {
    const phone = this.canBeRead ? this.phones.find((one) => one.id === id) : undefined;
    return phone && Buffer.from(phone.key, "base64");
  }

  markUsed(id) {
    const phone = this.phones.find((one) => one.id === id);
    if (!phone) return;
    phone.lastUsed = this.clock();
    this.#trySave();
  }

  /** Takes effect at once, even if saving fails. */
  remove(id) {
    if (!this.canBeRead) return;
    this.phones = this.phones.filter((one) => one.id !== id);
    this.#trySave();
  }

  #trySave() {
    try {
      this.#save(this.phones);
    } catch {
      // `hasSaveProblem` says so.
    }
    this.onChange();
  }

  /** Safari does not say what the owner calls the phone, so several would all be "iPhone". */
  #freeName(name) {
    const taken = new Set(this.phones.map((one) => one.name));
    if (!taken.has(name)) return name;
    let number = 2;
    while (taken.has(`${name} ${number}`)) number++;
    return `${name} ${number}`;
  }
}
