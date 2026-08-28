const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("etiquetasApp", {
  getPrinters: () => ipcRenderer.invoke("get-printers"),
  getConfig: () => ipcRenderer.invoke("get-config"),
  saveConfig: (config) => ipcRenderer.invoke("save-config", config),
  resolvePrinter: (address) => ipcRenderer.invoke("resolve-printer", address),
  verifySettingsPassword: (password) => ipcRenderer.invoke("settings:verify", password),
  changeSettingsPassword: (payload) => ipcRenderer.invoke("settings:changePassword", payload),
  print: (options) => ipcRenderer.invoke("print-labels", options || {})
});
