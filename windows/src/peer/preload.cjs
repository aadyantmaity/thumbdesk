const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("main", {
  event: (id, event) => ipcRenderer.send("peer-event", id, event),
});
