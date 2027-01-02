// Checks what the installer holds, and runs the app tests against the built app. Run it with
// `npm run test:installer`, which builds first.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("..", import.meta.url));
const app = `${root}dist/win-unpacked/`;

assert.ok(readdirSync(`${root}dist`).some((name) => /^Thumbdesk-Setup-.*\.exe$/.test(name)), "the installer");
for (const file of [
  "Thumbdesk.exe",
  "LICENSE.electron.txt",
  "LICENSES.chromium.html",
  "resources/LICENSE",
  "resources/THIRD_PARTY.md",
  "resources/Web/index.html",
  "resources/Web/js/main.js",
]) {
  assert.ok(existsSync(app + file), file);
}
assert.ok(!existsSync(`${app}resources/Web/test`), "no tests are shipped");
const notices = readFileSync(`${app}resources/THIRD_PARTY.md`, "utf8");
for (const name of ["Couchpad", "Electron", "koffi", "uqr"]) assert.ok(notices.includes(name), name);

const { status } = spawnSync(process.execPath, ["--test", "test/app.test.js"], {
  cwd: root,
  stdio: "inherit",
  env: { ...process.env, THUMBDESK_EXE: `${app}Thumbdesk.exe` },
});
process.exit(status ?? 1);
