const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("thumbdesk", {
  state: () => ipcRenderer.invoke("state"),
  onState: (listener) => ipcRenderer.on("state", (_, state) => listener(state)),
  allowWifi: (isAllowed) => ipcRenderer.invoke("allow-wifi", isAllowed),
});
