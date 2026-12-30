import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { settingsStore } from "../src/main/settings.js";
import { identity, NetworkAccess } from "../src/server/network-access.js";
import { parseReport } from "../src/server/windows-adapters.js";

const TAILSCALE = "100.108.185.13";
const HOME = { ips: ["192.168.1.5"], gateway: "192.168.1.1", mac: "AA-BB-CC-DD-EE-01" };
// The same address as at home, but another router.
const CAFE = { ...HOME, mac: "AA-BB-CC-DD-EE-02" };

function make() {
  const place = {
    adapters: [HOME],
    // VirtualBox is on the laptop, but not among the real adapters.
    extra: ["192.168.56.1"],
    saved: [],
  };
  const interfaces = () => ({
    Tailscale: [{ address: "fd7a:115c:a1e0::1" }, { address: TAILSCALE }],
    Others: [...place.adapters.flatMap((one) => one.ips), ...place.extra].map((address) => ({ address })),
  });
  const store = { read: () => place.saved, write: (list) => (place.saved = list) };
  const access = new NetworkAccess({ interfaces, adapters: () => place.adapters, store });
  return { place, access, interfaces, store };
}

test("Wi-Fi is off until allowed, and only for that router", () => {
  const { place, access, interfaces, store } = make();
  assert.deepEqual(access.addresses(), [TAILSCALE]);
  assert.equal(access.state, "off");
  access.set(true);
  assert.deepEqual(access.addresses(), ["192.168.1.5", TAILSCALE]);
  assert.equal(access.state, "on");
  place.adapters = [CAFE];
  assert.deepEqual(access.addresses(), [TAILSCALE]);
  assert.equal(access.state, "off");
  place.adapters = [HOME];
  const again = new NetworkAccess({ interfaces, adapters: () => place.adapters, store });
  assert.equal(again.addresses().length, 2, "remembered after a restart");
  access.set(false);
  assert.deepEqual(access.addresses(), [TAILSCALE]);
});

test("virtual networks and networks without a router are never served", () => {
  const { place, access } = make();
  place.adapters = [{ ips: ["192.168.56.1"], gateway: null, mac: null }];
  access.set(true);
  assert.deepEqual(access.addresses(), [TAILSCALE]);
  assert.equal(access.state, "unknown");
  assert.deepEqual(place.saved, []);
  place.adapters = [];
  assert.deepEqual(access.addresses(), [TAILSCALE]);
  assert.equal(access.state, "none");
});

test("an address the laptop no longer has, or a public one, is not served", () => {
  const { place, access } = make();
  access.set(true);
  const stale = new NetworkAccess({
    interfaces: () => ({}),
    adapters: () => [HOME],
    store: { read: () => place.saved, write() {} },
  });
  assert.deepEqual(stale.addresses(), []);
  place.adapters = [{ ...HOME, ips: ["8.8.8.8"] }];
  assert.deepEqual(access.addresses(), [TAILSCALE]);
});

test("only one of two networks is allowed at a time", () => {
  const { place, access } = make();
  place.adapters = [HOME, { ips: ["10.0.0.7"], gateway: "10.0.0.1", mac: "11-22-33-44-55-66" }];
  access.set(true);
  assert.deepEqual(access.addresses(), ["192.168.1.5", TAILSCALE]);
  access.set(false);
  assert.deepEqual(access.addresses(), [TAILSCALE]);
});

test("a router is recognized by its hardware address", () => {
  assert.equal(identity({ gateway: "192.168.1.1", mac: null }), null);
  assert.equal(identity({ gateway: null, mac: HOME.mac }), null);
  assert.equal(identity({ gateway: "192.168.1.1", mac: "00-00-00-00-00-00" }), null);
  assert.equal(identity(HOME), identity({ ...HOME, mac: "aa:bb:cc:dd:ee:01" }));
  assert.notEqual(identity(HOME), identity(CAFE));
  assert.ok(!identity(HOME).includes("aabbcc"));
});

test("reports from Windows are read carefully", () => {
  assert.deepEqual(parseReport('[{"ips":["192.168.1.5"],"gateway":"192.168.1.1","mac":"AA-BB"}]'), [
    { ips: ["192.168.1.5"], gateway: "192.168.1.1", mac: "AA-BB" },
  ]);
  assert.deepEqual(parseReport('[{"ips":"10.0.0.1","gateway":null,"mac":["a","b"]}]'), [
    { ips: ["10.0.0.1"], gateway: null, mac: null },
  ]);
  assert.deepEqual(parseReport("[]"), []);
  for (const bad of ["", "nonsense", "{}", "null"]) assert.equal(parseReport(bad), null, bad);
});

test("settings are saved, and a broken file allows nothing", () => {
  const folder = mkdtempSync(join(tmpdir(), "thumbdesk-"));
  const path = join(folder, "new", "settings.json");
  const { allowedNetworks } = settingsStore(path);
  assert.deepEqual(allowedNetworks.read(), []);
  allowedNetworks.write(["a"]);
  assert.deepEqual(settingsStore(path).allowedNetworks.read(), ["a"]);
  assert.match(readFileSync(path, "utf8"), /allowedNetworks/);
  writeFileSync(path, "{ broken");
  assert.deepEqual(allowedNetworks.read(), []);
  rmSync(folder, { recursive: true });
});
