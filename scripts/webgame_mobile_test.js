"use strict";
// Mobile-emulation smoke test: verifies the web game under a phone viewport with
// REAL touch events (not mouse-on-shared-handler), directly exercising the
// Android/iOS path. Launches headless Chromium, enables device-metrics + touch
// emulation, reloads, then checks the canvas fits, a touch press/release on the
// on-screen buttons flips the key state, and nothing throws. Saves a screenshot.
const { spawn } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const ROOT = path.resolve(__dirname, "..");
const WEB_DIR = path.join(ROOT, "experiments", "wasm-web");
const PORT = Number(process.argv[2] || 8071);
const DEBUG_PORT = Number(process.argv[3] || 9310);
const SHOT = process.argv[4] || "/tmp/mobile_view.png";

function findChrome() {
  if (process.env.CHROME && fs.existsSync(process.env.CHROME)) return process.env.CHROME;
  const base = path.join(process.env.HOME, "Library/Caches/ms-playwright");
  if (fs.existsSync(base)) {
    for (const d of fs.readdirSync(base)) {
      if (!d.startsWith("chromium_headless_shell-")) continue;
      const p = path.join(base, d, "chrome-headless-shell-mac-arm64", "chrome-headless-shell");
      if (fs.existsSync(p)) return p;
    }
  }
  return null;
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let failures = 0;
function check(name, ok, detail) {
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail ? "  (" + detail + ")" : ""}`);
  if (!ok) failures++;
}

async function main() {
  const chrome = findChrome();
  if (!chrome) { console.error("no headless Chromium found"); process.exit(1); }
  const server = spawn("python3", ["-m", "http.server", String(PORT)], { cwd: WEB_DIR, stdio: "ignore" });
  await sleep(800);
  const userData = fs.mkdtempSync("/tmp/niubee-mobile-");
  const chromeProc = spawn(chrome, [
    "--headless", "--disable-gpu", "--no-sandbox", "--remote-allow-origins=*",
    `--remote-debugging-port=${DEBUG_PORT}`, `--user-data-dir=${userData}`,
    `http://localhost:${PORT}/`,
  ], { stdio: ["ignore", "ignore", "pipe"] });
  let devtoolsPort = DEBUG_PORT;
  let stderrBuf = "";
  chromeProc.stderr.on("data", (d) => {
    stderrBuf += d.toString();
    const m = stderrBuf.match(/DevTools listening on ws:\/\/[\d.]+:(\d+)\//);
    if (m) devtoolsPort = Number(m[1]);
  });
  const cleanup = () => { try { chromeProc.kill("SIGKILL"); } catch {} try { server.kill("SIGKILL"); } catch {} try { fs.rmSync(userData, { recursive: true, force: true }); } catch {} };

  const errors = [];
  try {
    let targets = null;
    // Generous ~40s budget: Chrome cold-start on a loaded CI runner can be slow;
    // giving up early causes flaky "no page target" failures.
    for (let i = 0; i < 200; i++) {
      try { const r = await fetch(`http://127.0.0.1:${devtoolsPort}/json/list`); targets = await r.json(); if (targets.some((t) => t.type === "page")) break; } catch {}
      await sleep(200);
    }
    const page = targets && targets.find((t) => t.type === "page");
    if (!page) { console.error("no page target"); cleanup(); process.exit(1); }
    const ws = new WebSocket(page.webSocketDebuggerUrl);
    await new Promise((res, rej) => { ws.onopen = res; ws.onerror = () => rej(new Error("ws")); });
    let idc = 0; const pending = new Map();
    ws.onmessage = (ev) => {
      const m = JSON.parse(typeof ev.data === "string" ? ev.data : ev.data.toString());
      if (m.id && pending.has(m.id)) { const { res, rej } = pending.get(m.id); pending.delete(m.id); m.error ? rej(new Error(JSON.stringify(m.error))) : res(m.result); }
      else if (m.method === "Runtime.exceptionThrown") errors.push(m.params.exceptionDetails?.exception?.description || "exc");
      else if (m.method === "Log.entryAdded" && m.params.entry.level === "error") errors.push(m.params.entry.text);
    };
    const send = (method, params = {}) => new Promise((res, rej) => { const id = ++idc; pending.set(id, { res, rej }); ws.send(JSON.stringify({ id, method, params })); });
    const evaluate = async (expression, awaitPromise = false) => {
      const r = await send("Runtime.evaluate", { expression, returnByValue: true, awaitPromise });
      if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || "eval error");
      return r.result.value;
    };
    await send("Page.enable"); await send("Runtime.enable"); await send("Log.enable");

    // Phone viewport + touch emulation, then reload so layout reflows.
    await send("Emulation.setDeviceMetricsOverride", { width: 390, height: 844, deviceScaleFactor: 2, mobile: true, screenWidth: 390, screenHeight: 844 });
    await send("Emulation.setTouchEmulationEnabled", { enabled: true, maxTouchPoints: 5 });
    await send("Page.reload");

    let status = "";
    const deadline = Date.now() + 20000;
    while (Date.now() < deadline) {
      status = await evaluate("window.__niubee ? window.__niubee.status : ''").catch(() => "");
      if (typeof status === "string" && status.startsWith("Running:")) break;
      await sleep(200);
    }
    check("page runs under mobile emulation", typeof status === "string" && status.startsWith("Running:"), String(status).slice(0, 30));

    const vp = await evaluate("window.innerWidth + 'x' + window.innerHeight");
    const touchCapable = await evaluate("('ontouchstart' in window) || navigator.maxTouchPoints > 0");
    check("mobile viewport + touch capability active", touchCapable === true, `viewport=${vp} touch=${touchCapable}`);

    const cv = await evaluate("(() => { const c = document.getElementById('screen'); const r = c.getBoundingClientRect(); return { w: Math.round(r.width), right: Math.round(r.right) }; })()");
    check("canvas fits the phone viewport", cv.right <= 391, JSON.stringify(cv));

    // Real touch press/release on the right button.
    const c = await evaluate("(() => { const r = document.getElementById('btn-right').getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()");
    await send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: c.x, y: c.y, id: 1 }] });
    await sleep(150);
    const during = await evaluate("window.__niubee.keys.right");
    await send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
    await sleep(150);
    const after = await evaluate("window.__niubee.keys.right");
    check("real touch press/release drives right button", during === 1 && after === 0, `pressed=${during} released=${after}`);

    const shot = await send("Page.captureScreenshot", { format: "png" });
    fs.writeFileSync(SHOT, Buffer.from(shot.data, "base64"));
    check("no console errors / exceptions under mobile", errors.length === 0, errors.slice(0, 1).join(" "));

    ws.close();
  } catch (e) {
    console.error("test error:", e.message || e);
    failures++;
  } finally {
    cleanup();
  }
  console.log(failures === 0 ? `\nMOBILE TEST PASSED (screenshot: ${SHOT})` : `\n${failures} MOBILE CHECK(S) FAILED`);
  process.exit(failures === 0 ? 0 : 1);
}
main();