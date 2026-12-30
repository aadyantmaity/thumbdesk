// The cases of `PhoneHostTests.swift` that are about connections, with a pretend connection.
import assert from "node:assert/strict";
import test from "node:test";
import { CONNECT_LIMIT, DISCONNECT_LIMIT, Sessions } from "../src/stream/sessions.js";

function make({ isSlow = false } = {}) {
  const peers = [];
  const known = new Set(["phone", "other"]);
  const sessions = new Sessions({
    phones: { keyOf: (id) => (known.has(id) ? Buffer.alloc(32) : undefined), markUsed() {} },
    openPeer({ onEvent }) {
      const peer = {
        sent: [], applied: [], goodbye: undefined, isClosed: false,
        emit: onEvent,
        answer: () => (isSlow ? new Promise((resolve) => (peer.finish = () => resolve("sdp"))) : Promise.resolve("sdp")),
        send: (text) => peer.sent.push(JSON.parse(text)),
        apply: (settings) => peer.applied.push(settings),
        close(goodbye) {
          peer.isClosed = true;
          peer.goodbye = goodbye && JSON.parse(goodbye).why;
        },
      };
      peers.push(peer);
      return peer;
    },
  });
  const join = (phoneId = "phone", { address = "100.64.0.1", isOnTailscale = true } = {}) =>
    sessions.connect({ phoneId, sdp: "v=0", address, sender: "100.64.0.2", isOnTailscale });
  return { sessions, peers, known, join };
}

const say = (peer, fields) => peer.emit({ type: "message", data: JSON.stringify({ v: 1, ...fields }) });

test("the phone is told what it needs when the channel opens, and gets an answer to its ping", async () => {
  const { sessions, peers, join } = make();
  assert.equal(await join(), "sdp");
  assert.equal(sessions.connectedPhoneId, null, "not before the connection is there");
  const [peer] = peers;
  peer.emit({ type: "state", state: "connected" });
  assert.equal(sessions.connectedPhoneId, "phone");
  peer.emit({ type: "picture", width: 1920, height: 1200, shape: 1.6, display: 7 });
  peer.emit({ type: "open" });
  say(peer, { t: "ping" });
  assert.deepEqual(peer.sent.map((one) => one.t), ["picture", "control", "status", "picture", "pong"]);
  assert.deepEqual(peer.sent[1], { v: 1, t: "control", allowed: false });
  assert.deepEqual(peer.sent[0], { v: 1, t: "picture", width: 1920, height: 1200, x: 0, y: 0, w: 1, h: 1, shape: 1.6, display: 7 });
  sessions.setLocked(true);
  assert.deepEqual(peer.sent.at(-1), { v: 1, t: "status", locked: true, dark: false });
  sessions.disconnect();
});

test("bad messages do nothing, and the picture follows what the phone chose", async () => {
  const { sessions, peers, join } = make();
  await join();
  const [peer] = peers;
  say(peer, { t: "tune", size: 5, fps: 1, mbps: 1 });
  peer.emit({ type: "message", data: "nonsense" });
  assert.equal(peer.sent.length, 0);
  say(peer, { t: "mode", mode: "sharp" });
  for (let i = 0; i < 3; i++) peer.emit({ type: "sample", target: 1, coarseness: 48, offered: 30, sent: 30 });
  assert.deepEqual(peer.applied.at(-1), { size: 1920, fps: 15, mbps: 12 });
  for (let i = 0; i < 400; i++) say(peer, { t: "ping" });
  assert.ok(peer.sent.length <= 300, `${peer.sent.length} were answered`);
  sessions.disconnect();
});

test("a second phone replaces the first, and only when it can be answered", async () => {
  const { sessions, peers, join } = make();
  await join("phone");
  await join("other");
  assert.equal(peers[0].goodbye, "replaced");
  assert.equal(peers[1].isClosed, false);
  // What the old one still says is not heard.
  peers[0].emit({ type: "state", state: "failed" });
  peers[1].emit({ type: "state", state: "connected" });
  assert.equal(sessions.connectedPhoneId, "other");
  sessions.disconnect();
  assert.equal(peers[1].goodbye, "ended");
});

test("disconnecting or removing also stops a phone that is still connecting", async () => {
  for (const [stop, error] of [
    [(rig) => rig.sessions.disconnect(), "failed"],
    [(rig) => rig.known.delete("phone"), "wrong-key"],
  ]) {
    const rig = make({ isSlow: true });
    const joining = rig.join();
    stop(rig);
    rig.peers[0].finish();
    await assert.rejects(joining, { code: error });
    assert.equal(rig.peers[0].isClosed, true);
    assert.equal(rig.sessions.connectedPhoneId, null);
  }
});

test("removing a phone, sleeping and turning Wi-Fi off say why", async () => {
  const { sessions, peers, join } = make();
  await join();
  sessions.remove("other");
  assert.equal(peers[0].isClosed, false);
  sessions.remove("phone");
  assert.equal(peers[0].goodbye, "removed");
  await join();
  sessions.disconnect("asleep");
  assert.equal(peers[1].goodbye, "asleep");
  await join();
  sessions.served([]);
  assert.equal(peers[2].isClosed, false, "Tailscale can come and go");
  await join("phone", { address: "192.168.1.5", isOnTailscale: false });
  sessions.served(["192.168.1.5", "100.64.0.1"]);
  assert.equal(peers[3].isClosed, false);
  sessions.served(["100.64.0.1"]);
  assert.equal(peers[3].goodbye, "ended");
});

test("a connection that never comes, or stays gone, is given up", async (t) => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const { sessions, peers, join } = make();
  await join();
  t.mock.timers.tick(CONNECT_LIMIT);
  assert.equal(peers[0].isClosed, true);
  await join();
  peers[1].emit({ type: "state", state: "connected" });
  peers[1].emit({ type: "state", state: "disconnected" });
  t.mock.timers.tick(DISCONNECT_LIMIT - 1);
  peers[1].emit({ type: "state", state: "connected" });
  t.mock.timers.tick(DISCONNECT_LIMIT);
  assert.equal(sessions.connectedPhoneId, "phone", "a short break is forgiven");
  peers[1].emit({ type: "state", state: "disconnected" });
  t.mock.timers.tick(DISCONNECT_LIMIT);
  assert.equal(sessions.connectedPhoneId, null);
});
