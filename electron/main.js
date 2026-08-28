const crypto = require("crypto");
const fs = require("fs/promises");
const fsSync = require("fs");
const net = require("net");
const path = require("path");
const { spawn } = require("child_process");
const { app, BrowserWindow, ipcMain, Menu } = require("electron");

const DEFAULT_SETTINGS_PASSWORD = "sallo";

const PROGRAM_DATA_DIR = path.join(process.env.PROGRAMDATA || "C:\\ProgramData", "EtiquetasSallo");
const PROGRAM_DATA_FILE = path.join(PROGRAM_DATA_DIR, "config.json");

function userDataFile() {
  try {
    return path.join(app.getPath("userData"), "config.json");
  } catch (_error) {
    return path.join(PROGRAM_DATA_DIR, "user-config.json");
  }
}

let mainWindow;
let selectedPrinterName = "";

function hashPassword(password) {
  return crypto.createHash("sha256").update(String(password || "")).digest("hex");
}

function defaultConfig() {
  return {
    printerAddress: "",
    printerName: "",
    printerPort: 9100,
    settingsPasswordHash: hashPassword(DEFAULT_SETTINGS_PASSWORD)
  };
}

function publicConfig(config) {
  const { settingsPasswordHash, ...safeConfig } = config;
  return safeConfig;
}

async function ensureConfigDir() {
  await fs.mkdir(PROGRAM_DATA_DIR, { recursive: true });
}

async function readJsonFile(filePath) {
  try {
    const raw = await fs.readFile(filePath, "utf8");
    return JSON.parse(raw);
  } catch (_error) {
    return null;
  }
}

async function readConfig() {
  const fromProgramData = await readJsonFile(PROGRAM_DATA_FILE);
  const fromUserData = await readJsonFile(userDataFile());
  return {
    ...defaultConfig(),
    ...(fromUserData || {}),
    ...(fromProgramData || {})
  };
}

async function writeConfig(nextConfig, options = {}) {
  const current = await readConfig();
  const merged = {
    ...current,
    ...nextConfig,
    printerAddress: String(nextConfig.printerAddress ?? current.printerAddress ?? "").trim(),
    printerName: String(nextConfig.printerName ?? current.printerName ?? "").trim(),
    printerPort: Number(nextConfig.printerPort || current.printerPort || 9100),
    settingsPasswordHash: options.allowPassword && nextConfig.settingsPasswordHash
      ? nextConfig.settingsPasswordHash
      : (current.settingsPasswordHash || hashPassword(DEFAULT_SETTINGS_PASSWORD))
  };
  const body = `${JSON.stringify(merged, null, 2)}\n`;

  try {
    await ensureConfigDir();
    await fs.writeFile(PROGRAM_DATA_FILE, body, "utf8");
  } catch (_error) { }

  try {
    const userFile = userDataFile();
    await fs.mkdir(path.dirname(userFile), { recursive: true });
    await fs.writeFile(userFile, body, "utf8");
  } catch (_error) { }

  selectedPrinterName = merged.printerName;
  return merged;
}

function runPowershell(command) {
  return new Promise((resolve) => {
    const child = spawn("powershell.exe", [
      "-NoProfile",
      "-ExecutionPolicy",
      "Bypass",
      "-Command",
      command
    ], {
      windowsHide: true
    });

    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (chunk) => {
      stdout += chunk.toString();
    });
    child.stderr.on("data", (chunk) => {
      stderr += chunk.toString();
    });
    child.on("error", () => resolve("[]"));
    child.on("close", () => {
      if (!stdout.trim()) {
        resolve("[]");
        return;
      }
      resolve(stdout.trim());
    });
    setTimeout(() => {
      try { child.kill(); } catch (_error) { }
    }, 8000);
  });
}

function parseJsonArray(raw) {
  try {
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? parsed : (parsed ? [parsed] : []);
  } catch (_error) {
    return [];
  }
}

function looksLikeNetworkAddress(value) {
  const text = String(value || "").trim();
  return /^(\d{1,3}\.){3}\d{1,3}(:\d+)?$/.test(text) ||
    /^[a-z0-9-]+(\.[a-z0-9-]+)+(:\d+)?$/i.test(text);
}

function parsePrinterAddress(value, fallbackPort = 9100) {
  const raw = String(value || "").trim();
  if (!raw) {
    return { host: "", port: fallbackPort, name: "" };
  }

  const withPort = raw.match(/^([^:]+):(\d+)$/);
  if (withPort && looksLikeNetworkAddress(withPort[1])) {
    return { host: withPort[1], port: Number(withPort[2]), name: "" };
  }

  if (looksLikeNetworkAddress(raw)) {
    return { host: raw, port: fallbackPort, name: "" };
  }

  return { host: "", port: fallbackPort, name: raw };
}

