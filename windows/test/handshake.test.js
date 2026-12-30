// The cases of `HandshakeTests.swift`, with the phone's own code from `Web/js/proof.js`.
import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import test from "node:test";
import { encode, pairing, proof as phoneProof, signedOffer } from "../../Web/js/proof.js";
import { answerOffer, Handshake } from "../src/security/handshake.js";
import { proof } from "../src/security/secret.js";

const HOST = "192.168.1.5:8765";

function make() {
  let now = 5_000_000;
  const clock = () => now;
  return { handshake: new Handshake(clock), pass: (ms) => (now += ms) };
}

const phone = { id: "a", key: encode(new Uint8Array(32).fill(1)) };
const key = Buffer.alloc(32, 1);
const sign = (hello, { sdp = "v=0", host = HOST, as = phone } = {}) =>
  signedOffer(hello, { phone: as, host, sdp }).request;
const code = (error) => ({ code: error });

test("the laptop and the page get the same results", () => {
  // The same value as in HandshakeTests.swift and proof.test.js.
  assert.equal(proof(key, ["offer", "é\r\n", ""]), "PERhh-5TmkZvIIgE_JkZ8GblN8zliAw5Zs422zwIV38");
  assert.equal(proof(key, ["ab", "é"]), phoneProof(key, ["ab", "é"]));
});

test("the code is proven but never sent, and both get the same key", () => {
  const { handshake } = make();
  const { request, finish } = pairing(handshake.hello(), { code: "0429", name: "iPhone", host: HOST });
  const link = handshake.pairing(request, HOST);
  assert.ok(link.isRight("0429") && !link.isRight("0428") && !link.isRight(""));
  assert.ok(!handshake.pairing(request, "192.168.1.6:8765").isRight("0429"));
  assert.ok(!handshake.pairing({ ...request, name: "Other" }, HOST).isRight("0429"));
  const kept = finish(link.answer("some-id"));
  assert.deepEqual(kept, { id: "some-id", key: link.phoneKey.toString("base64url") });
});

test("a copied offer is worth nothing", () => {
  const { handshake, pass } = make();
  const offer = sign(handshake.hello());
  handshake.accept(offer, key, HOST);
  assert.throws(() => handshake.accept(offer, key, HOST), code("stale"));
  pass(60000);
  assert.throws(() => handshake.accept(offer, key, HOST), code("stale"));
  assert.throws(() => make().handshake.accept(offer, key, HOST), code("stale"), "also after a restart");
});

test("a changed offer is refused, and does not use up the challenge", () => {
  const { handshake } = make();
  const offer = sign(handshake.hello());
  const wrong = [
    [{ ...offer, sdp: "v=0\r\na=fingerprint:theirs" }, key, HOST],
    [offer, key, "10.0.0.1:8765"],
    [offer, Buffer.alloc(32), HOST],
  ];
  for (const [request, with_, host] of wrong) {
    assert.throws(() => handshake.accept(request, with_, host), code("wrong-key"));
  }
  handshake.accept(offer, key, HOST);
});

test("an unknown phone is refused whatever it proves", () => {
  const { handshake } = make();
  const nobody = { id: "x", key: encode(new Uint8Array(32)) };
  const offer = sign(handshake.hello(), { as: nobody });
  assert.throws(() => handshake.accept(offer, undefined, HOST), code("wrong-key"));
});

test("made up and old challenges are refused", () => {
  const { handshake, pass } = make();
  const real = handshake.hello().challenge;
  for (const bad of ["", "..", "1.2.3", `${real}x`, `${real}.x`, `1${real}`]) {
    assert.throws(() => handshake.accept(sign({ challenge: bad }), key, HOST), code("stale"), bad);
  }
  pass(31000);
  assert.throws(() => handshake.accept(sign({ challenge: real }), key, HOST), code("stale"));
});

test("weak and broken keys are refused", () => {
  const { handshake } = make();
  const { challenge } = handshake.hello();
  const one = new Uint8Array(32);
  one[0] = 1;
  for (const bad of ["", "x", encode(new Uint8Array(32)), encode(one), encode(randomBytes(31)), "!".repeat(43)]) {
    const request = { challenge, key: bad, name: "a", proof: "" };
    assert.throws(() => handshake.pairing(request, HOST), code("malformed"), bad);
  }
});

test("only the real laptop can answer an offer", () => {
  const { handshake } = make();
  const { request, isAnswer } = signedOffer(handshake.hello(), { phone, host: HOST, sdp: "v=0" });
  assert.ok(isAnswer(answerOffer("answer", request, key)));
  assert.ok(!isAnswer(answerOffer("answer", request, Buffer.alloc(32, 2))));
});
