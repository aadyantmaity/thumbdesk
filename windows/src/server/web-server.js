// Serves the phone page on the given addresses only, like `WebServer.swift`.
import { startServer } from "./http-server.js";

export const PREFERRED_PORT = 8765;

export class WebServer {
  port = null;
  #servers = new Map();
  #last = Promise.resolve();

  /** `makeHandler` gets the address and port, such as `192.168.1.5:8765`. */
  constructor({ makeHandler, preferredPort = PREFERRED_PORT, limits }) {
    Object.assign(this, { makeHandler, preferredPort, limits });
  }

  get addresses() {
    return [...this.#servers.keys()];
  }

  /** Starts and stops servers until exactly these addresses are served, as far as Windows allows. */
  listen(wanted) {
    // One change at a time.
    this.#last = this.#last.then(() => this.#listen(wanted));
    return this.#last;
  }

  stop() {
    return this.listen([]);
  }

  async #listen(wanted) {
    for (const [address, server] of this.#servers) {
      if (wanted.includes(address)) continue;
      this.#servers.delete(address);
      await server.stop();
    }
    for (const address of wanted) {
      if (this.#servers.has(address)) continue;
      // Phones remember address and port, so keep the port while it is in use here.
      let ports = [0, 1, 2, 3, 4].map((i) => this.preferredPort + i);
      if (this.port) ports = this.#servers.size ? [this.port] : [this.port, ...ports];
      // Zero means any port that nobody uses now.
      if (!this.#servers.size) ports.push(0);
      for (const port of ports) {
        if (await this.#start(address, port)) break;
      }
    }
  }

  async #start(address, port) {
    // The port is only known once it is taken, if any port was asked for.
    let handle = async () => ({ status: 503 });
    try {
      const server = await startServer({ address, port, limits: this.limits, handle: (request) => handle(request) });
      handle = this.makeHandler(`${address}:${server.port}`);
      this.#servers.set(address, server);
      this.port = server.port;
      return true;
    } catch {
      return false;
    }
  }
}
