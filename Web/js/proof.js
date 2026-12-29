// The phone's side of `Handshake.swift`: proves that it knows the code or has the key without sending
// them. Safari offers its own cryptography only to encrypted pages, so the two pieces are here.

const text = new TextEncoder();

const primes = [];
for (let n = 2; primes.length < 64; n++) if (primes.every((p) => n % p)) primes.push(n);
const fraction = (x) => Math.floor((x - Math.floor(x)) * 2 ** 32) | 0;
const START = primes.slice(0, 8).map((p) => fraction(Math.sqrt(p)));
const ROUNDS = primes.map((p) => fraction(Math.cbrt(p)));
const turn = (x, n) => (x >>> n) | (x << (32 - n));

/** FIPS 180-4. */
export function sha256(bytes) {
  const padded = new Uint8Array(((bytes.length + 8) >> 6 << 6) + 64);
  padded.set(bytes);
  padded[bytes.length] = 0x80;
  const view = new DataView(padded.buffer);
  view.setUint32(padded.length - 8, Math.floor(bytes.length / 2 ** 29));
  view.setUint32(padded.length - 4, (bytes.length << 3) >>> 0);
  const hash = Int32Array.from(START);
  const w = new Int32Array(64);
  for (let at = 0; at < padded.length; at += 64) {
    for (let i = 0; i < 64; i++) {
      if (i < 16) w[i] = view.getInt32(at + 4 * i);
      else {
        const a = w[i - 15], b = w[i - 2];
        w[i] = w[i - 16] + w[i - 7] + (turn(a, 7) ^ turn(a, 18) ^ (a >>> 3)) + (turn(b, 17) ^ turn(b, 19) ^ (b >>> 10));
      }
    }
    let [a, b, c, d, e, f, g, h] = hash;
    for (let i = 0; i < 64; i++) {
      const one = (h + (turn(e, 6) ^ turn(e, 11) ^ turn(e, 25)) + ((e & f) ^ (~e & g)) + ROUNDS[i] + w[i]) | 0;
      const two = ((turn(a, 2) ^ turn(a, 13) ^ turn(a, 22)) + ((a & b) ^ (a & c) ^ (b & c))) | 0;
      [h, g, f, e, d, c, b, a] = [g, f, e, (d + one) | 0, c, b, a, (one + two) | 0];
    }
    [a, b, c, d, e, f, g, h].forEach((value, i) => (hash[i] += value));
  }
  const result = new DataView(new ArrayBuffer(32));
  hash.forEach((value, i) => result.setInt32(4 * i, value));
  return new Uint8Array(result.buffer);
}

const join = (...all) => {
  const result = new Uint8Array(all.reduce((sum, part) => sum + part.length, 0));
  let at = 0;
  for (const part of all) {
    result.set(part, at);
    at += part.length;
  }
  return result;
};

/** RFC 2104, for keys of at most 64 bytes. */
export function hmac(key, bytes) {
  const block = new Uint8Array(64);
  block.set(key);
  return sha256(join(block.map((b) => b ^ 0x5c), sha256(join(block.map((b) => b ^ 0x36), bytes))));
}

const P = 2n ** 255n - 19n;
const mod = (x) => ((x % P) + P) % P;
const toNumber = (bytes) => bytes.reduceRight((sum, byte) => (sum << 8n) | BigInt(byte), 0n);
const toBytes = (number) => Uint8Array.from({ length: 32 }, (_, i) => Number((number >> BigInt(8 * i)) & 255n));

function power(base, exponent) {
  let result = 1n;
  for (; exponent; exponent >>= 1n, base = mod(base * base)) if (exponent & 1n) result = mod(result * base);
  return result;
}

const BASE = Uint8Array.from({ length: 32 }, (_, i) => (i ? 0 : 9));

/** X25519, RFC 7748. Each secret is used once, so its timing tells nobody anything. */
export function x25519(secret, point = BASE) {
  const clamped = Uint8Array.from(secret);
  clamped[0] &= 248;
  clamped[31] = (clamped[31] & 127) | 64;
  const k = toNumber(clamped);
  const x = mod(toNumber(point) & (2n ** 255n - 1n));
  let [x2, z2, x3, z3] = [1n, 0n, x, 1n];
  for (let bit = 254n; bit >= 0n; bit--) {
    const isSet = (k >> bit) & 1n;
    if (isSet) [x2, z2, x3, z3] = [x3, z3, x2, z2];
    const a = x2 + z2, b = x2 - z2, da = (x3 - z3) * a, cb = (x3 + z3) * b;
    const aa = mod(a * a), bb = mod(b * b), e = aa - bb;
    x3 = mod((da + cb) ** 2n);
    z3 = mod(x * mod((da - cb) ** 2n));
    x2 = mod(aa * bb);
    z2 = mod(e * (aa + 121665n * e));
    if (isSet) [x2, z2, x3, z3] = [x3, z3, x2, z2];
  }
  return toBytes(mod(x2 * power(z2, P - 2n)));
}

export const encode = (bytes) =>
  btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
export const decode = (value) =>
  Uint8Array.from(atob(value.replaceAll("-", "+").replaceAll("_", "/")), (c) => c.charCodeAt(0));

/** Each part has its length in front, so parts cannot be shifted into each other. */
export function mac(key, parts) {
  const pieces = parts.flatMap((part) => {
    const bytes = text.encode(part);
    return [text.encode(`${bytes.length}:`), bytes];
  });
  return hmac(key, join(...pieces));
}
export const proof = (key, parts) => encode(mac(key, parts));

/** The phone's half of adding it: what to send, and how to check what comes back. */
export function pairing(hello, { code, name, host, secret = crypto.getRandomValues(new Uint8Array(32)) }) {
  const key = encode(x25519(secret));
  const shared = x25519(secret, decode(hello.key));
  const link = mac(shared, ["pair", host, hello.challenge, hello.key, key]);
  return {
    request: { challenge: hello.challenge, key, name, proof: proof(link, ["code", code, name]) },
    /** What this phone keeps, or null if the answer is not from the Mac that shows the code. */
    finish: ({ id, proof: theirs }) =>
      theirs === proof(link, ["added", id]) ? { id, key: encode(mac(link, ["key"])) } : null,
  };
}

/** An offer that only this phone can make, only for this Mac's address, and only once. */
export function signedOffer({ challenge }, { phone, host, sdp }) {
  const { id } = phone;
  const key = decode(phone.key);
  return {
    request: { challenge, id, sdp, proof: proof(key, ["offer", host, challenge, id, sdp]) },
    isAnswer: (answer) => answer.proof === proof(key, ["answer", challenge, answer.sdp]),
  };
}