async function listPrintersWithPorts() {
  const printersRaw = await runPowershell(
    "Get-CimInstance Win32_Printer | Select-Object Name, DriverName, PortName, ShareName, Default | ConvertTo-Json -Compress"
  );
  const portsRaw = await runPowershell(
    "Get-CimInstance Win32_TCPIPPrinterPort | Select-Object Name, HostAddress | ConvertTo-Json -Compress"
  );
  const printers = parseJsonArray(printersRaw);
  const ports = parseJsonArray(portsRaw);
  const hostByPort = new Map(
    ports
      .filter((port) => port.Name)
      .map((port) => [String(port.Name), String(port.HostAddress || "")])
  );

  return printers.map((printer) => ({
    name: String(printer.Name || ""),
    displayName: String(printer.Name || ""),
    driverName: String(printer.DriverName || ""),
    portName: String(printer.PortName || ""),
    hostAddress: hostByPort.get(String(printer.PortName || "")) || "",
    isDefault: Boolean(printer.Default),
    status: 0
  })).filter((printer) => printer.name);
}

async function listPrinters() {
  if (mainWindow) {
    try {
      const electronPrinters = await mainWindow.webContents.getPrintersAsync();
      const detailed = await listPrintersWithPorts();
      const extraByName = new Map(detailed.map((printer) => [printer.name, printer]));

      return electronPrinters.map((printer) => {
        const extra = extraByName.get(printer.name) || {};
        return {
          name: printer.name,
          displayName: printer.displayName || printer.name,
          isDefault: Boolean(printer.isDefault),
          status: printer.status,
          portName: extra.portName || "",
          hostAddress: extra.hostAddress || "",
          driverName: extra.driverName || ""
        };
      });
    } catch (_error) {
      return listPrintersWithPorts();
    }
  }

  return listPrintersWithPorts();
}

async function resolvePrinter(address, savedName = "") {
  const printers = await listPrinters();
  const parsed = parsePrinterAddress(address);
  const wantedName = String(parsed.name || savedName || "").trim();

  if (wantedName) {
    const exact = printers.find((printer) => printer.name === wantedName);
    if (exact) {
      return { ok: true, printer: exact, parsed, mode: "windows" };
    }
  }

  if (parsed.host) {
    const byHost = printers.find((printer) => {
      const haystack = `${printer.hostAddress} ${printer.portName} ${printer.name}`.toLowerCase();
      return haystack.includes(parsed.host.toLowerCase());
    });
    if (byHost) {
      return { ok: true, printer: byHost, parsed, mode: "windows" };
    }

    return {
      ok: true,
      printer: {
        name: parsed.host,
        displayName: `${parsed.host}:${parsed.port}`,
        hostAddress: parsed.host
      },
      parsed,
      mode: "raw"
    };
  }

  if (!printers.length) {
    return { ok: false, error: "Nenhuma impressora encontrada neste computador.", parsed, mode: "" };
  }

  const fallback = printers.find((printer) => printer.isDefault) || printers[0];
  return { ok: true, printer: fallback, parsed, mode: "windows" };
}

function sendRaw(host, port, payload) {
  return new Promise((resolve, reject) => {
    const socket = net.connect({ host, port }, () => {
      socket.write(payload, (error) => {
        if (error) {
          reject(error);
          return;
        }
        socket.end();
      });
    });
    socket.setTimeout(8000);
    socket.on("timeout", () => {
      socket.destroy();
      reject(new Error("Tempo esgotado ao falar com a impressora."));
    });
    socket.on("error", reject);
    socket.on("close", () => resolve(true));
  });
}

function nativeImageToZpl(image) {
  const { width, height } = image.getSize();
  const bgra = image.getBitmap();
  const bytesPerRow = Math.ceil(width / 8);
  const rows = [];

  for (let y = 0; y < height; y += 1) {
    const row = Buffer.alloc(bytesPerRow, 0);
    for (let x = 0; x < width; x += 1) {
      const index = (y * width + x) * 4;
      const blue = bgra[index];
      const green = bgra[index + 1];
      const red = bgra[index + 2];
      const alpha = bgra[index + 3];
      const luminance = (red * 299 + green * 587 + blue * 114) / 1000;
      if (alpha > 64 && luminance < 178) {
        row[Math.floor(x / 8)] |= 128 >> (x % 8);
      }
    }
    rows.push(row);
  }

  const data = Buffer.concat(rows);
  return `^XA^MNN^PW${width}^LL${height}^LH0,0^FO0,0^GFA,${data.length},${data.length},${bytesPerRow},${data.toString("hex")}^FS^XZ\r\n`;
}

async function printViaRawZpl(window, host, port) {
  const count = await window.webContents.executeJavaScript(
    `document.querySelectorAll(".label-page").length`
  );

  if (!count) {
    throw new Error("Nenhuma etiqueta encontrada para enviar.");
  }

  for (let index = 0; index < count; index += 1) {
    const rect = await window.webContents.executeJavaScript(`
      (() => {
        const el = document.querySelectorAll(".label-page")[${index}];
        el.scrollIntoView({ block: "center" });
        const rect = el.getBoundingClientRect();
        return {
          x: Math.max(0, Math.round(rect.x)),
          y: Math.max(0, Math.round(rect.y)),
          width: Math.round(rect.width),
          height: Math.round(rect.height)
        };
      })();
    `);
    await new Promise((resolve) => setTimeout(resolve, 80));
    const image = await window.webContents.capturePage(rect);
    const resized = image.resize({
      width: 799,
      height: 520,
      quality: "best"
    });
    await sendRaw(host, port, nativeImageToZpl(resized));
  }

  return true;
}

