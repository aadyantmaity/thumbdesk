// The connections to the phone, in a hidden window, because only Chromium has screen capture and WebRTC.
// What they mean is decided in the main process. It calls `window.peer`.
import { onlyAddress, onlyH264 } from "../stream/sdp.js";

const GATHERING_LIMIT = 2000;
const peers = new Map();

/** The display that the main process has chosen. */
async function capture() {
  const stream = await navigator.mediaDevices.getDisplayMedia({
    video: { width: { max: 1920 }, height: { max: 1920 }, frameRate: { max: 60 } },
    audio: false,
  });
  const track = stream.getVideoTracks()[0];
  track.contentHint = "detail";
  return track;
}

function gathered(pc) {
  return new Promise((resolve) => {
    const check = () => pc.iceGatheringState === "complete" && resolve();
    pc.addEventListener("icegatheringstatechange", check);
    setTimeout(resolve, GATHERING_LIMIT);
    check();
  });
}

async function applySettings(peer) {
  const { sender, track, settings } = peer;
  if (!sender || !settings) return;
  const parameters = sender.getParameters();
  if (!parameters.encodings.length) return;
  const { width, height } = track.getSettings();
  Object.assign(parameters.encodings[0], {
    maxBitrate: settings.mbps * 1e6,
    maxFramerate: settings.fps,
    scaleResolutionDownBy: Math.max(1, Math.max(width, height) / settings.size),
  });
  // Small text must stay readable, so drop pictures before dropping detail.
  parameters.degradationPreference = "maintain-resolution";
  await sender.setParameters(parameters);
}

/** Watches what is really sent: its size for the phone, and every second how well it goes. */
function watch(id, peer) {
  let last = null;
  let ticks = 0;
  peer.timer = setInterval(async () => {
    const report = [...(await peer.sender.getStats()).values()];
    const video = report.find((one) => one.type === "outbound-rtp");
    if (!video?.frameWidth || !peers.has(id)) return;
    const { width, height } = peer.track.getSettings();
    const size = `${video.frameWidth}x${video.frameHeight} ${peer.display}`;
    if (peer.size !== size) {
      peer.size = size;
      window.main.event(id, {
        type: "picture", width: video.frameWidth, height: video.frameHeight, shape: width / height, display: peer.display,
      });
    }
    if (++ticks % 5) return;
    const source = report.find((one) => one.type === "media-source");
    const now = {
      time: video.timestamp, frames: video.framesEncoded ?? 0, quality: video.qpSum ?? 0, offered: source?.frames ?? 0,
    };
    if (last) {
      const seconds = Math.max(0.001, (now.time - last.time) / 1000);
      const frames = now.frames - last.frames;
      window.main.event(id, {
        type: "sample",
        target: (video.targetBitrate ?? 0) / 1e6,
        coarseness: frames > 0 ? (now.quality - last.quality) / frames : 0,
        offered: (now.offered - last.offered) / seconds,
        sent: frames / seconds,
        encoder: video.encoderImplementation ?? "",
      });
    }
    last = now;
  }, 200);
}

window.peer = {
  async answer(id, offer, address, { startMbps, display }) {
    const pc = new RTCPeerConnection({ iceServers: [], bundlePolicy: "max-bundle" });
    const peer = { pc, control: null, timer: null, settings: null };
    peers.set(id, peer);
    const event = (value) => peers.has(id) && window.main.event(id, value);
    pc.onconnectionstatechange = () => event({ type: "state", state: pc.connectionState });
    pc.ondatachannel = ({ channel }) => {
      if (peer.control || channel.label !== "control") return channel.close();
      peer.control = channel;
      channel.onmessage = ({ data }) => typeof data === "string" && event({ type: "message", data });
      channel.onopen = () => event({ type: "open" });
    };
    try {
      try {
        await pc.setRemoteDescription({ type: "offer", sdp: onlyH264(offer, { startKbps: startMbps * 1000 }) });
      } catch {
        // Null says that the offer makes no sense.
        this.close(id);
        return null;
      }
      const transceiver = pc.getTransceivers().find((one) => one.receiver.track.kind === "video");
      peer.display = display;
      peer.track = await capture();
      // Closed while Windows was still starting the capture.
      if (!peers.has(id)) return peer.track.stop();
      await transceiver.sender.replaceTrack(peer.track);
      transceiver.direction = "sendonly";
      peer.sender = transceiver.sender;
      await pc.setLocalDescription(await pc.createAnswer());
      await gathered(pc);
      await applySettings(peer);
      watch(id, peer);
      return onlyAddress(pc.localDescription.sdp, address);
    } catch (error) {
      this.close(id);
      throw error;
    }
  },

  /** Goes over to another display. */
  async show(id, display) {
    const peer = peers.get(id);
    if (!peer?.sender) return;
    const track = await capture();
    if (!peers.has(id)) return track.stop();
    await peer.sender.replaceTrack(track);
    peer.track.stop();
    peer.track = track;
    peer.display = display;
    await applySettings(peer);
  },

  send(id, text) {
    const channel = peers.get(id)?.control;
    if (channel?.readyState === "open") channel.send(text);
  },

  async apply(id, settings) {
    const peer = peers.get(id);
    if (!peer) return;
    peer.settings = settings;
    await applySettings(peer);
  },

  close(id, goodbye) {
    const peer = peers.get(id);
    if (!peer) return;
    peers.delete(id);
    clearInterval(peer.timer);
    // Nothing more is shown from here on. The connection lives a moment longer only to deliver the
    // goodbye, or the phone would keep its last picture for seconds.
    peer.track?.stop();
    if (goodbye && peer.control?.readyState === "open") peer.control.send(goodbye);
    setTimeout(() => peer.pc.close(), 250);
  },
};
