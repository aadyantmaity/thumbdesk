// Lets one phone at a time see the screen: the second half of `PhoneHost.swift`, and what
// `PeerSession.swift` decides. The connection itself lives in a hidden window.
import { RequestError } from "../server/request-handler.js";
import { RateLimit, readMessage } from "./messages.js";
import { PictureChoice, StartRate } from "./picture-choice.js";

export const CONNECT_LIMIT = 15000;
// Wi-Fi can drop out for a moment, so wait before giving up.
export const DISCONNECT_LIMIT = 6000;
const MOUSE = ["to", "by", "click", "press", "release", "scroll", "alive"];

/**
 * `openPeer({ startMbps, onEvent })` returns `{ answer(sdp, address), send(text), apply(settings),
 * close(goodbye) }`. Events are `{ type: "state", state }`, `{ type: "open" }`,
 * `{ type: "message", data }`, `{ type: "picture", ... }` and `{ type: "sample", ... }`.
 */
export class Sessions {
  /** The phone that is connected or connecting. */
  #current = null;
  /** Counts connection attempts and disconnects, so an attempt can tell that it is out of date. */
  #attempt = 0;
  #startRate = new StartRate();
  #isLocked = false;

  /**
   * `mouse` is a `MouseController` and `keyboard` a `KeyboardController`. `createMenu(send)` makes a
   * `MenuReporter`, `displays` is a `DisplayChoice`, and `desktop` can `lock` and `sleep`.
   */
  constructor({ openPeer, phones, mouse, keyboard, createMenu, displays, desktop, pageId = "", onChange = () => {} }) {
    Object.assign(this, { openPeer, phones, mouse, keyboard, createMenu, displays, desktop, pageId, onChange });
  }

  get connectedPhoneId() {
    return this.#current?.isConnected ? this.#current.phoneId : null;
  }

