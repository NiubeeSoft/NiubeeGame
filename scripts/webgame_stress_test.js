#!/usr/bin/env node
// Robustness / stress test for the NiubeeGame WASM web game.
//
// Complements webgame_cdp_test.js (which checks functional correctness) by
// hammering the game the way an impatient or edge-case user might, and watching
// for crashes, console errors, blocked-API noise, and broken assets. Driven over
// the Chrome DevTools Protocol with Node's built-in WebSocket/fetch (no deps).
//
//   node scripts/webgame_stress_test.js [port] [debugPort]
//
// Checks:
//   1. page loads and reaches the running state
//   2. all runtime assets serve (web.wasm, manifest.json, icon.svg, audio-worklet.js) - no 404s
//   3. rapid "New Level" spam doesn't break the loop
//   4. holding left+right simultaneously keeps state sane
//   5. a sustained jump hold advances the simulation without error
//   6. rapid key mashing (thousands of events) is handled
//   7. rapid SFX synthesis (wasm) throws nothing
//   8. no uncaught exceptions and no blocked navigator.vibrate console errors
//
// Exits 0 on success, 1 on any failure.
"use strict";
const { spawn } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const ROOT = path.resolve(__dirname, "..");
const WEB_DIR = path.join(ROOT, "experiments", "wasm-web");
const PORT = Number(process.argv[2] || 8079);
const DEBUG_PORT = Number(process.argv[3] || 9318);
const TIMEOUT_MS = 20000;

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
  if (!chrome) { console.error("no headless Chromium found (set CHROME=/path)"); process.exit(1); }

  const server = spawn("python3", ["-m", "http.server", String(PORT)], { cwd: WEB_DIR, stdio: "ignore" });
  await sleep(800);

  const userData = fs.mkdtempSync("/tmp/niubee-stress-");
  const chromeProc = spawn(chrome, [
    "--headless", "--disable-gpu", "--no-sandbox",
    "--remote-allow-origins=*",
    `--remote-debugging-port=${DEBUG_PORT}`,
    `--user-data-dir=${userData}`,
    `http://localhost:${PORT}/`,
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

  const exceptions = [];
  const consoleErrors = [];
  try {
    let targets = null;
    // Generous ~40s budget: Chrome cold-start on a loaded CI runner can be slow;
    // giving up early causes flaky "no page target" failures.
    for (let i = 0; i < 200; i++) {
      try {
        const r = await fetch(`http://127.0.0.1:${devtoolsPort}/json/list`);
        targets = await r.json();
        if (targets.some((t) => t.type === "page")) break;
      } catch {}
      await sleep(200);
    }
    const page = targets && targets.find((t) => t.type === "page");
    if (!page) { console.error("no page target"); cleanup(); process.exit(1); }

    const ws = new WebSocket(page.webSocketDebuggerUrl);
    await new Promise((res, rej) => { ws.onopen = res; ws.onerror = () => rej(new Error("ws error")); });

    let idc = 0;
    const pending = new Map();
    ws.onmessage = (ev) => {
      const m = JSON.parse(typeof ev.data === "string" ? ev.data : ev.data.toString());
      if (m.id && pending.has(m.id)) {
        const { res, rej } = pending.get(m.id);
        pending.delete(m.id);
        if (m.error) rej(new Error(JSON.stringify(m.error))); else res(m.result);
      } else if (m.method === "Runtime.exceptionThrown") {
        exceptions.push(m.params.exceptionDetails?.exception?.description || m.params.exceptionDetails?.text || "exception");
      } else if (m.method === "Log.entryAdded" && (m.params.entry.level === "error" || m.params.entry.level === "warning")) {
        consoleErrors.push(m.params.entry.text);
      }
    };
    const send = (method, params = {}) => new Promise((res, rej) => {
      const id = ++idc;
      pending.set(id, { res, rej });
      ws.send(JSON.stringify({ id, method, params }));
    });
    const evaluate = async (expression, awaitPromise = false) => {
      const r = await send("Runtime.evaluate", { expression, returnByValue: true, awaitPromise });
      if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || "eval error");
      return r.result.value;
    };
    const key = (code, vk, type) => send("Input.dispatchKeyEvent", {
      type, code, key: code === "Space" ? " " : code,
      windowsVirtualKeyCode: vk, nativeVirtualKeyCode: vk,
    });

    await send("Page.enable");
    await send("Runtime.enable");
    await send("Log.enable");

    // 1. Reaches running state.
    let status = "";
    const deadline = Date.now() + TIMEOUT_MS;
    while (Date.now() < deadline) {
      status = await evaluate("window.__niubee ? window.__niubee.status : ''").catch(() => "");
      if (typeof status === "string" && status.startsWith("Running:")) break;
      await sleep(200);
    }
    check("page reaches running state", typeof status === "string" && status.startsWith("Running:"), String(status).slice(0, 40));

    // 2. Assets serve (no 404s / empty responses).
    const assets = await evaluate(`(async () => {
      const out = {};
      for (const u of ["web.wasm", "manifest.json", "icon.svg", "audio-worklet.js"]) {
        try { const r = await fetch(u); const b = await r.arrayBuffer(); out[u] = { status: r.status, bytes: b.byteLength }; }
        catch (e) { out[u] = { status: -1, bytes: 0 }; }
      }
      return out;
    })()`, true);
    const assetsOk = assets["web.wasm"].status === 200 && assets["web.wasm"].bytes > 1000
      && assets["manifest.json"].status === 200 && assets["manifest.json"].bytes > 0
      && assets["icon.svg"].status === 200 && assets["icon.svg"].bytes > 0
      && assets["audio-worklet.js"].status === 200 && assets["audio-worklet.js"].bytes > 100;
    check("all runtime assets serve (no 404)", assetsOk, JSON.stringify(assets));

    // 3. Rapid New Level spam.
    for (let i = 0; i < 10; i++) { await evaluate("document.getElementById('btn-new').click()"); await sleep(40); }
    await sleep(250);
    check("still running after rapid New Level spam", String(await evaluate("window.__niubee.status")).startsWith("Running:"), "");

    // 4. Simultaneous left + right.
    await key("ArrowLeft", 37, "keyDown");
    await key("ArrowRight", 39, "keyDown");
    await sleep(700);
    const kBoth = await evaluate("window.__niubee.keys");
    check("simultaneous left+right keeps state sane", kBoth.left === 1 && kBoth.right === 1, JSON.stringify(kBoth));
    await key("ArrowLeft", 37, "keyUp");
    await key("ArrowRight", 39, "keyUp");

    // 5. Sustained jump hold.
    const tickBefore = await evaluate("window.__niubee.tick");
    await key("Space", 32, "keyDown");
    await sleep(1000);
    const tickAfter = await evaluate("window.__niubee.tick");
    check("sustained jump advances simulation", tickAfter > tickBefore, `tick ${tickBefore} -> ${tickAfter}`);
    await key("Space", 32, "keyUp");

    // 6. Rapid key mashing.
    const t0 = Date.now();
    let n = 0;
    while (Date.now() - t0 < 800) {
      const c = ["ArrowLeft", "ArrowRight", "Space"][n % 3];
      const vk = c === "Space" ? 32 : c === "ArrowLeft" ? 37 : 39;
      await key(c, vk, n % 2 ? "keyDown" : "keyUp");
      n++;
    }
    await sleep(250);
    check("handles rapid key mashing", String(await evaluate("window.__niubee.status")).startsWith("Running:"), `${n} events`);

    // 7. Rapid SFX synthesis (wasm) throws nothing.
    const sfxErr = await evaluate(`(() => {
      try { for (let i = 0; i < 50; i++) window.__niubee.sfxBytes(i % 4); return "ok"; }
      catch (e) { return "err: " + e; }
    })()`);
    check("rapid SFX synthesis throws nothing", sfxErr === "ok", String(sfxErr));

    // 8. No uncaught exceptions; no blocked-vibrate console noise.
    check("no uncaught JS exceptions", exceptions.length === 0, exceptions.slice(0, 1).join(" "));
    const vibrateNoise = consoleErrors.filter((e) => /vibrate/i.test(e));
    check("no blocked navigator.vibrate console errors", vibrateNoise.length === 0, `${vibrateNoise.length} blocked-call messages`);

    ws.close();
  } catch (e) {
    console.error("test error:", e.message || e);
    failures++;
  } finally {
    cleanup();
  }

  console.log(failures === 0 ? "\nSTRESS TEST PASSED" : `\n${failures} STRESS CHECK(S) FAILED`);
  process.exit(failures === 0 ? 0 : 1);
}

main();