function formatPrintError(failureReason) {
  const reason = String(failureReason || "").trim();
  const lowerReason = reason.toLowerCase();

  if (!reason) {
    return "O Windows cancelou ou recusou a impressao. Confira se a impressora esta ligada e definida corretamente.";
  }

  if (lowerReason.includes("canceled") || lowerReason.includes("cancelled")) {
    return "A impressao foi cancelada. Confira a impressora, o papel 100 x 65 mm e tente novamente.";
  }

  return `Nao foi possivel imprimir: ${reason}`;
}

function printSilent(window, deviceName) {
  return new Promise((resolve) => {
    const printOptions = {
      silent: true,
      printBackground: true,
      landscape: true,
      deviceName: deviceName || undefined,
      pageSize: {
        width: 100000,
        height: 65000
      },
      margins: {
        marginType: "none"
      }
    };

    window.webContents.print(printOptions, (success, failureReason) => {
      resolve({
        ok: success,
        error: success ? "" : formatPrintError(failureReason)
      });
    });
  });
}

function createWindow() {
  mainWindow = new BrowserWindow({
    width: 1280,
    height: 860,
    minWidth: 980,
    minHeight: 680,
    title: "Etiquetas Sallo",
    backgroundColor: "#f4f6f8",
    autoHideMenuBar: true,
    webPreferences: {
      preload: path.join(__dirname, "preload.js"),
      contextIsolation: true,
      nodeIntegration: false
    }
  });

  Menu.setApplicationMenu(null);
  mainWindow.loadFile(path.join(__dirname, "..", "index.html"));
}

app.whenReady().then(async () => {
  try {
    await ensureConfigDir();
    const config = await readConfig();
    selectedPrinterName = config.printerName;
  } catch (_error) { }

  createWindow();

  app.on("activate", () => {
    if (BrowserWindow.getAllWindows().length === 0) {
      createWindow();
    }
  });
});

app.on("window-all-closed", () => {
  if (process.platform !== "darwin") {
    app.quit();
  }
});

ipcMain.handle("get-config", async () => publicConfig(await readConfig()));

ipcMain.handle("save-config", async (_event, config = {}) => publicConfig(await writeConfig(config)));

ipcMain.handle("settings:verify", async (_event, password) => {
  const config = await readConfig();
  const expected = config.settingsPasswordHash || hashPassword(DEFAULT_SETTINGS_PASSWORD);
  return hashPassword(password) === expected;
});

ipcMain.handle("settings:changePassword", async (_event, payload = {}) => {
  const config = await readConfig();
  const expected = config.settingsPasswordHash || hashPassword(DEFAULT_SETTINGS_PASSWORD);
  if (hashPassword(payload.current) !== expected) {
    return { ok: false, error: "Senha atual incorreta." };
  }

  const next = String(payload.next || "").trim();
  if (next.length < 4) {
    return { ok: false, error: "A nova senha precisa ter pelo menos 4 caracteres." };
  }

  await writeConfig({ settingsPasswordHash: hashPassword(next) }, { allowPassword: true });
  return { ok: true };
});

ipcMain.handle("get-printers", async () => listPrinters());

ipcMain.handle("resolve-printer", async (_event, address) => {
  const config = await readConfig();
  return resolvePrinter(address || config.printerAddress, config.printerName);
});

ipcMain.handle("print-labels", async (_event, options = {}) => {
  const window = BrowserWindow.getFocusedWindow() || mainWindow;
  if (!window) {
    return { ok: false, error: "Janela do aplicativo nao encontrada." };
  }

  const config = await readConfig();
  const address = String(options.printerAddress || config.printerAddress || "").trim();
  const resolved = await resolvePrinter(address, options.deviceName || config.printerName);

  if (!resolved.ok) {
    return { ok: false, error: resolved.error || "Impressora nao configurada." };
  }

  try {
    if (resolved.mode === "raw") {
      await printViaRawZpl(window, resolved.parsed.host, resolved.parsed.port);
      await writeConfig({
        printerAddress: address || `${resolved.parsed.host}:${resolved.parsed.port}`,
        printerName: "",
        printerPort: resolved.parsed.port
      });
      return { ok: true, error: "", mode: "raw", printer: resolved.printer.displayName };
    }

    selectedPrinterName = resolved.printer.name;
    const result = await printSilent(window, resolved.printer.name);
    if (result.ok) {
      await writeConfig({
        printerAddress: address || resolved.printer.name,
        printerName: resolved.printer.name,
        printerPort: resolved.parsed.port || 9100
      });
    }
    return { ...result, mode: "windows", printer: resolved.printer.displayName };
  } catch (error) {
    return {
      ok: false,
      error: error && error.message ? error.message : "Falha ao enviar para a impressora."
    };
  }
});

if (!fsSync.existsSync(PROGRAM_DATA_DIR)) {
  try {
    fsSync.mkdirSync(PROGRAM_DATA_DIR, { recursive: true });
  } catch (_error) { }
}
