// The cases of `MessageTests.swift` and `PictureChoiceTests.swift`, and the changes to the SDP.
import assert from "node:assert/strict";
import test from "node:test";
import { RateLimit, readMessage } from "../src/stream/messages.js";
import { PictureChoice, StartRate } from "../src/stream/picture-choice.js";
import { onlyAddress, onlyH264 } from "../src/stream/sdp.js";

const message = (fields) => readMessage(JSON.stringify({ v: 1, ...fields }));

test("every message the page sends is read", () => {
  const good = [
    { t: "flash", n: 3 }, { t: "test", on: true }, { t: "tune", size: 1280, fps: 30, mbps: 4 },
    { t: "view", x: 0.25, y: 0, w: 0.5, h: 1 }, { t: "mode", mode: "sharp" }, { t: "to", x: 0, y: 1 },
    { t: "by", x: -1, y: 1 }, { t: "scroll", x: 2000, y: -0.1 }, { t: "click", b: "left", n: 2 },
    { t: "click", b: "right", n: 1, x: 0.5, y: 0.5, mods: ["cmd", "shift"] }, { t: "press" }, { t: "release" },
    { t: "ping" }, { t: "alive" }, { t: "key", key: "c", mods: ["ctrl"] }, { t: "key", key: "left", mods: [] },
    { t: "key", key: "é", mods: [] }, { t: "edit", delete: 2, s: "hi 👨‍👩‍👧\n\t" }, { t: "typing", on: false },
    { t: "menu" }, { t: "volume", level: 0.5 }, { t: "activate", id: 42 }, { t: "display", id: 4000000000 },
    { t: "mac", do: "lock" },
    { t: "result", label: "1280 30fps 4Mbps low buffer", middle: 80.5, worst: 120, missed: 0, fps: 29.9, mbps: 3.2, rtt: 6, uneven: 9.5, dropped: 1 },
  ];
  for (const fields of good) assert.ok(message(fields), JSON.stringify(fields));
});

test("everything else is refused", () => {
  for (const text of ["", "[]", "nonsense", "null", '{"t":"ping"}', '{"v":2,"t":"ping"}', '{"v":1}', 5]) {
    assert.equal(readMessage(text), null, String(text));
  }
  const bad = [
    { t: "nothing" }, { t: "constructor" }, { t: "mode", mode: "best" }, { t: "mode" }, { t: "click" },
    { t: "flash", n: "1" }, { t: "flash", n: -1 }, { t: "test", on: 1 }, { t: "tune", size: 99999, fps: 60, mbps: 8 },
    { t: "tune", size: 1920, fps: 0, mbps: 8 }, { t: "tune", size: 1920, fps: 60, mbps: 900 },
    { t: "view", x: 0.6, y: 0, w: 0.5, h: 1 }, { t: "view", x: -0.1, y: 0, w: 0.5, h: 1 },
    { t: "view", x: 0, y: 0, w: 0, h: 1 }, { t: "to" }, { t: "to", x: 0.5 }, { t: "by", x: 2, y: 0 },
    { t: "click", b: "middle", n: 1 }, { t: "click", b: "left", n: 4 }, { t: "click", b: "left", n: 1, mods: ["fn"] },
    { t: "press", y: 0.5 }, { t: "key", key: "ab", mods: [] }, { t: "key", key: "\u0007", mods: [] },
    { t: "key", key: "a" }, { t: "edit", delete: 1001, s: "" }, { t: "edit", delete: 0, s: "a\u001bb" },
    { t: "volume", level: 1.5 }, { t: "activate", id: 1.5 }, { t: "display", id: -1 }, { t: "mac", do: "format" },
    { t: "result", label: "a\nb", middle: 1, worst: 1, missed: 0, fps: 1, mbps: 1, rtt: 1, uneven: 1, dropped: 0 },
    { t: "flash", n: 1, x: "a".repeat(1100) },
  ];
  for (const fields of bad) assert.equal(message(fields), null, JSON.stringify(fields).slice(0, 60));
});

test("too many messages are dropped", () => {
  let now = 0;
  const limit = new RateLimit(3, () => now);
  assert.deepEqual([1, 2, 3, 4, 5].map(() => limit.allows()), [true, true, true, false, false]);
  now = 1000;
  assert.ok(limit.allows());
});

