const { app, BrowserWindow, protocol, net, shell, ipcMain, Menu, dialog } = require("electron");
const path = require("path");
const fs = require("fs");
const { pathToFileURL } = require("url");

const VERSION = "1.4.92";
const ALLOWED_HOSTS = ["api.gold-api.com", "data-asg.goldprice.org", "www.kitco.com", "api.bybit.com", "fapi.binance.com", "api.binance.com", "api.rss2json.com", "nfs.faireconomy.media", "fred.stlouisfed.org", "www.okx.com", "upshifts.github.io", "api.gateio.ws", "query1.finance.yahoo.com", "query2.finance.yahoo.com"];
const WWW = path.join(__dirname, "www");

protocol.registerSchemesAsPrivileged([
  { scheme: "moza", privileges: { standard: true, secure: true, supportFetchAPI: true, corsEnabled: true, stream: true } }
]);

if (!app.requestSingleInstanceLock()) { app.quit(); }

let win = null;
function create() {
  win = new BrowserWindow({
    width: 1100, height: 820, minWidth: 380, minHeight: 600,
    title: "MOZA BUYING", backgroundColor: "#2a1647", autoHideMenuBar: true,
    icon: path.join(__dirname, "icon.png"),
    webPreferences: { preload: path.join(__dirname, "preload.js"), contextIsolation: true, nodeIntegration: false, sandbox: false }
  });
  win.webContents.setUserAgent(win.webContents.getUserAgent() + " MozaBuyingApp/" + VERSION);
  win.webContents.setWindowOpenHandler(({ url }) => { if (/^(https?:|mailto:|tel:|whatsapp:)/i.test(url)) shell.openExternal(url); return { action: "deny" }; });
  win.webContents.on("will-navigate", (e, url) => { if (!url.startsWith("moza://app/")) { e.preventDefault(); if (/^(https?:|mailto:|tel:|whatsapp:)/i.test(url)) shell.openExternal(url); } });
  win.webContents.on("before-input-event", (e, i) => {
    if (i.type !== "keyDown") return;
    if (i.key === "F5" || (i.control && i.key.toLowerCase() === "r")) { win.webContents.reload(); e.preventDefault(); }
    if (i.key === "F11") { win.setFullScreen(!win.isFullScreen()); e.preventDefault(); }
  });
  win.loadURL("moza://app/index.html");
  win.on("closed", () => { win = null; });
}

app.whenReady().then(() => {
  Menu.setApplicationMenu(null);
  protocol.handle("moza", (req) => {
    const u = new URL(req.url);
    let p = decodeURIComponent(u.pathname);
    if (p === "/" || p === "") p = "/index.html";
    const f = path.normalize(path.join(WWW, p));
    if (!f.startsWith(WWW) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) return new Response("Not found", { status: 404 });
    return net.fetch(pathToFileURL(f).toString());
  });
  create();
  app.on("activate", () => { if (!BrowserWindow.getAllWindows().length) create(); });
});
app.on("second-instance", () => { if (win) { if (win.isMinimized()) win.restore(); win.focus(); } });
app.on("window-all-closed", () => app.quit());

// Save a generated file (receipt image, PDF, backup) into Downloads\MozaBuying
ipcMain.on("moza:save", (e, name, mime, b64) => {
  try {
    const dir = path.join(app.getPath("downloads"), "MozaBuying");
    fs.mkdirSync(dir, { recursive: true });
    let safe = name.replace(/[^\w.\- ]+/g, "-") || "file";
    let f = path.join(dir, safe);
    if (fs.existsSync(f)) { const x = path.extname(safe); f = path.join(dir, path.basename(safe, x) + "-" + Date.now() + x); }
    fs.writeFileSync(f, Buffer.from(b64, "base64"));
    shell.showItemInFolder(f);
    e.returnValue = true;
  } catch (err) {
    try { dialog.showErrorBox("MOZA BUYING", "Could not save the file."); } catch (_) {}
    e.returnValue = false;
  }
});
ipcMain.on("moza:print", () => { if (win) win.webContents.print({ silent: false, printBackground: true }); });

// Live gold price feed, only from the allowed hosts
ipcMain.on("moza:get", async (e, id, url) => {
  let ok = false, out = "blocked";
  try {
    const u = new URL(url);
    if (u.protocol === "https:" && ALLOWED_HOSTS.includes(u.host)) {
      const ctl = new AbortController(); const t = setTimeout(() => ctl.abort(), 8000);
      const r = await net.fetch(url, { headers: { Accept: "application/json,text/html" }, signal: ctl.signal });
      clearTimeout(t);
      if (r.ok) { out = (await r.text()).slice(0, 3000000); ok = true; } else out = "HTTP " + r.status;
    }
  } catch (err) { out = (err && err.message) || "error"; }
  try { if (win) win.webContents.executeJavaScript("window.__natDone(" + id + "," + ok + "," + JSON.stringify(out) + ")"); } catch (_) {}
});
