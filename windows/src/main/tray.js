// The icon by the clock, which is all that shows of Thumbdesk while its window is closed.
import { Menu, nativeImage, Tray } from "electron";

export function createTray({ icon, open, disconnect, quit }) {
  const tray = new Tray(nativeImage.createFromPath(icon).resize({ width: 32, height: 32, quality: "best" }));
  let shown;
  function update(watching) {
    if (watching === shown) return;
    shown = watching;
    tray.setToolTip(watching ? `Thumbdesk: ${watching} is watching` : "Thumbdesk");
    tray.setContextMenu(
      Menu.buildFromTemplate([
        { label: "Open Thumbdesk", click: open },
        ...(watching ? [{ label: "Disconnect", click: disconnect }] : []),
        { type: "separator" },
        { label: "Quit", click: quit },
      ]),
    );
  }
  update(null);
  tray.on("click", open);
  return {
    update,
    notify: (content) => tray.displayBalloon({ title: "Thumbdesk", content, noSound: true }),
    destroy: () => tray.destroy(),
  };
}
