import assert from "node:assert/strict";
import test from "node:test";
import { isPrivate, isTailscale, isTailscale6, tailscaleAddresses } from "../src/server/addresses.js";

const adapter = (...addresses) => addresses.map((address) => ({ address }));

test("only private addresses count as home", () => {
  for (const ip of ["10.0.0.7", "172.16.0.1", "172.31.255.1", "192.168.1.5"]) assert.ok(isPrivate(ip), ip);
  for (const ip of ["172.15.0.1", "172.32.0.1", "192.169.0.1", "11.0.0.1", "8.8.8.8", "10.0.0", "10.0.0.256", ""]) {
    assert.ok(!isPrivate(ip), ip);
  }
});

test("Tailscale's ranges", () => {
  assert.ok(isTailscale("100.64.0.1") && isTailscale("100.127.1.1"));
  assert.ok(!isTailscale("100.128.0.1") && !isTailscale("100.63.0.1") && !isTailscale("192.168.1.5"));
  assert.ok(isTailscale6("FD7A:115C:A1E0::1") && !isTailscale6("fd00::1"));
});

test("Tailscale is the adapter with its IPv6 address, not any 100.x one", () => {
  const found = tailscaleAddresses({
    Tailscale: adapter("fd7a:115c:a1e0::1", "fe80::1", "100.101.102.103"),
    "Other VPN": adapter("100.96.0.5"),
    "Wi-Fi": adapter("192.168.68.117"),
    "Ethernet 4": adapter("192.168.56.1"),
  });
  assert.deepEqual(found, ["100.101.102.103"]);
  assert.deepEqual(tailscaleAddresses({ "Wi-Fi": adapter("192.168.1.5") }), []);
});
