import assert from "node:assert/strict";
import { connect } from "node:net";
import { fileURLToPath } from "node:url";
import test from "node:test";
import { FailureLimit } from "../src/security/failure-limit.js";
import { LIMITS, startServer } from "../src/server/http-server.js";
import { createHandler, RequestError } from "../src/server/request-handler.js";
import { readWebPage } from "../src/server/web-page.js";
import { WebServer } from "../src/server/web-server.js";

const page = readWebPage(fileURLToPath(new URL("../../Web", import.meta.url)));
const LOCAL = "127.0.0.1";

const api = {
  hello: async () => ({ ok: true }),
  pair: async () => {
    throw new RequestError("wrong-code");
  },
  offer: async () => {
    throw new Error("secret detail");
  },
};
const limit = new FailureLimit();
const OFFER = JSON.stringify({ challenge: "c", id: "i", sdp: "v=0\r\nm=video 9\r\n", proof: "p" });
const PAIR = JSON.stringify({ challenge: "c", key: "k", name: "n", proof: "p" });

/** A running server with the real handler. */
async function serve(t, limits = LIMITS) {
  let handle;
  const server = await startServer({ address: LOCAL, port: 0, limits, handle: (request) => handle(request) });
  t.after(() => server.stop());
  const host = `${LOCAL}:${server.port}`;
  handle = createHandler({ page, host, api, limit });
  return { port: server.port, host };
}

/** Sends exactly these bytes, and returns everything that comes back until the server closes. */
function raw(port, text, { wait = 3000 } = {}) {
  return new Promise((resolve) => {
    let answer = "";
    const socket = connect(port, LOCAL, () => socket.write(text));
    const timer = setTimeout(() => socket.destroy(), wait);
    socket.setEncoding("latin1");
    socket.on("data", (part) => (answer += part));
    socket.on("error", () => {});
    socket.on("close", () => {
      clearTimeout(timer);
      resolve(answer);
    });
  });
}

const status = (answer) => Number(/^HTTP\/1\.1 (\d{3})/.exec(answer)?.[1] ?? 0);
const request = (host, { method = "GET", path = "/", headers = [], body = "" } = {}) =>
  [`${method} ${path} HTTP/1.1`, `Host: ${host}`, "Connection: close", ...headers, "", body].join("\r\n");
const post = (host, { path = "/api/hello", origin = `http://${host}`, type = "application/json", body = "{}" } = {}) =>
  request(host, {
    method: "POST",
    path,
    headers: [
      ...(origin === null ? [] : [`Origin: ${origin}`]),
      ...(type === null ? [] : [`Content-Type: ${type}`]),
      `Content-Length: ${body.length}`,
    ],
    body,
  });

test("the page is served with the Mac's security headers", async (t) => {
  const { port, host } = await serve(t);
  const response = await fetch(`http://${host}/`);
  assert.equal(response.status, 200);
  assert.match(response.headers.get("content-type"), /^text\/html/);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.equal(response.headers.get("referrer-policy"), "no-referrer");
  assert.equal(response.headers.get("x-content-type-options"), "nosniff");
  assert.match(response.headers.get("content-security-policy"), /default-src 'none'.*frame-ancestors 'none'/);
  assert.match(await response.text(), /<html lang="en" data-host="windows">/);
  for (const path of ["/js/main.js", "/css/main.css", "/icon.png", "/?from=home"]) {
    assert.equal(status(await raw(port, request(host, { path }))), 200, path);
  }
});

test("only the page is served", async (t) => {
  const { port, host } = await serve(t);
  const paths = ["/package.json", "/test/page.test.js", "/../README.md", "/js/../../README.md", "/js", "/%2e%2e/LICENSE"];
  for (const path of paths) assert.equal(status(await raw(port, request(host, { path }))), 404, path);
  assert.equal(status(await raw(port, request(host, { method: "DELETE" }))), 405);
});

test("other sites and names are refused", async (t) => {
  const { port, host } = await serve(t);
  assert.equal(status(await raw(port, post(host))), 200);
  for (const name of ["evil.example", `evil.example:${port}`, LOCAL, `localhost:${port}`]) {
    assert.equal(status(await raw(port, request(name))), 403, name);
  }
  const wrong = [
    { origin: "http://evil.example" }, { origin: null }, { origin: "null" }, { origin: `https://${host}` },
    { origin: `http://${LOCAL}` }, { type: "text/plain" }, { type: null },
  ];
  for (const change of wrong) assert.equal(status(await raw(port, post(host, change))), 403, JSON.stringify(change));
  assert.equal(status(await raw(port, request(host, { path: "/api/hello" }))), 403);
});

