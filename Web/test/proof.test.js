import assert from "node:assert/strict";
import { createHash, createHmac, createPublicKey, diffieHellman, generateKeyPairSync, randomBytes } from "node:crypto";
import test from "node:test";
import { decode, encode, hmac, mac, pairing, proof, sha256, signedOffer, x25519 } from "../js/proof.js";

const hex = (bytes) => Buffer.from(bytes).toString("hex");
const host = "192.168.1.5:8765";

test("hashes are the same as Node's, at every length around a block", () => {
  for (let length = 0; length < 200; length++) {
    const bytes = randomBytes(length), key = randomBytes(32);
    assert.equal(hex(sha256(bytes)), createHash("sha256").update(bytes).digest("hex"));
    assert.equal(hex(hmac(key, bytes)), createHmac("sha256", key).update(bytes).digest("hex"));
  }
});

test("x25519 gives the results in RFC 7748", () => {
  const run = (k, u) => hex(x25519(Buffer.from(k, "hex"), Buffer.from(u, "hex")));
  assert.equal(
    run("a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4", "e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c"),
    "c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552",
  );
  assert.equal(
    run("4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4169e7918ba0d", "e5210f12786811d3f4b7959d0538ae2c31dbe7106fc03c3efc4cd549c715a493"),
    "95cbde9476e8907d7aade45cb4b873f88b595a68799fa152e6f8f7647aac7957",
  );
});

test("x25519 agrees with Node for random keys", () => {
  for (let i = 0; i < 20; i++) {
    const { publicKey, privateKey } = generateKeyPairSync("x25519");
    const theirs = publicKey.export({ format: "jwk" }).x, secret = randomBytes(32);
    const mine = createPublicKey({ key: { kty: "OKP", crv: "X25519", x: encode(x25519(secret)) }, format: "jwk" });
    assert.equal(hex(x25519(secret, decode(theirs))), hex(diffieHellman({ privateKey, publicKey: mine })));
  }
});

test("the Mac gets the same results", () => {
  // The same as in HandshakeTests.swift.
  assert.equal(proof(new Uint8Array(32).fill(1), ["offer", "é\r\n", ""]), "PERhh-5TmkZvIIgE_JkZ8GblN8zliAw5Zs422zwIV38");
  assert.notEqual(proof(new Uint8Array(32), ["ab", "c"]), proof(new Uint8Array(32), ["a", "bc"]));
});

test("adding a phone sends neither the code nor the key", () => {
  const secret = randomBytes(32), hello = { challenge: "c", key: encode(x25519(secret)) };
  const { request, finish } = pairing(hello, { code: "0429", name: "iPhone", host });
  const link = mac(x25519(secret, decode(request.key)), ["pair", host, "c", hello.key, request.key]);
  assert.equal(request.proof, proof(link, ["code", "0429", "iPhone"]));
  const phone = finish({ id: "a", proof: proof(link, ["added", "a"]) });
  assert.deepEqual(phone, { id: "a", key: encode(mac(link, ["key"])) });
  assert.deepEqual(Object.keys(request).sort(), ["challenge", "key", "name", "proof"]);
  assert.ok(!JSON.stringify(request).includes(phone.key));
  assert.equal(finish({ id: "b", proof: proof(link, ["added", "a"]) }), null);
});

test("an offer does not contain the key, and only the real Mac can answer it", () => {
  const phone = { id: "a", key: encode(randomBytes(32)) };
  const { request, isAnswer } = signedOffer({ challenge: "c" }, { phone, host, sdp: "v=0" });
  assert.ok(!JSON.stringify(request).includes(phone.key));
  const answer = { sdp: "answer", proof: proof(decode(phone.key), ["answer", "c", "answer"]) };
  assert.ok(isAnswer(answer));
  assert.ok(!isAnswer({ ...answer, sdp: "other" }) && !isAnswer({ sdp: "answer" }));
});
