// A small web server on one address, with limits on everything that somebody on the network can make
// it do: how much, how long, and how many at once. The same limits as `HTTPServer.swift`.
import { createServer } from "node:http";
import { isIPv4 } from "node:net";

export const LIMITS = {
  /** Browsers open about six. */
  perSender: 16,
  total: 64,
  /** To send one whole request, or to take one whole answer, in milliseconds. */
  time: 10000,
  head: 16 * 1024,
  body: 64 * 1024,
};

/** Two of these would leave it open which one counts. */
const ONCE = ["host", "origin", "content-length", "content-type"];

/** Why a request is refused before anything looks at it, or null. */
function problem(request) {
  if (request.httpVersion !== "1.1" || !request.url.startsWith("/")) return 400;
  const names = request.rawHeaders.filter((_, i) => i % 2 === 0).map((name) => name.toLowerCase());
  if (ONCE.some((name) => names.indexOf(name) !== names.lastIndexOf(name))) return 400;
  if (names.includes("transfer-encoding")) return 400;
  return null;
}

/**
 * Listens on one address, never on all of them. Resolves to `{ port, stop() }`, or rejects if
 * Windows does not allow this address or port.
 */
export function startServer({ address, port, handle, limits = LIMITS }) {
  if (!isIPv4(address) || address === "0.0.0.0") {
    return Promise.reject(new Error("Only one certain address may be served"));
  }
  const server = createServer({
    maxHeaderSize: limits.head,
    headersTimeout: limits.time,
    requestTimeout: limits.time,
    keepAliveTimeout: limits.time,
    // Node only checks the two times above this often.
    connectionsCheckingInterval: Math.min(1000, limits.time / 4),
  });
  const open = new Map();

  server.on("connection", (socket) => {
    const sender = socket.remoteAddress;
    const fromSender = [...open.values()].filter((one) => one === sender).length;
    if (open.size >= limits.total || fromSender >= limits.perSender) return void socket.destroy();
    open.set(socket, sender);
    socket.on("close", () => open.delete(socket));
  });

  const answer = (response, { status, headers = {}, body = Buffer.alloc(0) }, keepsOpen) => {
    // Stops a reader that takes its answer very slowly.
    const slow = setTimeout(() => response.socket?.destroy(), limits.time);
    response.on("close", () => clearTimeout(slow));
    response.writeHead(status, {
      ...headers,
      "Content-Length": body.length,
      Connection: keepsOpen ? "keep-alive" : "close",
    });
    response.end(body);
  };
  server.on("request", (request, response) => {
    const status = problem(request);
    if (status) return answer(response, { status }, false);
    if (Number(request.headers["content-length"] ?? 0) > limits.body) return answer(response, { status: 413 }, false);
    const parts = [];
    request.on("data", (part) => parts.push(part));
    request.on("error", () => {});
    request.on("end", async () => {
      const result = await handle({
        method: request.method,
        path: request.url.split("?")[0],
        headers: request.headers,
        body: Buffer.concat(parts),
        sender: request.socket.remoteAddress,
      }).catch(() => ({ status: 500 }));
      answer(response, result, result.status === 200 && request.headers.connection?.toLowerCase() !== "close");
    });
  });

  // Nothing here needs these, so the connection just ends.
  for (const name of ["upgrade", "connect", "checkContinue", "checkExpectation"]) {
    server.on(name, (request) => request.socket.destroy());
  }

  return new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen({ host: address, port, exclusive: true }, () => {
      server.removeListener("error", reject);
      server.on("error", () => {});
      resolve({
        port: server.address().port,
        stop() {
          const stopped = new Promise((done) => server.close(done));
          for (const socket of open.keys()) socket.destroy();
          return stopped;
        },
      });
    });
  });
}
