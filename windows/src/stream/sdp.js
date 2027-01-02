// Changes to the phone's offer before Chromium reads it, and to the answer before the phone does.
// No imports: the hidden window loads this too.

/**
 * Leaves only H.264 for the video. Chromium sends the first codec in the phone's list that it can,
 * whatever the answer prefers. The level is raised too, because browsers offer level 3.1, which covers
 * about 1280 x 720, and encoders take that literally. `EncoderFactory.swift` does the same.
 *
 * `startKbps` is how fast to begin sending.
 */
export function onlyH264(sdp, { startKbps } = {}) {
  const sections = sdp.split(/(?=^m=)/m);
  return sections
    .map((section) => (section.startsWith("m=video ") ? filterVideo(section, startKbps) : section))
    .join("");
}

function filterVideo(section, startKbps) {
  const lines = section.split(/\r?\n/);
  const typesWith = (pattern) => lines.map((line) => pattern.exec(line)?.[1]).filter(Boolean);
  const h264 = new Set(typesWith(/^a=rtpmap:(\d+) H264\//i));
  if (!h264.size) return section;
  // Resending lost data has its own numbers, each tied to one codec.
  const resend = lines.map((line) => /^a=fmtp:(\d+) apt=(\d+)/.exec(line)).filter((found) => found && h264.has(found[2]));
  const keep = new Set([...h264, ...resend.map((found) => found[1])]);
  return lines
    .filter((line) => {
      const type = /^a=(?:rtpmap|fmtp|rtcp-fb):(\d+)/.exec(line)?.[1];
      return !type || keep.has(type);
    })
    .map((line) => {
      if (!line.startsWith("m=video ")) {
        const raised = line.replace(/(profile-level-id=[0-9a-f]{4})[0-9a-f]{2}/i, "$134");
        return startKbps && raised !== line ? `${raised};x-google-start-bitrate=${Math.round(startKbps)}` : raised;
      }
      const [media, port, protocol, ...types] = line.split(" ");
      return [media, port, protocol, ...types.filter((type) => keep.has(type))].join(" ");
    })
    .join("\r\n");
}

/**
 * Keeps only the candidates with this address: the one the phone came in on. So the answer does not
 * tell it about the laptop's other networks.
 */
export function onlyAddress(sdp, address) {
  return sdp
    .split("\r\n")
    .filter((line) => !line.startsWith("a=candidate:") || line.split(" ")[4] === address)
    .join("\r\n");
}
