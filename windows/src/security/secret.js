// Random text, and safe ways to compare and sign it, like `Secret.swift`.
import { createHmac, randomBytes, timingSafeEqual } from "node:crypto";

/** Safe in links. 16 bytes give 22 characters, 32 bytes give 43. */
export const random = (bytes) => randomBytes(bytes).toString("base64url");

/** Takes the same time wherever the first difference is. */
export function isSame(a, b) {
  const one = Buffer.from(a);
  const two = Buffer.from(b);
  return one.length === two.length && timingSafeEqual(one, two);
}

/** Each part has its length in front, so parts can not be shifted into each other. */
export function mac(key, parts) {
  const hmac = createHmac("sha256", key);
  for (const part of parts) hmac.update(`${Buffer.byteLength(part)}:${part}`);
  return hmac.digest();
}

export const proof = (key, parts) => mac(key, parts).toString("base64url");
