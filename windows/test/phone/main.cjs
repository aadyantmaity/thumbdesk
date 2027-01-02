// Stands in for Safari: a hidden window that shows the phone page. The test looks at it through
// Chromium's debugging port.
const { app, BrowserWindow } = require("electron");

app.whenReady().then(() => {
  const window = new BrowserWindow({
    show: false, width: 390, height: 760, webPreferences: { backgroundThrottling: false },
  });
  window.loadURL(process.argv.find((one) => one.startsWith("--page=")).slice(7));
});
