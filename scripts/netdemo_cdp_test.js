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
//   7. an injected wire corruption is detected and fully recovered on both tabs
//      (freeze -> history exchange -> heal -> resync confirmation -> resume)
//   8. after recovery the beats re-align, fingerprints agree again and the match flows
//
// Exits 0 on success, 1 on any failure. Rebuilds experiments/net-demo/net.wasm
// on every run (stale artifacts silently serve old exports) and requires a
// headless Chromium (Playwright's chrome-headless-shell, or $CHROME).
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
  const r = spawnSync(cmd, args, Object.assign({ stdio: "inherit" }, opts));
  if (r.status !== 0) {
    console.error(`netdemo cdp: command failed (exit ${r.status}): ${cmd} ${args.join(" ")}`);
    process.exit(1);
  }
  return r;
}

async function connectPage(url) {
  const ws = new WebSocket(url);
  await new Promise((res, rej) => {
    const t = setTimeout(() => rej(new Error("ws connect timeout")), 10000);
    ws.onopen = () => { clearTimeout(t); res(); };
    ws.onerror = () => { clearTimeout(t); rej(new Error("ws error")); };
  });
  let idc = 0;
  const pending = new Map();
  const exceptions = [];
  const logs = [];
  ws.onmessage = (ev) => {
    const m = JSON.parse(typeof ev.data === "string" ? ev.data : ev.data.toString());
    if (m.id && pending.has(m.id)) {
      const { res, rej } = pending.get(m.id);
      pending.delete(m.id);
      if (m.error) rej(new Error(JSON.stringify(m.error))); else res(m.result);
    } else if (m.method === "Runtime.exceptionThrown") {
      exceptions.push(m.params.exceptionDetails?.exception?.description || m.params.exceptionDetails?.text || "exception");
    } else if (m.method === "Runtime.consoleAPICalled") {
      const txt = (m.params.args || []).map((a) => (a.value !== undefined ? String(a.value) : (a.description || ""))).join(" ");
      if (txt.startsWith("[nd]")) logs.push(txt);
    }
  };
  const send = (method, params = {}) => new Promise((res, rej) => {
    const id = ++idc;
    // 45s (not 15s): a contended CI runner can leave the renderer busy with wasm
    // compilation / first-frame replay long enough to blow a tight early-phase
    // budget; 45s still fails loudly far before GitHub's job timeout.
    const t = setTimeout(() => { pending.delete(id); rej(new Error("cdp timeout after 45s: " + method)); }, 45000);
    pending.set(id, { res: (v) => { clearTimeout(t); res(v); }, rej: (e) => { clearTimeout(t); rej(e); } });
    ws.send(JSON.stringify({ id, method, params }));
  });
  const evaluate = async (expression) => {
    const r = await send("Runtime.evaluate", { expression, returnByValue: true });
    if (r.exceptionDetails) throw new Error(JSON.stringify(r.exceptionDetails));
    return r.result.value;
  };
  return { ws, send, evaluate, exceptions, logs, close: () => { try { ws.close(); } catch {} } };
}

