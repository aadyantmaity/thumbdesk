import assert from "node:assert/strict";
import test from "node:test";
import { canRetry, keyFromHash, messageFor } from "../js/pairing.js";
import { requestAnswer, waitForGathering } from "../js/rtc.js";

const key = "abcdefghijklmnopqrst_-";

test("the key is read only from a complete link", () => {
  assert.equal(keyFromHash(`#k=${key}`), key);
  for (const hash of ["", "#", "#k=", "#k=short", `#k=${key}x`, `#x=${key}`]) {
    assert.equal(keyFromHash(hash), null);
  }
});

test("only problems that can pass offer another try", () => {
  assert.equal(canRetry("wrong-key"), false);
  assert.equal(canRetry("no-key"), false);
  assert.equal(canRetry("unreachable"), true);
  assert.match(messageFor("something new"), /Try again/);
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

test("the key is sent in the body, never in the address", async () => {
  let call;
  const sdp = await requestAnswer(key, "v=0", async (url, options) => {
    call = { url, options };
    return new Response(JSON.stringify({ sdp: "answer" }));
  });
  assert.equal(sdp, "answer");
  assert.equal(call.url, "/api/offer");
  assert.deepEqual(JSON.parse(call.options.body), { key, sdp: "v=0" });
});

test("errors carry the Mac's reason, or say it is unreachable", async () => {
  const refuse = async () => new Response(JSON.stringify({ error: "wrong-key" }), { status: 403 });
  await assert.rejects(requestAnswer(key, "v=0", refuse), { code: "wrong-key" });
  const broken = async () => new Response("oops", { status: 500 });
  await assert.rejects(requestAnswer(key, "v=0", broken), { code: "failed" });
  const offline = async () => { throw new TypeError("offline"); };
  await assert.rejects(requestAnswer(key, "v=0", offline), { code: "unreachable" });
});