  /** A new phone replaces the old one only if it can be answered. Returns the answer's SDP. */
  async connect({ phoneId, sdp, address, sender, isOnTailscale }) {
    const mine = ++this.#attempt;
    const session = {
      phoneId, address, sender, isOnTailscale, isConnected: false, isComparing: false,
      choice: new PictureChoice(), limit: new RateLimit(300), picture: null, timer: null,
    };
    session.menu = this.createMenu((message) => session === this.#current && this.#send(session, message));
    session.peer = this.openPeer({ startMbps: this.#startRate.mbps(), onEvent: (event) => this.#handle(session, event) });
    let answer;
    try {
      answer = await session.peer.answer(sdp, address);
      if (mine !== this.#attempt) throw new RequestError("failed");
      // The phone may have been removed in the meantime.
      if (!this.phones.keyOf(phoneId)) throw new RequestError("wrong-key");
    } catch (error) {
      session.peer.close();
      throw error;
    }
    this.#end("replaced");
    this.#current = session;
    session.peer.apply(session.choice.settings);
    this.#startDeadline(session, CONNECT_LIMIT);
    this.phones.markUsed(phoneId);
    this.onChange();
    return answer;
  }

  /** Someone at the laptop wants the phone gone. */
  disconnect(reason = "ended") {
    this.#attempt++;
    this.#end(reason);
  }

  /** Cuts a removed phone off at once. */
  remove(phoneId) {
    if (this.#current?.phoneId === phoneId) this.disconnect("removed");
  }

  /** Call when the served addresses change. A phone on a network that was turned off is cut off. */
  served(addresses) {
    const current = this.#current;
    if (current && !current.isOnTailscale && !addresses.includes(current.address)) this.disconnect("ended");
  }

  setLocked(isLocked) {
    this.#isLocked = isLocked;
    if (isLocked) this.#letGo();
    this.#sendStatus(this.#current);
  }

  #handle(session, event) {
    if (session !== this.#current) return;
    if (event.type === "state") return this.#changed(session, event.state);
    if (event.type === "open") {
      // First, because an old page should not start anything.
      this.#send(session, { t: "page", id: this.pageId });
      // Windows needs no permission for this.
      this.#send(session, { t: "control", allowed: true });
      this.#sendStatus(session);
      session.menu.reportDisplays();
      if (session.picture) this.#send(session, session.picture);
    } else if (event.type === "message") {
      const message = session.limit.allows() && readMessage(event.data);
      if (message) this.#read(session, message);
    } else if (event.type === "picture") {
      const { width, height, shape, display } = event;
      // The whole display, always. Zooming only makes it larger on the phone.
      session.picture = { t: "picture", width, height, x: 0, y: 0, w: 1, h: 1, shape, display, across: this.mouse.system?.display().width };
      this.#send(session, session.picture);
    } else if (event.type === "sample") {
      this.#startRate.remember(event.target);
      if (!session.isComparing && session.choice.update(event)) session.peer.apply(session.choice.settings);
    }
  }

  #read(session, message) {
    if (MOUSE.includes(message.t)) {
      if (!session.isConnected) return;
      this.mouse.handle(message);
      // The phone keeps the pointer in view.
      if (message.t === "by") this.#send(session, { t: "cursor", ...this.mouse.position });
    } else if (message.t === "key" || message.t === "edit") {
      if (session.isConnected) this.keyboard.handle(message);
    } else if (message.t === "menu") session.menu.report();
    else if (["activate", "display", "mac"].includes(message.t)) {
      if (session.isConnected && !this.#isLocked) this.#act(session, message);
    } else if (message.t === "ping") this.#send(session, { t: "pong" });
    else if (message.t === "mode" && message.mode !== session.choice.mode) {
      session.choice = new PictureChoice(message.mode);
      if (!session.isComparing) session.peer.apply(session.choice.settings);
    } else if (message.t === "tune") {
      session.isComparing = true;
      session.peer.apply({ size: message.size, fps: message.fps, mbps: message.mbps });
    } else if (message.t === "test" && !message.on) {
      session.isComparing = false;
      session.peer.apply(session.choice.settings);
    }
  }

  #act(session, message) {
    if (message.t === "activate") session.menu.activate(message.id);
    else if (message.t === "display") {
      if (message.id !== this.displays.id && this.displays.choose(message.id)) this.#showDisplay(session);
    } else if (message.do === "mission-control") {
      // Task View is what Windows has for it.
      this.keyboard.handle({ t: "key", key: "tab", mods: ["cmd"] });
    } else {
      this.#letGo();
      if (message.do === "lock") this.desktop.lock();
      else this.desktop.sleep();
    }
  }

  /** Call when a display comes or goes. */
  displaysChanged() {
    if (this.#current) this.#showDisplay(this.#current);
  }

  #showDisplay(session) {
    // A drag cannot go on from one display to another.
    this.mouse.release();
    session.peer.show();
    session.menu.reportDisplays();
  }

  #changed(session, state) {
    if (state === "connected") {
      clearTimeout(session.timer);
      if (!session.isConnected) {
        session.isConnected = true;
        this.onChange();
      }
    } else if (state === "disconnected") this.#startDeadline(session, DISCONNECT_LIMIT);
    else if (state === "failed" || state === "closed") this.#end("ended");
  }

  #startDeadline(session, limit) {
    clearTimeout(session.timer);
    session.timer = setTimeout(() => session === this.#current && this.#end("ended"), limit);
  }

  #end(reason) {
    const session = this.#current;
    if (!session) return;
    this.#current = null;
    clearTimeout(session.timer);
    session.menu.stop();
    this.#letGo();
    // The phone decides from this whether to come back by itself.
    session.peer.close(JSON.stringify({ v: 1, t: "bye", why: reason }));
    this.onChange();
  }

  /** Nothing may stay pressed, or be typed later, when the phone is gone. */
  #letGo() {
    this.mouse.release();
    this.keyboard.stop();
  }

  #sendStatus(session) {
    if (session) this.#send(session, { t: "status", locked: this.#isLocked, dark: false });
  }

  #send(session, message) {
    session.peer.send(JSON.stringify({ v: 1, ...message }));
  }
}
