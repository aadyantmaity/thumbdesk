// Answers every web request on one address, like `RequestHandler.swift`. Nothing here logs a
// request, because they say who connects.

const HEADERS = {
  "Cache-Control": "no-store",
  "Referrer-Policy": "no-referrer",
  "X-Content-Type-Options": "nosniff",
  "Content-Security-Policy":
    "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; " +
    "media-src 'self' blob: mediastream:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
};

/** Why the laptop turned a phone away. The page turns these into plain sentences. */
export const STATUS = {
  malformed: 400,
  "too-large": 413,
  "wrong-key": 403,
  "wrong-code": 403,
  stale: 409,
  "too-many": 429,
  foreign: 403,
  permission: 503,
  failed: 500,
};

export class RequestError extends Error {
  constructor(code) {
    super(code);
    this.code = code;
  }
}

/** The body as an object that has all these as text. */
function read(body, names) {
  let value;
  try {
    value = JSON.parse(body.toString("utf8"));
  } catch {
    value = null;
  }
  if (!names.every((name) => typeof value?.[name] === "string")) throw new RequestError("malformed");
  return Object.fromEntries(names.map((name) => [name, value[name]]));
}

/**
 * `host` is the only name this server answers to, such as `192.168.1.5:8765`. Another website that
 * points its own name at this laptop sends that name, and is refused.
 *
 * `api` has `hello()`, `pair(request, host)` and `offer(request, host)`, which answer the POST
 * requests or throw a `RequestError`. `limit` is a `FailureLimit`.
 * A request is `{ method, path, headers, body, sender }`, with header names in lowercase.
 */
export function createHandler({ page, host, api, limit }) {
  const respond = (status, type = "text/plain", body = Buffer.alloc(0)) => ({
    status,
    headers: { ...HEADERS, "Content-Type": type },
    body,
  });
  const json = (status, value) => respond(status, "application/json", Buffer.from(JSON.stringify(value)));

  async function callApi(path, body, sender) {
    if (!limit.begin(sender)) throw new RequestError("too-many");
    let isWrong = false;
    try {
      if (path === "/api/hello") return await api.hello();
      if (path === "/api/pair") return await api.pair(read(body, ["challenge", "key", "name", "proof"]), host);
      if (path !== "/api/offer") throw new RequestError("malformed");
      const offer = read(body, ["challenge", "id", "sdp", "proof"]);
      if (!offer.sdp.startsWith("v=0") || !offer.sdp.split(/[\r\n]+/).some((line) => line.startsWith("m=video "))) {
        throw new RequestError("malformed");
      }
      const answer = await api.offer(offer, host, sender);
      limit.recordSuccess(sender);
      return answer;
    } catch (error) {
      isWrong = error.code === "wrong-key" || error.code === "wrong-code";
      throw error;
    } finally {
      // Only wrong codes and keys count.
      if (!isWrong) limit.takeBack(sender);
    }
  }

  return async function handle({ method, path, headers, body, sender }) {
    try {
      if (headers.host !== host) throw new RequestError("foreign");
      if (path.startsWith("/api/")) {
        // Browsers always state the origin here, and pages can not change it.
        const isOwn =
          method === "POST" &&
          headers.origin === `http://${host}` &&
          headers["content-type"]?.startsWith("application/json");
        if (!isOwn) throw new RequestError("foreign");
        return json(200, await callApi(path, body, sender));
      }
      if (method !== "GET") return respond(405);
      const file = page.get(path);
      return file ? respond(200, file.type, file.body) : respond(404);
    } catch (error) {
      // The reason is passed on, but not the details.
      const code = error instanceof RequestError ? error.code : "failed";
      return json(STATUS[code], { error: code });
    }
  };
}
