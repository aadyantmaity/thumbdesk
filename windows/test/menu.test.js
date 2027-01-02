import assert from "node:assert/strict";
import test from "node:test";
import { DisplayChoice } from "../src/desktop/displays.js";
import { MenuReporter } from "../src/desktop/menu.js";
import { appsFrom, windowsDesktop } from "../src/desktop/windows-desktop.js";
import { readMessage } from "../src/stream/messages.js";

const display = (id, x, label = "") => ({ id, label, bounds: { x, y: 0, width: 100, height: 100 } });

function screen(all) {
  return {
    all,
    getAllDisplays() { return this.all; },
    getPrimaryDisplay() { return this.all.find((one) => one.bounds.x === 0); },
    dipToScreenRect: (_, { x, y, width, height }) => ({ x: x * 2, y, width: width * 2, height: height * 2 }),
  };
}

test("the main display comes first, and a display that is gone falls back to it", () => {
  const system = screen([display(3, -100), display(1, 0, "Built in"), display(2, 100)]);
  const displays = new DisplayChoice(system);
  assert.deepEqual(displays.items, [{ id: 1, name: "Built in" }, { id: 3, name: "Display 2" }, { id: 2, name: "Display 3" }]);
  assert.equal(displays.choose(9), false);
  assert.equal(displays.choose(3), true);
  assert.deepEqual(displays.bounds, { x: -200, y: 0, width: 200, height: 200 });
  system.all = [display(1, 0)];
  assert.equal(displays.id, 1);
});

test("each program is listed once, and Store apps by their window", () => {
  const path = "C:\\apps\\code.exe";
  const host = "C:\\Windows\\System32\\ApplicationFrameHost.exe";
  const apps = appsFrom(
    [
      { window: 11, process: 1, title: "one", path },
      { window: 12, process: 1, title: "two", path },
      { window: 13, process: 2, title: "Calculator", path: host },
      { window: 14, process: 2, title: "Settings", path: host },
      { window: 15, process: 3, title: "Admin tool", path: "" },
    ],
    () => "Code",
  );
  assert.deepEqual(apps.map(({ id, name }) => [id, name]), [[11, "Code"], [13, "Calculator"], [14, "Settings"], [15, "Admin tool"]]);
});

test("the real list of apps can be read", () => {
  for (const { id, name } of windowsDesktop.apps()) {
    assert.ok(readMessage(JSON.stringify({ v: 1, t: "activate", id })), `id ${id}`);
    assert.ok(name);
  }
});

test("the menu sends the apps, then each icon once, and only listed apps can be brought up", async () => {
  const sent = [];
  const activated = [];
  const desktop = {
    apps: () => [{ id: 11, name: "Code", path: "code.exe", window: 11 }],
    front: () => 1,
    processOf: () => 1,
    activate: (window) => activated.push(window),
  };
  const displays = new DisplayChoice(screen([display(1, 0)]));
  const menu = new MenuReporter({ desktop, displays, iconOf: async () => Buffer.from("png"), send: (m) => sent.push(m) });
  menu.activate(11);
  assert.deepEqual(activated, [], "nothing was listed yet");
  await menu.report();
  await menu.report();
  assert.deepEqual(sent.map((one) => one.t), ["menu", "icon", "menu"]);
  assert.equal(sent[0].front, 11);
  assert.equal(sent[1].png, Buffer.from("png").toString("base64"));
  menu.activate(12);
  menu.activate(11);
  assert.deepEqual(activated, [11]);
  menu.reportDisplays();
  assert.equal(sent.length, 3, "unchanged displays are not sent again");
});
