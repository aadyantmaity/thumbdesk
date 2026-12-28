import { compareStats, middleAndWorst, readStats, unevenness } from "./stats.js";

const FLASHES = 20;
const FLASH_LIMIT = 1500;

/** The Mac shows magenta for odd numbers and green for even ones. */
export function isColor(isOdd, [red, green, blue]) {
  return isOdd
    ? red > 140 && blue > 140 && green < 110
    : green > 140 && red < 110 && blue < 110;
}

export const COMPARISON = [
  { size: 1920, fps: 60, mbps: 20 },
  { size: 1920, fps: 60, mbps: 12 },
  { size: 1920, fps: 60, mbps: 8 },
  { size: 1920, fps: 60, mbps: 4 },
  { size: 1920, fps: 30, mbps: 8 },
  { size: 1280, fps: 60, mbps: 8 },
  { size: 1280, fps: 60, mbps: 4 },
  { size: 1280, fps: 30, mbps: 4 },
];

export const labelFor = ({ size, fps, mbps }) => `${size} ${fps}fps ${mbps}Mbps`;

/** Asks the browser to hold back as little as it can. Returns false if it has no such setting. */
export function setLowBuffer(pc) {
  const receiver = pc.getReceivers().find((item) => item.track?.kind === "video");
  if (!receiver || !("jitterBufferTarget" in receiver)) return false;
  receiver.jitterBufferTarget = 0;
  return true;
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

export class SpeedTest {
  #marker = null;
  #number = 0;
  #canvas = document.createElement("canvas");
  #pen;

  constructor({ pc, video, send, regionOf }) {
    Object.assign(this, { pc, video, send, regionOf });
    this.#canvas.width = this.#canvas.height = 1;
    this.#pen = this.#canvas.getContext("2d", { willReadFrequently: true });
  }

  handle(message) {
    if (message.t === "marker") this.#marker = message;
  }

  /** Measures the current settings. The moving page stays on the Mac if `keepPage` is set. */
  async run(label, { onProgress = () => {}, keepPage = false } = {}) {
    this.send({ t: "test", on: true });
    // The first flash shows where the square is. It is not counted.
    this.#marker = null;
    let isReady = false;
    for (let attempt = 0; attempt < 4 && !isReady; attempt++) isReady = (await this.#flash()) !== null;
    if (!isReady) {
      this.send({ t: "test", on: false });
      throw new Error("The square never appeared.");
    }
    await sleep(500);
    const before = readStats(await this.pc.getStats());
    const times = [];
    const pictures = [];
    const stopWatching = this.#watchPictures(pictures);
    for (let index = 0; index < FLASHES; index++) {
      times.push(await this.#flash());
      onProgress(index + 1, FLASHES);
      // Uneven gaps, so flashes do not fall into step with the frames.
      await sleep(100 + Math.random() * 150);
    }
    stopWatching();
    const change = compareStats(before, readStats(await this.pc.getStats()));
    const result = { label, ...middleAndWorst(times), ...change, uneven: unevenness(pictures) };
    const { middle, worst, missed, fps, mbps, rtt, dropped, uneven } = result;
    this.send({ t: "result", label, middle, worst, missed, fps, mbps, rtt, dropped, uneven });
    if (!keepPage) this.send({ t: "test", on: false });
    return result;
  }

  async compare(onProgress) {
    const results = [];
    try {
      for (const [index, setting] of COMPARISON.entries()) {
        const { size, fps, mbps } = setting;
        onProgress(index + 1, COMPARISON.length);
        this.send({ t: "test", on: true });
        this.send({ t: "tune", size, fps, mbps });
        await sleep(2000);
        results.push(await this.run(labelFor(setting), { keepPage: true }));
      }
    } finally {
      this.send({ t: "test", on: false });
    }
    return results;
  }

  #watchPictures(pictures) {
    let isOver = false;
    const look = (now, frame) => {
      if (isOver) return;
      const made = frame.rtpTimestamp === undefined ? frame.mediaTime * 1000 : frame.rtpTimestamp / 90;
      pictures.push({ shown: Math.max(now, frame.expectedDisplayTime ?? 0), made });
      this.video.requestVideoFrameCallback(look);
    };
    this.video.requestVideoFrameCallback(look);
    return () => (isOver = true);
  }

  /** Asks for the other color and returns how long it took to appear, or null. */
  #flash() {
    const isOdd = ++this.#number % 2 === 1;
    const start = performance.now();
    this.send({ t: "flash", n: this.#number });
    return new Promise((resolve) => {
      let isDone = false;
      const finish = (value) => {
        if (isDone) return;
        isDone = true;
        clearTimeout(timer);
        resolve(value);
      };
      const timer = setTimeout(() => finish(null), FLASH_LIMIT);
      const look = (now, frame) => {
        if (isDone) return;
        if (this.#marker && isColor(isOdd, this.#colorAt(this.#marker))) {
          // The frame is on screen at this moment, not when the callback runs.
          return finish(Math.max(now, frame.expectedDisplayTime ?? 0) - start);
        }
        this.video.requestVideoFrameCallback(look);
      };
      this.video.requestVideoFrameCallback(look);
    });
  }

  #colorAt(marker) {
    // The marker is somewhere on the whole display. The video may show only a part of it.
    const region = this.regionOf();
    const x = (marker.x - region.x) / region.w;
    const y = (marker.y - region.y) / region.h;
    const { videoWidth: width, videoHeight: height } = this.video;
    this.#pen.drawImage(this.video, x * width - 4, y * height - 4, 8, 8, 0, 0, 1, 1);
    return this.#pen.getImageData(0, 0, 1, 1).data;
  }
}
