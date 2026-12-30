// What a phone can ask for over the web server, like the first half of `PhoneHost.swift`.
import { RequestError } from "../server/request-handler.js";

/** `isServed(host)` says whether this address is still one that phones may use. */
export function createHost({ handshake, desk, phones, isServed }) {
  return {
    async hello() {
      return handshake.hello();
    },

    async pair(request, host) {
      if (!isServed(host)) throw new RequestError("failed");
      const link = handshake.pairing(request, host);
      const name = desk.submit(request.name, link.isRight);
      try {
        return link.answer(phones.add(name, link.phoneKey).id);
      } catch {
        // Otherwise the laptop would say that the phone was added.
        desk.close();
        throw new RequestError("failed");
      }
    },

    async offer(request, host) {
      if (!isServed(host)) throw new RequestError("failed");
      // Saying that the key is wrong would make the phone ask for a new code.
      if (!phones.canBeRead) throw new RequestError("failed");
      handshake.accept(request, phones.keyOf(request.id), host);
      phones.markUsed(request.id);
      // The screen comes in step 3.
      throw new RequestError("failed");
    },
  };
}
