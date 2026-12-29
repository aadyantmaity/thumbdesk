import assert from "node:assert/strict";
import test from "node:test";
import { ask } from "../js/api.js";
import { canRetry, codeFromTyping, deviceName, messageFor, needsCode, pair, savedPhone } from "../js/pairing.js";
import { decode, encode, mac, proof, x25519 } from "../js/proof.js";
import { requestAnswer, waitForGathering } from "../js/rtc.js";

const host = "192.168.1.5:8765";
const phone = { id: "a", key: encode(new Uint8Array(32).fill(1)) };

test("four typed digits are a code", () => {
  assert.equal(codeFromTyping("0429"), "0429");
  assert.equal(codeFromTyping("١٢٣٤"), "1234");
  for (const text of ["", "042", "04291", "abcd"]) assert.equal(codeFromTyping(text), null);
  assert.ok(needsCode("no-key") && needsCode("wrong-code") && needsCode("too-many") && !needsCode("unreachable"));
});

test("only problems that can pass offer another try", () => {
  for (const reason of ["wrong-key", "removed", "wrong-code", "no-key", "foreign"]) {
    assert.equal(canRetry(reason), false);
  }
  assert.equal(canRetry("unreachable"), true);
  assert.match(messageFor("something new"), /Try again/);
  assert.match(messageFor("unreachable", "10.0.0.5"), /Wi-Fi/);
  assert.match(messageFor("unreachable", "100.70.1.2"), /Tailscale/);
});

test("waiting for addresses ends when they are complete or time is up", async () => {
  const pc = new EventTarget();
  pc.iceGatheringState = "gathering";
  const done = waitForGathering(pc, 10_000);
  pc.iceGatheringState = "complete";
  pc.dispatchEvent(new Event("icegatheringstatechange"));
  await done;
  pc.iceGatheringState = "gathering";
  await waitForGathering(pc, 5);
});

test("the key is never sent, and a wrong Mac's answer is not used", async () => {
  const calls = [];
  const answerWith = (key) => async (url, options) => {
    calls.push({ url, options });
    const { challenge } = JSON.parse(options.body);
    return new Response(JSON.stringify({ sdp: "answer", proof: proof(key, ["answer", challenge, "answer"]) }));
  };
  const request = (key) =>
    requestAnswer({ challenge: "c" }, phone, "v=0", (path, body) => ask(path, body, answerWith(key)), host);
  assert.equal(await request(decode(phone.key)), "answer");
  assert.equal(calls[0].url, "/api/offer");
  assert.equal(calls[0].options.method, "POST");
  assert.ok(!calls[0].options.body.includes(phone.key));
  await assert.rejects(request(new Uint8Array(32)), { code: "impostor" });
});

test("errors carry the Mac's reason, or say it is unreachable", async () => {
  const refuse = async () => new Response(JSON.stringify({ error: "wrong-key" }), { status: 403 });
  await assert.rejects(ask("/x", {}, refuse), { code: "wrong-key" });
  await assert.rejects(ask("/x", {}, async () => new Response("oops", { status: 500 })), { code: "failed" });
  await assert.rejects(ask("/x", {}, async () => { throw new TypeError("offline"); }), { code: "unreachable" });
});

test("the code is proven and gives this phone its key", async () => {
  const secret = new Uint8Array(32).fill(5), hello = { challenge: "c", key: encode(x25519(secret)) };
  const sent = [];
  let isReal = true;
  const asker = async (path, body) => {
    sent.push(JSON.stringify(body));
    if (path === "/api/hello") return hello;
    const link = mac(x25519(secret, decode(body.key)), ["pair", host, "c", hello.key, body.key]);
    assert.equal(body.proof, proof(link, ["code", "0429", "iPhone"]));
    return { id: "a", proof: isReal ? proof(link, ["added", "a"]) : "" };
  };
  const added = await pair("0429", "iPhone", asker, host);
  assert.equal(added.id, "a");
  assert.ok(sent.every((body) => !body.includes("0429") && !body.includes(added.key)));
  isReal = false;
  await assert.rejects(pair("0429", "iPhone", asker, host), { code: "impostor" });
});

test("this phone is remembered, and a key from an older version is thrown away", () => {
  const items = new Map([["thumbdesk.key", "k".repeat(43)]]);
  globalThis.localStorage = {
    getItem: (name) => items.get(name) ?? null, setItem: (name, value) => items.set(name, value), removeItem: (name) => items.delete(name),
  };
  assert.equal(savedPhone.read(), null);
  assert.equal(items.size, 0);
  savedPhone.write(phone);
  assert.deepEqual(savedPhone.read(), phone);
  for (const bad of ["{", "[]", '{"id":"a","key":"short"}', "null"]) {
    items.set("thumbdesk.phone", bad);
    assert.equal(savedPhone.read(), null);
  }
  delete globalThis.localStorage;
});

test("the page works when Safari refuses storage", () => {
  globalThis.localStorage = { getItem() { throw new Error("no"); }, setItem() { throw new Error("no"); }, removeItem() { throw new Error("no"); } };
  savedPhone.write(phone);
  savedPhone.remove();
  assert.equal(savedPhone.read(), null);
  delete globalThis.localStorage;
});

test("devices get a recognizable name", () => {
  assert.equal(deviceName({ userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0)", maxTouchPoints: 5 }), "iPhone");
  assert.equal(deviceName({ userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X)", maxTouchPoints: 5 }), "iPad");
  assert.equal(deviceName({ userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X)", maxTouchPoints: 0 }), "Browser");
});
