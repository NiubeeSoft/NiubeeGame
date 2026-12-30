#!/usr/bin/env node
// Headless two-tab verification of the NiubeeGame net-demo lockstep page.
//
// Drives a real headless Chromium over the Chrome DevTools Protocol (Node's built-in
// WebSocket + fetch, no npm dependencies), opening TWO tabs of the demo page so the
// BroadcastChannel relay connects a genuine two-peer match. Asserts the lockstep loop
// actually works end-to-end in a browser — not just that the page loads:
//
//   1. both tabs boot without JS exceptions and see each other (HELLO exchange)
//   2. the match progresses: both tabs reach and agree on a beat tick (>= 10)
//   3. fingerprints agree: at the shared beat both tabs report the same world
//      fingerprint (deterministic mirrored simulation over the relay)
//   4. the run stays clean: no desync recovery, no fatal state, not stalled
//   5. the canvas renders world content (non-background pixels)
//   6. the real keyboard path works: dispatched ArrowRight flips the page key state
//
// Exits 0 on success, 1 on any failure. Requires experiments/net-demo/net.wasm
// (built automatically if missing) and a headless Chromium (Playwright's
// chrome-headless-shell, or $CHROME).
//
//   node scripts/netdemo_cdp_test.js [port] [debugPort]
"use strict";
const { spawn } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const ROOT = path.resolve(__dirname, "..");
const NET_DIR = path.join(ROOT, "experiments", "net-demo");
const PORT = Number(process.argv[2] || 8098);
const DEBUG_PORT = Number(process.argv[3] || 9334);
const TIMEOUT_MS = 30000;

