// The networks where phones may connect without Tailscale. None, until someone at the laptop allows
// one. The same rules as `NetworkAccess.swift`.
import { createHash } from "node:crypto";
import { isPrivate, tailscaleAddresses } from "./addresses.js";

/** A network is recognized by its router's hardware address. Anyone can copy a Wi-Fi's name. */
export function identity({ gateway, mac }) {
  const hardware = String(mac ?? "").replace(/[^0-9a-f]/gi, "").toLowerCase();
  if (!gateway || hardware.length !== 12 || /^(0{12}|f{12})$/.test(hardware)) return null;
  // Kept as a fingerprint, because a router's address can tell where it is.
  return createHash("sha256").update(`${gateway} ${hardware}`).digest("base64");
}

/**
 * - `interfaces()` returns what `os.networkInterfaces()` does.
 * - `adapters()` returns the real network adapters as `{ ips, gateway, mac }`. Virtual ones, such as
 *   VirtualBox and VPNs, must not be in it.
 * - `store` keeps the list of allowed networks: `read()` and `write(list)`.
 */
export class NetworkAccess {
  /** "none": not on a private network. "unknown": no router to recognize it by. "off" or "on". */
  state = "none";

  constructor({ interfaces, adapters, store }) {
    Object.assign(this, { interfaces, adapters, store });
  }

  /** The private addresses that this laptop has right now, on real adapters. */
  #home() {
    const current = new Set(Object.values(this.interfaces()).flatMap((all) => all.map((one) => one.address)));
    return this.adapters().flatMap((adapter) =>
      adapter.ips
        .filter((ip) => isPrivate(ip) && current.has(ip))
        .map((ip) => ({ ip, network: identity(adapter) })),
    );
  }

  /** The addresses to answer on, best first. */
  addresses() {
    const allowed = new Set(this.store.read());
    const home = this.#home();
    const open = home.filter(({ network }) => network && allowed.has(network));
    this.state = !home.length ? "none" : !home.some(({ network }) => network) ? "unknown" : open.length ? "on" : "off";
    return [...open.map(({ ip }) => ip), ...tailscaleAddresses(this.interfaces())];
  }

  /** Only for the network the laptop is on now. */
  set(isAllowed) {
    const here = this.#home().map(({ network }) => network).filter(Boolean);
    const allowed = new Set(this.store.read());
    // The laptop can be on Wi-Fi and a cable at once, and only one was asked about.
    if (isAllowed) here.slice(0, 1).forEach((network) => allowed.add(network));
    else here.forEach((network) => allowed.delete(network));
    this.store.write([...allowed].sort());
  }
}
