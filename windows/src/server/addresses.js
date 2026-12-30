// Finds the addresses a phone can reach. Public ones are left out, so nothing is offered to the
// internet. The same rules as `LocalAddress.swift`.

function parts(ip) {
  const found = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(ip);
  const numbers = found?.slice(1).map(Number);
  return numbers?.every((n) => n <= 255) ? numbers : null;
}

export function isPrivate(ip) {
  const [a, b] = parts(ip) ?? [];
  return a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168);
}

/** 100.64.0.0/10. Some internet providers use it too, so also check the adapter. */
export function isTailscale(ip) {
  const [a, b] = parts(ip) ?? [];
  return a === 100 && b >= 64 && b <= 127;
}

/** Tailscale's private range, fd7a:115c:a1e0::/48. */
export const isTailscale6 = (ip) => ip.toLowerCase().startsWith("fd7a:115c:a1e0:");

/**
 * Takes what `os.networkInterfaces()` returns. An adapter counts only if it has one of Tailscale's
 * own IPv6 addresses too, because other VPNs also use 100.64.0.0/10.
 */
export function tailscaleAddresses(interfaces) {
  return Object.values(interfaces)
    .filter((all) => all.some(({ address }) => isTailscale6(address)))
    .flatMap((all) => all.map(({ address }) => address).filter(isTailscale));
}
