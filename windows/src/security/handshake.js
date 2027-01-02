// Checks the proofs that `Web/js/proof.js` makes, like `Handshake.swift`. Nothing on the way helps a
// listener: the code and the phone's key are never sent, only proofs that work once.
//
// Someone who can change the page on its way to the phone can still get in. Only an encrypted way,
// like Tailscale, prevents that.
import { createPrivateKey, createPublicKey, diffieHellman } from "node:crypto";
import { RequestError } from "../server/request-handler.js";
import { isSame, mac, proof, random } from "./secret.js";

/** How long a challenge can be used, in milliseconds. */
export const LIFE = 30000;

/** What goes in front of 32 bytes to make them an X25519 key that Node can read. */
const PKCS8 = Buffer.from("302e020100300506032b656e04220420", "hex");

const publicText = (privateKey) => createPublicKey(privateKey).export({ format: "jwk" }).x;

export class Handshake {
  /** Challenges are signed instead of remembered, so asking for many uses no memory. */
  #secret = Buffer.from(random(32), "base64url");
  /**
   * When the challenge was made that each phone last got in with. Only newer ones count, so a copied
   * request is worth nothing, and one that arrives late does not replace a newer connection.
   */
  #newest = new Map();

  /** `clock` is in milliseconds, and setting the date must not change it. */
  constructor(clock = () => performance.now()) {
    this.clock = clock;
  }

  hello() {
    const body = `${Math.floor(this.clock())}.${random(16)}`;
    const challenge = `${body}.${proof(this.#secret, ["challenge", body])}`;
    return { challenge, key: publicText(this.#laptopKey(challenge)) };
  }

  /** Returns when the challenge was made, in milliseconds. */
  #check(challenge) {
    const [made, noise, signature, ...rest] = challenge.split(".");
    const isOwn = signature !== undefined && !rest.length &&
      isSame(proof(this.#secret, ["challenge", `${made}.${noise}`]), signature);
    if (!isOwn || !(Math.abs(this.clock() - Number(made)) < LIFE)) throw new RequestError("stale");
    return Number(made);
  }

  /** Every challenge has its own key pair. It can be made again from the challenge. */
  #laptopKey(challenge) {
    const seed = mac(this.#secret, ["mac key", challenge]);
    return createPrivateKey({ key: Buffer.concat([PKCS8, seed]), format: "der", type: "pkcs8" });
  }

  /** The secret that the phone and the laptop have in common while a phone is added. */
  pairing(request, host) {
    this.#check(request.challenge);
    const mine = this.#laptopKey(request.challenge);
    let shared;
    try {
      if (!/^[A-Za-z0-9_-]{43}$/.test(request.key)) throw new Error();
      const theirs = createPublicKey({ key: { kty: "OKP", crv: "X25519", x: request.key }, format: "jwk" });
      shared = diffieHellman({ privateKey: mine, publicKey: theirs });
      // A weak key would give a secret that everyone knows.
      if (shared.every((byte) => byte === 0)) throw new Error();
    } catch {
      throw new RequestError("malformed");
    }
    const link = mac(shared, ["pair", host, request.challenge, publicText(mine), request.key]);
    return {
      isRight: (code) => isSame(proof(link, ["code", code, request.name]), request.proof),
      /** What the phone proves itself with from now on. */
      phoneKey: mac(link, ["key"]),
      answer: (id) => ({ id, proof: proof(link, ["added", id]) }),
    };
  }

  /** Lets each challenge in only once. `key` is undefined for a phone that is not known. */
  accept(request, key, host) {
    const made = this.#check(request.challenge);
    const right = proof(key ?? Buffer.alloc(32), ["offer", host, request.challenge, request.id, request.sdp]);
    if (!isSame(right, request.proof) || !key) throw new RequestError("wrong-key");
    if (!(made > (this.#newest.get(request.id) ?? -1))) throw new RequestError("stale");
    this.#newest.set(request.id, made);
  }
}

/** Shows the phone that this is the laptop it was added to. */
export const answerOffer = (sdp, request, key) => ({ sdp, proof: proof(key, ["answer", request.challenge, sdp]) });
