import { ask, ConnectionError } from "./api.js";

const GATHERING_LIMIT = 2000;
const CONNECT_LIMIT = 8000;
// While Wi-Fi wakes up, a request can hang although the next one would work.
const ANSWER_LIMIT = 5000;
// Wi-Fi can drop out for a moment, so wait before giving up.
const DISCONNECT_LIMIT = 6000;

/** Resolves when all addresses are known, or after the limit with the ones found so far. */
export function waitForGathering(pc, limit = GATHERING_LIMIT) {
  if (pc.iceGatheringState === "complete") return Promise.resolve();
  return new Promise((resolve) => {
    const finish = () => {
      clearTimeout(timer);
      pc.removeEventListener("icegatheringstatechange", check);
      resolve();
    };
    const check = () => pc.iceGatheringState === "complete" && finish();
    const timer = setTimeout(finish, limit);
    pc.addEventListener("icegatheringstatechange", check);
  });
}

const askQuickly = (path, body) => ask(path, body, fetch, ANSWER_LIMIT);

export async function requestAnswer(key, sdp, asker = askQuickly) {
  const answer = await asker("/api/offer", { key, sdp });
  if (typeof answer.sdp !== "string") throw new ConnectionError("failed");
  return answer.sdp;
}

/** What the page calls the reasons in the Mac's goodbye. */
const GOODBYES = { asleep: "asleep", replaced: "replaced", removed: "wrong-key", permission: "permission" };

/** Connects and gives the video to `onStream`. `onEnd` gets a code if it fails now or later. */
export function connect({ key, onStream, onOpen, onMessage, onEnd }) {
  const pc = new RTCPeerConnection({ iceServers: [] });
  const control = pc.createDataChannel("control");
  let isOver = false;
  let wasConnected = false;
  let timer;

  const close = () => {
    isOver = true;
    clearTimeout(timer);
    pc.close();
  };
  const end = (code) => {
    if (isOver) return;
    close();
    onEnd(code);
  };

  control.addEventListener("message", (event) => {
    // Browsers still deliver what arrived before the end.
    if (isOver) return;
    try {
      const message = JSON.parse(event.data);
      if (message.v !== 1) return;
      if (message.t === "bye") end(GOODBYES[message.why] ?? "ended");
      else onMessage(message);
    } catch {
      // Not for us.
    }
  });
  control.addEventListener("open", () => isOver || onOpen());
  const send = (message) => {
    if (control.readyState !== "open") return false;
    control.send(JSON.stringify({ v: 1, ...message }));
    return true;
  };

  pc.addEventListener("track", (event) => onStream(event.streams[0] ?? new MediaStream([event.track])));
  pc.addEventListener("connectionstatechange", () => {
    if (pc.connectionState === "connected") {
      wasConnected = true;
      clearTimeout(timer);
    }
    if (pc.connectionState === "disconnected") {
      clearTimeout(timer);
      timer = setTimeout(() => end("lost"), DISCONNECT_LIMIT);
    }
    if (pc.connectionState === "failed") end(wasConnected ? "lost" : "unreachable");
    if (pc.connectionState === "closed") end("lost");
  });

  (async () => {
    pc.addTransceiver("video", { direction: "recvonly" });
    await pc.setLocalDescription(await pc.createOffer());
    await waitForGathering(pc);
    const sdp = await requestAnswer(key, pc.localDescription.sdp);
    if (isOver) return;
    timer = setTimeout(() => end("unreachable"), CONNECT_LIMIT);
    await pc.setRemoteDescription({ type: "answer", sdp });
  })().catch((error) => end(error.code ?? "failed"));

  return { pc, send, close };
}
