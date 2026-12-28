/** Picks the few numbers we show out of the browser's long report. */
export function readStats(report) {
  const items = [...report.values()];
  const video = items.find((item) => item.type === "inbound-rtp" && item.kind === "video");
  if (!video) return null;
  const route =
    items.find((item) => item.type === "candidate-pair" && item.nominated && item.state === "succeeded") ??
    items.find((item) => item.type === "candidate-pair" && item.state === "succeeded");
  return {
    time: video.timestamp,
    frames: video.framesDecoded ?? 0,
    dropped: video.framesDropped ?? 0,
    bytes: video.bytesReceived ?? 0,
    held: video.jitterBufferDelay ?? 0,
    emitted: video.jitterBufferEmittedCount ?? 0,
    width: video.frameWidth ?? 0,
    height: video.frameHeight ?? 0,
    rtt: (route?.currentRoundTripTime ?? 0) * 1000,
  };
}

/** What happened between two readings. */
export function compareStats(before, after) {
  const seconds = Math.max(0.001, (after.time - before.time) / 1000);
  const emitted = after.emitted - before.emitted;
  return {
    fps: (after.frames - before.frames) / seconds,
    mbps: ((after.bytes - before.bytes) * 8) / seconds / 1e6,
    dropped: after.dropped - before.dropped,
    held: emitted > 0 ? ((after.held - before.held) / emitted) * 1000 : 0,
    rtt: after.rtt,
    width: after.width,
    height: after.height,
  };
}

export function describeStats(stats) {
  return [
    `${Math.round(stats.fps)} frames a second`,
    `${stats.width} × ${stats.height}`,
    `${stats.mbps.toFixed(1)} Mbps`,
    `Network ${Math.round(stats.rtt)} ms, buffer ${Math.round(stats.held)} ms`,
    `${stats.dropped} dropped`,
  ].join("\n");
}

/**
 * How far off the beat pictures appear: 95% are closer than this, in milliseconds.
 * Each picture is `{ shown, made }`: when it appeared, and its own time from the Mac.
 */
export function unevenness(pictures) {
  if (pictures.length < 2) return 0;
  const waits = pictures.map(({ shown, made }) => shown - made).sort((a, b) => a - b);
  const usual = waits[waits.length >> 1];
  const off = waits.map((wait) => Math.abs(wait - usual)).sort((a, b) => a - b);
  return off[Math.floor((off.length - 1) * 0.95)];
}

/** `null` stands for a flash that was never seen. */
export function middleAndWorst(times) {
  const seen = times.filter((time) => time !== null).sort((a, b) => a - b);
  const half = Math.floor(seen.length / 2);
  const middle = seen.length % 2 ? seen[half] : (seen[half - 1] + seen[half]) / 2;
  return {
    middle: seen.length ? middle : 0,
    worst: seen.at(-1) ?? 0,
    missed: times.length - seen.length,
  };
}
