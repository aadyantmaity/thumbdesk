import assert from "node:assert/strict";
import test from "node:test";
import { ask } from "../js/api.js";
import { canRetry, codeFromHash, deviceName, messageFor, pair, savedKey } from "../js/pairing.js";
import { requestAnswer, waitForGathering } from "../js/rtc.js";

const code = "abcdefghijklmnopqrst_-";
const key = "k".repeat(43);

test("the code is read only from a complete link", () => {
  assert.equal(codeFromHash(`#c=${code}`), code);
  for (const hash of ["", "#", "#c=", "#c=short", `#c=${code}x`, `#k=${code}`]) {
    assert.equal(codeFromHash(hash), null);
  }
});

test("only problems that can pass offer another try", () => {
  for (const reason of ["wrong-key", "wrong-code", "no-key", "denied", "expired", "too-many"]) {
    assert.equal(canRetry(reason), false);
  }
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

function mac(...decisions) {
  const calls = [];
  const asker = async (path, body) => {
    calls.push([path, body]);
    if (path === "/api/pair") return { ticket: "t", number: "0042" };
    const next = decisions.shift();
    if (next instanceof Error) throw next;
    return next;
  };
  return { asker, calls };
}
const problem = (reason) => Object.assign(new Error(reason), { code: reason });

test("pairing shows the number, waits, and returns the key", async () => {
  const { asker, calls } = mac({ state: "waiting" }, problem("unreachable"), { state: "allowed", key });
  const numbers = [];
  assert.equal(await pair(code, "iPhone", { asker, wait: 1, onNumber: (n) => numbers.push(n) }), key);
  assert.deepEqual(numbers, ["0042"]);
  assert.deepEqual(calls[0], ["/api/pair", { code, name: "iPhone" }]);
  assert.deepEqual(calls.at(-1), ["/api/decision", { ticket: "t" }]);
});

test("pairing ends when denied, too late or cancelled", async () => {
  const options = { wait: 1, onNumber() {} };
  await assert.rejects(pair(code, "x", { ...options, ...mac({ state: "denied" }) }), { code: "denied" });
  await assert.rejects(pair(code, "x", { ...options, ...mac(problem("wrong-code")) }), { code: "expired" });
  await assert.rejects(pair(code, "x", { ...options, ...mac({ state: "waiting" }), signal: AbortSignal.abort() }), {
    code: "cancelled",
  });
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
