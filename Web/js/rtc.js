const GATHERING_LIMIT = 2000;
const CONNECT_LIMIT = 15000;
// Wi-Fi can drop out for a moment, so wait before giving up.
const DISCONNECT_LIMIT = 6000;

export class ConnectionError extends Error {
  constructor(code) {
    super(code);
    this.code = code;
  }
}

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

export async function requestAnswer(key, sdp, fetcher = fetch) {
  let response;
  try {
    response = await fetcher("/api/offer", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ key, sdp }),
      signal: AbortSignal.timeout(10000),
    });
  } catch {
    throw new ConnectionError("unreachable");
  }
  const body = await response.json().catch(() => ({}));
  if (!response.ok || typeof body.sdp !== "string") {
    throw new ConnectionError(body.error ?? "failed");
  }
  return body.sdp;
}

/** Connects and gives the video to `onStream`. `onEnd` gets a code if it fails now or later. */
export function connect({ key, onStream, onMessage, onEnd }) {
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
    try {
      const message = JSON.parse(event.data);
      if (message.v === 1) onMessage(message);
    } catch {
      // Not for us.
    }
  });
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
      timer = setTimeout(() => end("ended"), DISCONNECT_LIMIT);
    }
    if (pc.connectionState === "failed") end(wasConnected ? "ended" : "unreachable");
    if (pc.connectionState === "closed") end("ended");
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
