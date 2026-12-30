// The phone's own code from `Web/` pairs with the laptop's server, over real HTTP.
import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
import test from "node:test";
import { ask } from "../../Web/js/api.js";
import { pair } from "../../Web/js/pairing.js";
import { askHello, requestAnswer } from "../../Web/js/rtc.js";
import { ALLOWED, FailureLimit } from "../src/security/failure-limit.js";
import { Handshake } from "../src/security/handshake.js";
import { createHost } from "../src/security/host.js";
import { MAX_WRONG_TRIES, PairingDesk } from "../src/security/pairing-desk.js";
import { PhoneList } from "../src/security/phone-list.js";
import { startServer } from "../src/server/http-server.js";
import { createHandler } from "../src/server/request-handler.js";
import { readWebPage } from "../src/server/web-page.js";

const page = readWebPage(fileURLToPath(new URL("../../Web", import.meta.url)));
const SDP = "v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n";
const code = (error) => ({ code: error });

async function serve(t) {
  let saved = null;
  const phones = new PhoneList({ store: { load: () => saved, save: (text) => (saved = text) } });
  const desk = new PairingDesk();
  const served = { isOn: true };
  // Stands in for the screen. The app test uses the real one.
  const connect = async () => "v=0 answer";
  const api = createHost({ handshake: new Handshake(), desk, phones, isServed: () => served.isOn, connect });
  const limit = new FailureLimit();
  let handle;
  const server = await startServer({ address: "127.0.0.1", port: 0, handle: (request) => handle(request) });
  t.after(() => server.stop());
  const host = `127.0.0.1:${server.port}`;
  handle = createHandler({ page, host, api, limit });
  // What Safari adds by itself.
  const fetcher = (path, options) =>
    fetch(`http://${host}${path}`, { ...options, headers: { ...options.headers, Origin: `http://${host}` } });
  const asker = (path, body) => ask(path, body, fetcher);
  return { host, asker, desk, phones, served };
}

/** A code that is surely not the one shown. */
const other = (shown) => (shown === "0000" ? "0001" : "0000");

const connect = async ({ asker, host }, phone, sdp = SDP) =>
  requestAnswer(await askHello(asker), phone, sdp, asker, host);

test("a wrong code is refused, the right one adds the phone, and its key is accepted", async (t) => {
  const laptop = await serve(t);
  const { desk, phones, asker, host } = laptop;
  desk.open();
  await assert.rejects(pair(other(desk.code), "iPhone", asker, host), code("wrong-code"));
  assert.equal(phones.phones.length, 0);
  const phone = await pair(desk.code, "iPhone", asker, host);
  assert.equal(phones.phones[0].id, phone.id);
  assert.equal(desk.stage, "added");
  // The phone's own check of the answer passes.
  assert.equal(await connect(laptop, phone), "v=0 answer");
  await assert.rejects(connect(laptop, { ...phone, key: "A".repeat(43) }), code("wrong-key"));
  phones.remove(phone.id);
  await assert.rejects(connect(laptop, phone), code("wrong-key"));
});

test("too many wrong keys make an address wait, also for the right one", async (t) => {
  const laptop = await serve(t);
  laptop.desk.open();
  const phone = await pair(laptop.desk.code, "iPhone", laptop.asker, laptop.host);
  for (let i = 0; i < ALLOWED; i++) {
    await assert.rejects(connect(laptop, { ...phone, key: "A".repeat(43) }), code("wrong-key"));
  }
  await assert.rejects(connect(laptop, phone), code("too-many"));
  await assert.rejects(laptop.asker("/api/hello", {}), code("too-many"));
});

test("guesses sent at once do not get past the limit", async (t) => {
  const { desk, asker, host } = await serve(t);
  desk.open();
  const results = await Promise.allSettled(
    Array.from({ length: 12 }, () => pair(other(desk.code), "x", asker, host)),
  );
  const tried = results.filter((one) => one.reason?.code === "wrong-code");
  assert.ok(tried.length <= ALLOWED, `${tried.length} guesses got through`);
  assert.ok(ALLOWED * 2 <= MAX_WRONG_TRIES);
  assert.equal(desk.stage, "showing", "one device can not block the owner");
});

test("an address that was turned off gets nothing", async (t) => {
  const { desk, asker, host, served, phones } = await serve(t);
  desk.open();
  served.isOn = false;
  await assert.rejects(pair(desk.code, "iPhone", asker, host), code("failed"));
  assert.equal(phones.phones.length, 0);
});

test("malformed requests are refused", async (t) => {
  const { asker } = await serve(t);
  const offer = { challenge: "c", id: "i", sdp: SDP, proof: "p" };
  const bad = [
    ["/api/pair", {}],
    ["/api/pair", { challenge: "c", key: 1, name: "n", proof: "p" }],
    ["/api/pair", null],
    ["/api/offer", { ...offer, sdp: "" }],
    ["/api/offer", { ...offer, sdp: "hello" }],
    ["/api/offer", { ...offer, sdp: "v=0\r\nm=audio 9 X 0\r\n" }],
    ["/api/other", offer],
  ];
  for (const [path, body] of bad) await assert.rejects(asker(path, body), code("malformed"), path);
});