function findChrome() {
  if (process.env.CHROME && fs.existsSync(process.env.CHROME)) return process.env.CHROME;
  const base = path.join(process.env.HOME, "Library/Caches/ms-playwright");
  if (fs.existsSync(base)) {
    for (const d of fs.readdirSync(base)) {
      if (!d.startsWith("chromium_headless_shell-")) continue;
      for (const sub of fs.readdirSync(path.join(base, d))) {
        const p = path.join(base, d, sub, "chrome-headless-shell");
        if (fs.existsSync(p)) return p;
      }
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

function spawnShell(cmd, args, opts) {
  const { spawnSync } = require("node:child_process");
  return spawnSync(cmd, args, Object.assign({ stdio: "inherit" }, opts));
}

async function connectPage(url) {
  const ws = new WebSocket(url);
  await new Promise((res, rej) => { ws.onopen = res; ws.onerror = () => rej(new Error("ws error")); });
  let idc = 0;
  const pending = new Map();
  const exceptions = [];
  ws.onmessage = (ev) => {
    const m = JSON.parse(typeof ev.data === "string" ? ev.data : ev.data.toString());
    if (m.id && pending.has(m.id)) {
      const { res, rej } = pending.get(m.id);
      pending.delete(m.id);
      if (m.error) rej(new Error(JSON.stringify(m.error))); else res(m.result);
    } else if (m.method === "Runtime.exceptionThrown") {
      exceptions.push(m.params.exceptionDetails?.exception?.description || m.params.exceptionDetails?.text || "exception");
    }
  };
  const send = (method, params = {}) => new Promise((res, rej) => {
    const id = ++idc;
    pending.set(id, { res, rej });
    ws.send(JSON.stringify({ id, method, params }));
  });
  const evaluate = async (expression) => {
    const r = await send("Runtime.evaluate", { expression, returnByValue: true });
    if (r.exceptionDetails) throw new Error(JSON.stringify(r.exceptionDetails));
    return r.result.value;
  };
  return { ws, send, evaluate, exceptions, close: () => { try { ws.close(); } catch {} } };
}

async function main() {
  // Ensure the wasm module exists.
  const wasmPath = path.join(NET_DIR, "net.wasm");
  if (!fs.existsSync(wasmPath)) {
    console.log("net.wasm missing — building ...");
    spawnShell("sh", [path.join(ROOT, "scripts", "build-net-demo.sh")]);
  }
  const chrome = findChrome();
  if (!chrome) { console.error("no headless Chromium found (set CHROME=/path)"); process.exit(1); }

  // Serve the demo directory.
  const server = spawn("python3", ["-m", "http.server", String(PORT)], { cwd: NET_DIR, stdio: "ignore" });
  await sleep(800);

  // Launch headless Chromium with remote debugging (no initial URL: tabs are created
  // deterministically through the browser endpoint below).
  const userData = fs.mkdtempSync("/tmp/niubee-netdemo-cdp-");
  const chromeProc = spawn(chrome, [
    "--headless", "--disable-gpu", "--no-sandbox",
    "--remote-allow-origins=*",
    `--remote-debugging-port=${DEBUG_PORT}`,
    `--user-data-dir=${userData}`,
    "about:blank",
  ], { stdio: ["ignore", "ignore", "pipe"] });

  let devtoolsPort = DEBUG_PORT;
  let stderrBuf = "";
  chromeProc.stderr.on("data", (d) => {
    stderrBuf += d.toString();
    const m = stderrBuf.match(/DevTools listening on ws:\/\/[\d.]+:(\d+)\//);
    if (m) devtoolsPort = Number(m[1]);
  });

  const cleanup = () => {
    try { chromeProc.kill("SIGKILL"); } catch {}
    try { server.kill("SIGKILL"); } catch {}
    try { fs.rmSync(userData, { recursive: true, force: true }); } catch {}
  };

  try {
    // Wait for the DevTools HTTP endpoint.
    let ver = null;
    for (let i = 0; i < 200; i++) {
      try {
        const r = await fetch(`http://127.0.0.1:${devtoolsPort}/json/version`);
        ver = await r.json();
        if (ver && ver.webSocketDebuggerUrl) break;
      } catch {}
      await sleep(200);
    }
    if (!ver) { console.error("DevTools endpoint never came up"); cleanup(); process.exit(1); }

    // Browser-level connection: create two tabs of the demo page.
    const bws = new WebSocket(ver.webSocketDebuggerUrl);
    await new Promise((res, rej) => { bws.onopen = res; bws.onerror = () => rej(new Error("browser ws error")); });
    let bid = 0;
    const bpending = new Map();
    bws.onmessage = (ev) => {
      const m = JSON.parse(typeof ev.data === "string" ? ev.data : ev.data.toString());
      if (m.id && bpending.has(m.id)) {
        const { res, rej } = bpending.get(m.id);
        bpending.delete(m.id);
        if (m.error) rej(new Error(JSON.stringify(m.error))); else res(m.result);
      }
    };
    const bsend = (method, params = {}) => new Promise((res, rej) => {
      const id = ++bid;
      bpending.set(id, { res, rej });
      bws.send(JSON.stringify({ id, method, params }));
    });

    const url = `http://localhost:${PORT}/`;
    const t1 = await bsend("Target.createTarget", { url });
    const t2 = await bsend("Target.createTarget", { url });
    let list = [];
    for (let i = 0; i < 50; i++) {
      list = await (await fetch(`http://127.0.0.1:${devtoolsPort}/json/list`)).json();
      if (list.some((t) => t.id === t1.targetId) && list.some((t) => t.id === t2.targetId)) break;
      await sleep(200);
    }
    const p1 = list.find((t) => t.id === t1.targetId);
    const p2 = list.find((t) => t.id === t2.targetId);
    if (!p1 || !p2) { console.error("could not find both page targets"); cleanup(); process.exit(1); }

    const A = await connectPage(p1.webSocketDebuggerUrl);
    const B = await connectPage(p2.webSocketDebuggerUrl);
    await A.send("Runtime.enable");
    await B.send("Runtime.enable");

    const ndExpr = "JSON.stringify(window.__nd ? {tick:__nd.tick,beat:__nd.beat,lastFp:__nd.lastFp,stalled:__nd.stalled,desyncAt:__nd.desyncAt,fatal:__nd.fatal,matchDone:__nd.matchDone,peerSeen:__nd.peerSeen,keys:__nd.keys,peerId:__nd.peerId} : null)";
    const readNd = async (page) => {
      const raw = await page.evaluate(ndExpr);
      return raw ? JSON.parse(raw) : null;
    };

    // Poll until both tabs agree on a beat tick (or timeout).
    let sA = null, sB = null;
    const deadline = Date.now() + TIMEOUT_MS;
    while (Date.now() < deadline) {
      sA = await readNd(A);
      sB = await readNd(B);
      if (sA && sB && sA.beat >= 10 && sB.beat >= 10 && sA.beat === sB.beat) break;
      await sleep(400);
    }

    check("both tabs booted without JS exceptions", A.exceptions.length === 0 && B.exceptions.length === 0,
      A.exceptions.concat(B.exceptions).join("; ").slice(0, 200));
    check("peers discovered each other (HELLO)", !!(sA && sA.peerSeen) && !!(sB && sB.peerSeen),
      sA && sB ? `ids ${sA.peerId}/${sB.peerId}` : "no state");
    check("match progressed to a shared beat (>= 10)", !!(sA && sB && sA.beat >= 10 && sB.beat >= 10 && sA.beat === sB.beat),
      sA && sB ? `beats ${sA.beat}/${sB.beat}, ticks ${sA.tick}/${sB.tick}` : "no state");
    check("fingerprints agree at the shared beat", !!(sA && sB && sA.lastFp && sA.lastFp === sB.lastFp),
      sA && sB ? `${sA.lastFp} vs ${sB.lastFp}` : "no state");
    check("clean run: no desync, no fatal", !!(sA && sB && sA.desyncAt === -1 && sB.desyncAt === -1 && !sA.fatal && !sB.fatal),
      sA && sB ? `desync ${sA.desyncAt}/${sB.desyncAt}, fatal "${sA.fatal}|${sB.fatal}"` : "no state");

    // Non-stalled sample with a few retries (transient warmup stalls are expected).
    let flowing = false;
    for (let i = 0; i < 6 && !flowing; i++) {
      const x = await readNd(A), y = await readNd(B);
      if (x && y && !x.stalled && !y.stalled && x.tick >= 20) flowing = true;
      await sleep(300);
    }
    check("match flows (not stalled, tick >= 20)", flowing);

    // Canvas content on either tab.
    const pxExpr = "(() => { const c = document.getElementById('screen'); const d = c.getContext('2d').getImageData(0,0,448,280).data; let n = 0; for (let i = 0; i < d.length; i += 4) { if (d[i] !== 27 || d[i+1] !== 39 || d[i+2] !== 53) n++; } return n; })()";
    const pixA = await A.evaluate(pxExpr);
    const pixB = await B.evaluate(pxExpr);
    check("canvas renders world content", (pixA > 0 || pixB > 0), `pixels A=${pixA} B=${pixB}`);

    // Real keyboard path on tab A: dispatched ArrowRight must flip the page key state.
    await A.send("Input.dispatchKeyEvent", { type: "keyDown", code: "ArrowRight", key: "ArrowRight", windowsVirtualKeyCode: 39, nativeVirtualKeyCode: 39 });
    await sleep(150);
    let kA = await readNd(A);
    const downOk = !!(kA && kA.keys.right === true);
    await A.send("Input.dispatchKeyEvent", { type: "keyUp", code: "ArrowRight", key: "ArrowRight", windowsVirtualKeyCode: 39, nativeVirtualKeyCode: 39 });
    await sleep(150);
    kA = await readNd(A);
    check("keyboard path: ArrowRight down/up flips key state", downOk && !!(kA && kA.keys.right === false),
      `down=${downOk}`);

    A.close(); B.close();
    try { bws.close(); } catch {}
    cleanup();
    console.log(failures === 0 ? "netdemo cdp: all checks green" : `netdemo cdp: ${failures} failure(s)`);
    process.exit(failures === 0 ? 0 : 1);
  } catch (e) {
    console.error("ERR " + e);
    cleanup();
    process.exit(1);
  }
}

main();
