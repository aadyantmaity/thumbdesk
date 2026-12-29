import { characters, difference, Modifiers, pieces, plain } from "./typing.js";

/** Safari says nothing about Delete in an empty field, so there is always something to delete. */
const PADDING = " ".repeat(8);
/** Long enough for autocorrect, which only looks at the last words. */
const MAX_KEPT = 1000;
const REPEAT_AFTER = 400;
const REPEAT_EVERY = 70;

/**
 * The iPhone's keyboard, typing on the Mac.
 *
 * It types into a hidden field here. Whatever changes in that field is sent to the Mac.
 * The field forgets its text when the cursor on the Mac may have moved, so it never deletes
 * something that it did not type.
 */
export class Keyboard {
  isAllowed = false;
  isPaused = false;
  /** False turns off autocorrect and capitals, and keeps quotes plain. */
  correctsText = true;
  #text = "";
  #isComposing = false;
  #field;
  #repeat;

  /** `sideways` matches while the iPhone is on its side, where its keyboard would cover the whole picture. */
  constructor({ field, keys, sideways, send, onBlocked, onSideways, onChange }) {
    Object.assign(this, { field, keys, sideways, send, onBlocked, onSideways, onChange });
    sideways?.addEventListener("change", () => sideways.matches && this.close());
    this.modifiers = new Modifiers(() => this.#showModifiers());
    this.reset();
    field.addEventListener("input", (event) => {
      // iOS also takes a three-finger swipe as undo. That must not delete anything on the Mac.
      if (event.inputType?.startsWith("history")) return this.reset();
      // Japanese or Chinese text is not final until it is chosen.
      if (!this.#isComposing && !event.isComposing) this.#sync();
    });
    field.addEventListener("compositionstart", () => (this.#isComposing = true));
    field.addEventListener("compositionend", () => {
      this.#isComposing = false;
      this.#sync();
    });
    field.addEventListener("focus", () => this.#setOpen(true));
    field.addEventListener("blur", () => this.#setOpen(false));
    for (const button of keys.querySelectorAll("button")) this.#watchButton(button);
  }

  get isOpen() {
    return this.keys.hidden === false;
  }

  /** Safari only opens its keyboard directly from a touch, so call this from one. */
  open() {
    if (this.isPaused) return;
    if (!this.isAllowed) return this.onBlocked();
    if (this.sideways?.matches) return this.onSideways();
    const isOn = this.correctsText;
    this.field.setAttribute("autocorrect", isOn ? "on" : "off");
    this.field.setAttribute("autocapitalize", isOn ? "sentences" : "none");
    this.field.setAttribute("spellcheck", String(isOn));
    this.reset();
    this.field.focus({ preventScroll: true });
  }

  close() {
    this.field.blur();
  }

  /** Forgets the text, because the cursor on the Mac is somewhere else now. */
  reset() {
    // Changing the field would break off what the person is composing.
    if (!this.#isComposing) this.#fill("");
  }

  handle(message) {
    if (message.t === "control") {
      this.isAllowed = message.allowed === true;
      if (!this.isAllowed) this.close();
    }
    if (message.t === "focus" && message.editing && message.field !== this.#field) {
      // The first answer after opening is about the field that was active all along.
      if (this.#field !== undefined) this.reset();
      this.#field = message.field;
    }
  }

  #setOpen(isOpen) {
    if (isOpen === this.isOpen) return;
    this.keys.hidden = !isOpen;
    if (!isOpen) {
      clearTimeout(this.#repeat);
      this.#isComposing = false;
      this.modifiers.clear();
      this.reset();
    }
    this.#field = undefined;
    this.send({ t: "typing", on: isOpen });
    this.onChange(isOpen);
  }

  #fill(text) {
    this.#text = text;
    this.field.value = PADDING + text;
    this.field.setSelectionRange(this.field.value.length, this.field.value.length);
  }

  #sync() {
    const { value } = this.field;
    const isWhole = value.startsWith(PADDING);
    let text = isWhole ? value.slice(PADDING.length) : value.trimStart();
    if (!this.correctsText) text = plain(text);
    const edit = difference(this.#text, text);
    // The padding lost something, so Delete was pressed with nothing else left to delete.
    if (!isWhole && !edit.delete && !edit.s) edit.delete = 1;
    if (this.modifiers.active.length && this.#useModifiers(edit)) return;
    for (const piece of pieces(edit)) this.send({ t: "edit", ...piece });
    this.#text = text;
    if (!isWhole) this.#fill(text);
    if (text.endsWith("\n") || characters(text).length > MAX_KEPT) this.reset();
  }

  /** With Command and so on held, one letter is a shortcut and not text. */
  #useModifiers(edit) {
    const typed = characters(edit.s);
    if (typed.length > 1 || (typed.length && edit.delete)) {
      // Dictation or a suggested word. Nobody means a shortcut with that.
      this.modifiers.take();
      return false;
    }
    if (!typed.length && !edit.delete) return true;
    // The iPhone makes the first letter a capital by itself. Shift has its own button.
    const names = { "\n": "enter", "\t": "tab", " ": "space" };
    const key = typed.length ? (names[typed[0]] ?? plain(typed[0]).toLowerCase()) : "delete";
    this.press(key);
    return true;
  }

  /** Sends one key with the modifiers held now. */
  press(key, mods = this.modifiers.take()) {
    if (!this.isAllowed || this.isPaused) return;
    this.send({ t: "key", key, mods });
    this.reset();
  }

  #watchButton(button) {
    const { key, mod, close } = button.dataset;
    const stop = () => clearTimeout(this.#repeat);
    // Without this, a touch on a button takes the focus and closes the keyboard.
    for (const name of ["touchstart", "mousedown"]) {
      button.addEventListener(name, (event) => event.preventDefault(), { passive: false });
    }
    button.addEventListener("pointerdown", (event) => {
      stop();
      if (mod) {
        this.modifiers.tap(mod, event.timeStamp);
        // Or the iPhone corrects the last word together with the shortcut, and that hides the shortcut.
        return this.reset();
      }
      if (close !== undefined) return;
      const held = this.modifiers.take();
      this.press(key, held);
      if (button.dataset.repeats === undefined) return;
      const again = () => {
        this.press(key, held);
        this.#repeat = setTimeout(again, REPEAT_EVERY);
      };
      this.#repeat = setTimeout(again, REPEAT_AFTER);
    });
    for (const name of ["pointerup", "pointercancel", "pointerleave"]) button.addEventListener(name, stop);
    if (close !== undefined) button.addEventListener("pointerup", () => this.close());
  }

  #showModifiers() {
    for (const button of this.keys.querySelectorAll("[data-mod]")) {
      const state = this.modifiers.state(button.dataset.mod);
      button.setAttribute("aria-pressed", String(Boolean(state)));
      button.classList.toggle("locked", state === "locked");
    }
  }
}