test("the reason is passed on, but not the details", async (t) => {
  const { port, host } = await serve(t);
  const refused = await raw(port, post(host, { path: "/api/pair", body: PAIR }));
  assert.equal(status(refused), 403);
  assert.ok(refused.endsWith('{"error":"wrong-code"}'));
  const broken = await raw(port, post(host, { path: "/api/offer", body: OFFER }));
  assert.equal(status(broken), 500);
  assert.ok(broken.endsWith('{"error":"failed"}') && !broken.includes("secret"));
});

test("unclear and oversized requests are refused", async (t) => {
  const { port, host } = await serve(t);
  const cases = {
    "two hosts": [400, request(host, { headers: ["Host: evil.example"] })],
    "two origins": [400, request(host, { headers: [`Origin: http://${host}`, "Origin: http://evil.example"] })],
    "two lengths": [400, request(host, { headers: ["Content-Length: 0", "Content-Length: 0"] })],
    chunked: [400, request(host, { method: "POST", headers: ["Transfer-Encoding: chunked"], body: "0\r\n\r\n" })],
    "old HTTP": [400, `GET / HTTP/1.0\r\nHost: ${host}\r\n\r\n`],
    "no host": [400, "GET / HTTP/1.1\r\nConnection: close\r\n\r\n"],
    nonsense: [400, "nonsense\r\n\r\n"],
    "big head": [431, request(host, { headers: [`X: ${"a".repeat(LIMITS.head)}`] })],
    "big body": [413, request(host, { method: "POST", headers: [`Content-Length: ${LIMITS.body + 1}`] })],
  };
  for (const [name, [expected, text]] of Object.entries(cases)) {
    assert.equal(status(await raw(port, text)), expected, name);
  }
});

test("a slow sender is cut off", async (t) => {
  const { port, host } = await serve(t, { ...LIMITS, time: 500 });
  for (const text of ["GET / HT", `POST /api/hello HTTP/1.1\r\nHost: ${host}\r\nContent-Length: 10\r\n\r\nab`]) {
    const started = Date.now();
    await raw(port, text, { wait: 8000 });
    assert.ok(Date.now() - started < 4000, `took ${Date.now() - started} ms`);
  }
});

test("one device and all devices together can only hold so many connections", async (t) => {
  for (const limits of [{ ...LIMITS, perSender: 3 }, { ...LIMITS, total: 3 }]) {
    const { port, host } = await serve(t, limits);
    const held = [0, 1, 2].map(() => connect(port, LOCAL));
    await Promise.all(held.map((socket) => new Promise((done) => socket.on("connect", done))));
    assert.equal(await raw(port, request(host)), "", "a fourth gets nothing");
    held.forEach((socket) => socket.destroy());
    await new Promise((done) => setTimeout(done, 100));
    assert.equal(status(await raw(port, request(host))), 200);
  }
});

test("never listens on all addresses, or on a name", async () => {
  for (const address of ["0.0.0.0", "::", "", undefined, "localhost"]) {
    await assert.rejects(startServer({ address, port: 0, handle: async () => ({ status: 200 }) }), address);
  }
});

test("the server follows the addresses and keeps its port", async (t) => {
  const make = (host) => createHandler({ page, host, api, limit });
  const first = new WebServer({ preferredPort: 48765, makeHandler: make });
  const second = new WebServer({ preferredPort: 48765, makeHandler: make });
  t.after(() => Promise.all([first.stop(), second.stop()]));
  await first.listen([LOCAL]);
  assert.equal(first.port, 48765);
  assert.equal((await fetch(`http://${LOCAL}:48765/`)).status, 200);
  // The port is taken on this address, so another one is used.
  await second.listen([LOCAL]);
  assert.equal(second.port, 48766);
  await first.stop();
  assert.deepEqual(first.addresses, []);
  await assert.rejects(fetch(`http://${LOCAL}:48765/`));
  // An address this laptop does not have.
  await first.listen([LOCAL, "203.0.113.7"]);
  assert.deepEqual(first.addresses, [LOCAL]);
  assert.equal(first.port, 48765);
});
