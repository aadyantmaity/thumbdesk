import assert from "node:assert/strict";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { ConnectNotice, QUIET } from "../src/main/connect-notice.js";
import { settingsStore } from "../src/main/settings.js";

test("settings are saved without forgetting each other, and survive a broken file", (t) => {
  const folder = mkdtempSync(join(tmpdir(), "thumbdesk-settings-"));
  t.after(() => rmSync(folder, { recursive: true, force: true }));
  const path = join(folder, "new", "settings.json");
  const settings = settingsStore(path);
  assert.equal(settings.keepAwake.read(), false);
  assert.deepEqual(settings.allowedNetworks.read(), []);
  settings.keepAwake.write(true);
  settings.allowedNetworks.write(["home"]);
  assert.equal(settingsStore(path).keepAwake.read(), true);
  assert.deepEqual(settingsStore(path).allowedNetworks.read(), ["home"]);
  writeFileSync(path, "{ not json");
  assert.equal(settings.keepAwake.read(), false);
});

test("a phone that only comes back is not announced again", () => {
  let now = 0;
  const notice = new ConnectNotice(() => now);
  assert.equal(notice.joined("a"), true);
  notice.left("a");
  now += QUIET;
  assert.equal(notice.joined("a"), false);
  assert.equal(notice.joined("b"), true);
  now += 1;
  assert.equal(notice.joined("a"), true);
});
