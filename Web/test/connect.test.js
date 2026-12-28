import assert from "node:assert/strict";
import test from "node:test";
import { ask } from "../js/api.js";
import { canRetry, codeFromTyping, deviceName, messageFor, needsCode, pair, savedKey } from "../js/pairing.js";
import { requestAnswer, waitForGathering } from "../js/rtc.js";

const key = "k".repeat(43);

test("four typed digits are a code", () => {
  assert.equal(codeFromTyping("0429"), "0429");
  for (const text of ["", "042", "04291", "abcd"]) assert.equal(codeFromTyping(text), null);
  assert.ok(needsCode("no-key") && needsCode("wrong-code") && !needsCode("too-many") && !needsCode("unreachable"));
});

test("only problems that can pass offer another try", () => {
  for (const reason of ["wrong-key", "wrong-code", "no-key", "too-many", "foreign"]) {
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

test("secrets are sent in the body, never in the address", async () => {
  const calls = [];
  const fetcher = async (url, options) => {
    calls.push({ url, options });
    return new Response(JSON.stringify({ sdp: "answer" }));
  };
  const answer = await requestAnswer(key, "v=0", (path, body) => ask(path, body, fetcher));
  assert.equal(answer, "answer");
  assert.equal(calls[0].url, "/api/offer");
  assert.equal(calls[0].options.method, "POST");
  assert.deepEqual(JSON.parse(calls[0].options.body), { key, sdp: "v=0" });
});

test("errors carry the Mac's reason, or say it is unreachable", async () => {
  const refuse = async () => new Response(JSON.stringify({ error: "wrong-key" }), { status: 403 });
  await assert.rejects(ask("/x", {}, refuse), { code: "wrong-key" });
  await assert.rejects(ask("/x", {}, async () => new Response("oops", { status: 500 })), { code: "failed" });
  await assert.rejects(ask("/x", {}, async () => { throw new TypeError("offline"); }), { code: "unreachable" });
});

test("the code is exchanged for a key", async () => {
  const calls = [];
  const asker = async (...call) => (calls.push(call), { key });
  assert.equal(await pair("0429", "iPhone", asker), key);
  assert.deepEqual(calls, [["/api/pair", { code: "0429", name: "iPhone" }]]);
  await assert.rejects(pair("0429", "iPhone", async () => ({})), { code: "failed" });
});

test("the page works when Safari refuses storage", () => {
  globalThis.localStorage = { getItem() { throw new Error("no"); }, setItem() { throw new Error("no"); }, removeItem() { throw new Error("no"); } };
  savedKey.write(key);
  savedKey.remove();
  assert.equal(savedKey.read(), null);
  delete globalThis.localStorage;
});

test("devices get a recognizable name", () => {
  assert.equal(deviceName({ userAgent: "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0)", maxTouchPoints: 5 }), "iPhone");
  assert.equal(deviceName({ userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X)", maxTouchPoints: 5 }), "iPad");
  assert.equal(deviceName({ userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X)", maxTouchPoints: 0 }), "Browser");
});
