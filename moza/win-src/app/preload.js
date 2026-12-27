const { contextBridge, ipcRenderer } = require("electron");
contextBridge.exposeInMainWorld("MozaApp", {
  saveFile: (name, mime, b64) => ipcRenderer.sendSync("moza:save", String(name), String(mime), String(b64)),
  shareFile: (name, mime, b64, title) => { ipcRenderer.sendSync("moza:save", String(name), String(mime), String(b64)); },
  printPage: () => ipcRenderer.send("moza:print"),
  httpGet: (id, url) => ipcRenderer.send("moza:get", Number(id), String(url))
});