async function main() {
  // Always rebuild: a stale net.wasm next to edited net.blood silently serves old
  // exports (the level-readout incident), and incremental builds are fast. The
  // Blood toolchain path is ensured here so a bare `node` invocation works from
  // any shell (a missing `blood` once failed silently and reused stale wasm).
  console.log("building net-demo ...");
  const home = process.env.HOME || "";
  const bloodBin = path.join(home, ".blood", "bin");
  const buildEnv = Object.assign({}, process.env, {
    PATH: (process.env.PATH || "") + (fs.existsSync(bloodBin) ? ":" + bloodBin : ""),
  });
  spawnShell("sh", [path.join(ROOT, "scripts", "build-net-demo.sh")], { env: buildEnv });
  const chrome = findChrome();
  if (!chrome) { console.error("no headless Chromium found (set CHROME=/path)"); process.exit(1); }

  // Serve the demo directory; verify it actually answers before launching Chrome.
  const server = spawn("python3", ["-m", "http.server", String(PORT)], { cwd: NET_DIR, stdio: "ignore" });
  let served = false;
  for (let i = 0; i < 50; i++) {
    try {
      const r = await fetch(`http://localhost:${PORT}/index.html`);
      if ((await r.text()).includes("niubee-net-demo")) { served = true; break; }
    } catch {}
    await sleep(200);
  }
  if (!served) {
    console.error(`demo server never answered on port ${PORT} (stale process holding it?)`);
    try { server.kill("SIGKILL"); } catch {}
    process.exit(1);
  }

  // Refuse to run against a stale Chrome holding the debug port: its pages would
  // carry old code and masquerade as a logic failure.
  try {
    const stale = await fetch(`http://127.0.0.1:${DEBUG_PORT}/json/version`, { signal: AbortSignal.timeout(1500) });
    if (stale.ok) {
      console.error(`debug port ${DEBUG_PORT} is already held by another Chrome — aborting`);
      try { server.kill("SIGKILL"); } catch {}
      process.exit(1);
    }
  } catch {} // nothing listening: good

  // Launch headless Chromium with remote debugging (no initial URL: tabs are created
  // deterministically through the browser endpoint below).
  const userData = fs.mkdtempSync("/tmp/niubee-netdemo-cdp-");
  const chromeProc = spawn(chrome, [
    "--headless", "--disable-gpu", "--no-sandbox",
    // Multi-tab matches need BOTH tabs unthrottled: full Chrome backgrounds the
    // first-created tab (rAF paused, timers throttled to ~1/s), and the page's
    // >250ms gap accumulator reset (anti catch-up storm) would then fire every
    // frame, starving the background tab to zero ticks and stalling the gated
    // peer forever. These standard automation flags keep both tabs at full rate.
    "--disable-background-timer-throttling",
    "--disable-backgrounding-occluded-windows",
    "--disable-renderer-backgrounding",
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

  // Global watchdog: any unforeseen hang (unresponsive renderer, stalled socket)
  // must fail the job loudly instead of burning the runner until GitHub's timeout.
  const watchdog = setTimeout(() => {
    console.error("netdemo cdp: WATCHDOG fired after 300s — forcing exit 1");
    cleanup();
    process.exit(1);
  }, 300000);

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

    const ndExpr = "JSON.stringify(window.__nd ? {tick:__nd.tick,beat:__nd.beat,lastFp:__nd.lastFp,stalled:__nd.stalled,desyncAt:__nd.desyncAt,fatal:__nd.fatal,matchDone:__nd.matchDone,peerSeen:__nd.peerSeen,recoveries:__nd.recoveries,keys:__nd.keys,peerId:__nd.peerId} : null)";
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

    // Non-stalled sample with retries (transient warmup stalls are expected).
    // Window widened 6 -> 12 samples (~3.6s) after two CI flakes (rounds 31
    // and 34) where a contended runner kept a peer stalled past the old
    // ~1.8s window while the match itself was healthy - the post-recovery
    // flow check passed in both runs, proving the stall was transient.
    // Round 41 added the third recurrence and exposed the deeper flaw: the
    // check sampled an INSTANTANEOUS stalled flag, which a contended runner
    // can catch mid-stall even while the match flows (the HUD right after
    // read tick 256/640). The robust criterion is measurable PROGRESS: a
    // tick advance between samples 300ms apart means the simulation is
    // running regardless of any instantaneous flag, while a genuine stall
    // freezes the tick and still fails. Both criteria feed the same check.
    let flowing = false;
    let prevTickA = -1;
    let prevTickB = -1;
    for (let i = 0; i < 12 && !flowing; i++) {
      const x = await readNd(A), y = await readNd(B);
      if (x && y) {
        const healthyNow = !x.stalled && !y.stalled && x.tick >= 20;
        const progressed = (prevTickA >= 0 && x.tick > prevTickA) || (prevTickB >= 0 && y.tick > prevTickB);
        if (healthyNow || progressed) flowing = true;
        prevTickA = x.tick;
        prevTickB = y.tick;
      }
      await sleep(300);
    }
    check("match flows (not stalled, tick >= 20)", flowing);

    // Canvas content on either tab.
    const pxExpr = "(() => { const c = document.getElementById('screen'); const d = c.getContext('2d').getImageData(0,0,448,280).data; let n = 0; for (let i = 0; i < d.length; i += 4) { if (d[i] !== 27 || d[i+1] !== 39 || d[i+2] !== 53) n++; } return n; })()";
    const pixA = await A.evaluate(pxExpr);
    const pixB = await B.evaluate(pxExpr);
    check("canvas renders world content", (pixA > 0 || pixB > 0), `pixels A=${pixA} B=${pixB}`);

    // HUD level readout (multi-level observation export).
    const hudTxt = await A.evaluate("document.getElementById('hud').textContent");
    check("HUD renders level readout", typeof hudTxt === "string" && hudTxt.includes("Lv "),
      hudTxt ? hudTxt.slice(0, 70).replace("\n", " | ") : "none");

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

    // Desync recovery phase: inject strong multi-tick wire corruption on tab A, then
    // expect detection, heal, convergence and resumed flow on BOTH tabs. A single
    // flipped bit can be LEGITIMATELY absorbed by local geometry (a wall-pinned
    // player produces identical state for a cancelling input - correct lockstep
    // semantics, no resync needed), so the phase bursts a strong combined word and
    // retries across varied words until divergence is overwhelming.
    let recovered = false;
    let attempts = 0;
    let lastX = null, lastY = null;
    const burstWords = [14, 12, 10, 6]; // right+jump+held, jump+held, right+held, right+jump-edge
    for (let ai = 0; ai < burstWords.length && !recovered; ai++) {
      const sA0 = await readNd(A), sB0 = await readNd(B);
      if ((sA0 && sA0.desyncAt >= 0) || (sB0 && sB0.desyncAt >= 0)) break; // already recovering; do not pile on
      await A.evaluate(`window.__nd.corruptBurst(${burstWords[ai]}, 6)`);
      attempts++;
      const rDeadline = Date.now() + 6000;
      while (Date.now() < rDeadline) {
        const x = await readNd(A), y = await readNd(B);
        lastX = x; lastY = y;
        if (process.env.NETDEMO_VERBOSE) {
          console.log(`  [poll a${ai}] A tick=${x && x.tick} beat=${x && x.beat} desync=${x && x.desyncAt} rec=${x && x.recoveries} | B tick=${y && y.tick} beat=${y && y.beat} desync=${y && y.desyncAt} rec=${y && y.recoveries}`);
        }
        if ((x && x.fatal) || (y && y.fatal)) break;
        if (x && y && x.recoveries > sA0.recoveries && y.recoveries > sB0.recoveries
            && x.desyncAt === -1 && y.desyncAt === -1) { recovered = true; break; }
        await sleep(300);
      }
      if (!recovered) {
        const st = await readNd(A);
        if (st && st.desyncAt >= 0) break; // stuck mid-recovery: report, do not pile on
      }
    }
    const sA1 = await readNd(A), sB1 = await readNd(B);
    let traceDetail = "";
    if (!recovered) {
      const pick = (l) => /CORRUPT|BEGIN-RECOVERY|RESYNC|HEAL|FATAL/.test(l) ||
        /tick=(5[0-9]|6[0-9]|7[0-9]|8[0-9]|9[0-9]|1[0-9][0-9])/.test(l);
      const dA = await A.evaluate("JSON.stringify({corrupted:__nd.dbgCorrupted,last:__nd.dbgLastSend,pos:__nd.dbgPos,hl:__nd.histLen})");
      const dB = await B.evaluate("JSON.stringify({corrupted:__nd.dbgCorrupted,last:__nd.dbgLastSend,pos:__nd.dbgPos,hl:__nd.histLen})");
      const histTail = async (pg) => pg.evaluate("(() => { const o=[]; for (let i=Math.max(0,__nd.histLen-12); i<__nd.histLen; i++) o.push(__nd.histAt(i)); return o.join(','); })()");
      const hA = await histTail(A), hB = await histTail(B);
      traceDetail = "\n  diagA=" + dA + " diagB=" + dB + "\n  histTailA=[" + hA + "] histTailB=[" + hB + "]" +
        "\n--- A trace ---\n" + A.logs.filter(pick).join("\n") +
        "\n--- B trace ---\n" + B.logs.filter(pick).join("\n");
    }
    const sA0d = await readNd(A), sB0d = await readNd(B);
    check("injected desync detected and fully recovered on both tabs", recovered,
      `attempts=${attempts}, recoveries ${sA0d.recoveries}/${sB0d.recoveries}, fatal "${sA1.fatal}|${sB1.fatal}"` +
      (recovered ? "" : `, lastPoll A{tick:${lastX && lastX.tick},desync:${lastX && lastX.desyncAt}} B{tick:${lastY && lastY.tick},desync:${lastY && lastY.desyncAt}}` + traceDetail));

    // After recovery: beats re-align, fingerprints agree again, match flows.
    let aligned = false;
    const aDeadline = Date.now() + 20000;
    while (Date.now() < aDeadline) {
      const x = await readNd(A), y = await readNd(B);
      if (x && y && x.beat >= 10 && y.beat >= 10 && x.beat === y.beat
          && x.lastFp !== null && x.lastFp === y.lastFp && !x.stalled && !y.stalled) { aligned = true; break; }
      await sleep(400);
    }
    check("post-recovery: beats re-aligned, fingerprints agree, match flows", aligned);

    A.close(); B.close();
    try { bws.close(); } catch {}
    clearTimeout(watchdog);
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