function run(choice, target, seconds, { coarseness = 48, isMoving = true } = {}) {
  const rate = isMoving ? 30 : 1;
  for (let i = 0; i < seconds; i++) choice.update({ target, coarseness, offered: rate, sent: rate });
}
const shape = (choice) => [choice.settings.size, choice.settings.fps];

test("auto sends fewer pictures before smaller ones", () => {
  for (const [target, expected] of [[12, [1920, 60]], [2, [1920, 30]], [0.8, [1280, 30]], [0.3, [960, 30]]]) {
    const choice = new PictureChoice();
    run(choice, target, 3);
    assert.deepEqual(shape(choice), expected, `${target} Mbps`);
  }
});

test("sharp keeps the size and smooth keeps the movement", () => {
  for (const target of [4, 2, 1, 0.4, 0.1]) {
    const sharp = new PictureChoice("sharp");
    const smooth = new PictureChoice("smooth");
    run(sharp, target, 10);
    run(smooth, target, 10);
    assert.ok(sharp.settings.size === 1920 && smooth.settings.fps >= 30);
  }
});

test("a still or good picture is left alone", () => {
  const choice = new PictureChoice();
  run(choice, 0.5, 60, { isMoving: false });
  run(choice, 1, 60, { coarseness: 25 });
  assert.deepEqual(shape(choice), [1920, 60]);
  assert.equal(choice.update({ target: 0.1, coarseness: 51, offered: 30, sent: 30 }), false, "one bad second");
});

test("it comes back but does not flicker", () => {
  let choice = new PictureChoice();
  run(choice, 0.3, 3);
  run(choice, 12, 40, { coarseness: 25 });
  assert.deepEqual(shape(choice), [1920, 60]);
  // A connection that looks good only until it is used.
  choice = new PictureChoice();
  let changes = 0;
  for (let i = 0; i < 120; i++) {
    const target = choice.settings.fps === 60 ? 3 : 5;
    if (choice.update({ target, coarseness: 48, offered: 60, sent: 60 })) changes++;
  }
  assert.ok(changes <= 11, `${changes} changes in two minutes`);
});

test("the start is gentle and remembers", () => {
  let now = 0;
  const rate = new StartRate(() => now);
  assert.equal(rate.mbps(), 2.5);
  rate.remember(12);
  assert.equal(rate.mbps(), 2.5);
  rate.remember(1);
  assert.equal(rate.mbps(), 0.8);
  rate.remember(0.1);
  assert.equal(rate.mbps(), 0.6);
  now = 601000;
  assert.equal(rate.mbps(), 2.5);
});

const OFFER = [
  "v=0", "m=video 9 UDP/TLS/RTP/SAVPF 96 97 102 103", "a=rtpmap:96 VP8/90000", "a=rtcp-fb:96 nack",
  "a=rtpmap:97 rtx/90000", "a=fmtp:97 apt=96", "a=rtpmap:102 H264/90000",
  "a=fmtp:102 packetization-mode=1;profile-level-id=42e01f", "a=rtpmap:103 rtx/90000", "a=fmtp:103 apt=102",
  "m=application 9 UDP/DTLS/SCTP webrtc-datachannel", "a=sctp-port:5000", "",
].join("\r\n");

test("only H.264 and its resending are left, at a level for a whole screen", () => {
  const filtered = onlyH264(OFFER, { startKbps: 2500 });
  assert.match(filtered, /^m=video 9 UDP\/TLS\/RTP\/SAVPF 102 103\r$/m);
  assert.doesNotMatch(filtered, /VP8|apt=96|:96 |:97 /);
  assert.match(filtered, /profile-level-id=42e034;x-google-start-bitrate=2500\r\n/);
  assert.match(filtered, /a=sctp-port:5000/);
  const without = OFFER.replace("H264", "AV1");
  assert.equal(onlyH264(without), without, "nothing to choose from is left alone");
});

test("the answer names only the address the phone came in on", () => {
  const candidate = (ip) => `a=candidate:1 1 udp 2113937151 ${ip} 5000 typ host`;
  const answer = ["v=0", candidate("192.168.56.1"), candidate("100.64.0.1"), candidate("fd7a::1"), "a=end", ""].join("\r\n");
  assert.equal(onlyAddress(answer, "100.64.0.1"), ["v=0", candidate("100.64.0.1"), "a=end", ""].join("\r\n"));
});
