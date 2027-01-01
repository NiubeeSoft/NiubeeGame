#!/usr/bin/env node
// Interactive browser verification of the NiubeeGame WASM web game.
//
// Drives a real headless Chromium over the Chrome DevTools Protocol (using Node's
// built-in WebSocket + fetch, no npm dependencies) and asserts the game actually
// responds to input through its real event handlers — not just that it renders.
//
//   node scripts/webgame_cdp_test.js [port] [debugPort]
//
// Checks:
//   1. page loads, wasm instantiates, status reaches "Running:" (no JS error)
//   2. the requestAnimationFrame loop advances `tick`
//   3. the canvas has rendered content (non-background pixels)
//   4. HUD shows the expected "Orbs: x/y" format
//   5. dispatching ArrowRight / ArrowLeft / Space key events flips the game's
//      internal key state (keydown sets it, keyup clears it) — i.e. the real
//      keyboard input path works end-to-end in a browser.
//   7c. W5 mixer-graph streaming (r212 spec section 6): the AudioWorklet lane
//      loads, receives wasm-rendered mixer chunks, and its process() consumes
//      frames; chunk renders are deterministic + non-silent (element-wise).
//
// Exits 0 on success, 1 on any failure. Requires experiments/wasm-web/web.wasm
// (built automatically if missing) and a headless Chromium (Playwright's
// chrome-headless-shell, or $CHROME).
"use strict";
const { spawn } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const ROOT = path.resolve(__dirname, "..");
const WEB_DIR = path.join(ROOT, "experiments", "wasm-web");
const PORT = Number(process.argv[2] || 8097);
const DEBUG_PORT = Number(process.argv[3] || 9333);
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
  // Ensure the wasm module exists.
  const wasmPath = path.join(WEB_DIR, "web.wasm");
  if (!fs.existsSync(wasmPath)) {
    console.log("web.wasm missing — building ...");
    spawnSyncShell("sh", [path.join(ROOT, "scripts", "build-web.sh")]);
  }
  const chrome = findChrome();
  if (!chrome) { console.error("no headless Chromium found (set CHROME=/path)"); process.exit(1); }

  // Serve the game directory.
  const server = spawn("python3", ["-m", "http.server", String(PORT)], { cwd: WEB_DIR, stdio: "ignore" });
  await sleep(800);

  // Launch headless Chromium with the DevTools protocol enabled, pointed at the game.
  const userData = fs.mkdtempSync("/tmp/niubee-cdp-");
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

  try {
    // Wait for the DevTools HTTP endpoint, then grab the page target. Generous
    // budget (~40s): Chrome cold-start on a loaded/shared CI runner can be slow,
    // and giving up too early causes flaky "no page target" failures.
    let targets = null;
    for (let i = 0; i < 200; i++) {
      try {
        const r = await fetch(`http://127.0.0.1:${devtoolsPort}/json/list`);
        targets = await r.json();
        if (targets.some((t) => t.type === "page")) break;
      } catch {}
      await sleep(200);
    }
    const page = targets && targets.find((t) => t.type === "page");
    if (!page) { console.error("could not find a page target"); cleanup(); process.exit(1); }

    // Connect to the page over the DevTools WebSocket.
    const ws = new WebSocket(page.webSocketDebuggerUrl);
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
    const evaluate = async (expression, awaitPromise = false) => {
      const r = await send("Runtime.evaluate", { expression, returnByValue: true, awaitPromise });
      if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || "eval error");
      return r.result.value;
    };

    await send("Runtime.enable");

    // 1. Wait for the game to reach a running state.
    let status = "";
    const deadline = Date.now() + TIMEOUT_MS;
    while (Date.now() < deadline) {
      status = await evaluate("window.__niubee ? window.__niubee.status : ''").catch(() => "");
      if (typeof status === "string" && status.startsWith("Running:")) break;
      await sleep(200);
    }
    check("page loads and wasm runs (status 'Running:')", typeof status === "string" && status.startsWith("Running:"), String(status).slice(0, 60));
    check("no uncaught JS exceptions", exceptions.length === 0, exceptions.slice(0, 1).join(" "));

    // 2. The render loop advances tick.
    const t0 = await evaluate("window.__niubee.tick");
    await sleep(500);
    const t1 = await evaluate("window.__niubee.tick");
    check("animation loop advances tick", t1 > t0, `tick ${t0} -> ${t1}`);

    // 3. Canvas has rendered content.
    const painted = await evaluate(`(() => {
      const c = document.getElementById('screen');
      const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data;
      let n = 0;
      for (let i = 0; i < d.length; i += 4) { if (d[i] > 24 || d[i+1] > 24 || d[i+2] > 24) n++; }
      return n;
    })()`);
    check("canvas has rendered pixels", painted > 1000, `${painted} non-dark pixels`);

    // 4. HUD format.
    const hud = await evaluate("window.__niubee.hud");
    check("HUD shows orb progress", /^Orbs: \d+\/\d+/.test(hud) || hud === "LEVEL CLEAR!", String(hud));

    // 5. Real keyboard input flips the internal key state.
    const key = (code, vk, type) => send("Input.dispatchKeyEvent", {
      type, code, key: code === "Space" ? " " : code,
      windowsVirtualKeyCode: vk, nativeVirtualKeyCode: vk,
    });
    const k0 = await evaluate("window.__niubee.keys");
    check("keys start neutral", k0.left === 0 && k0.right === 0 && k0.jump === 0, JSON.stringify(k0));

    await key("ArrowRight", 39, "keyDown"); await sleep(120);
    const kR = await evaluate("window.__niubee.keys");
    check("ArrowRight keydown sets right=1", kR.right === 1, JSON.stringify(kR));
    await key("ArrowRight", 39, "keyUp"); await sleep(120);
    const kR2 = await evaluate("window.__niubee.keys");
    check("ArrowRight keyup clears right", kR2.right === 0, JSON.stringify(kR2));

    await key("ArrowLeft", 37, "keyDown"); await sleep(120);
    const kL = await evaluate("window.__niubee.keys");
    check("ArrowLeft keydown sets left=1", kL.left === 1, JSON.stringify(kL));
    await key("ArrowLeft", 37, "keyUp"); await sleep(120);

    await key("Space", 32, "keyDown"); await sleep(120);
    const kJ = await evaluate("window.__niubee.keys");
    check("Space keydown sets jump=1", kJ.jump === 1, JSON.stringify(kJ));
    await key("Space", 32, "keyUp"); await sleep(120);

    // 5b. On-screen button controls - the mobile-primary input path. The ◀ ▲ ▶
    //     buttons share handlers for touchstart and mousedown, so driving them
    //     with mouse events exercises the same code a phone tap uses. Each press
    //     must flip the matching key state and each release must clear it.
    const centerOf = async (id) => evaluate(`(() => { const el = document.getElementById('${id}'); el.scrollIntoView(); const r = el.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
    const pressBtn = async (id, keyName) => {
      const c = await centerOf(id);
      await send("Input.dispatchMouseEvent", { type: "mousePressed", x: c.x, y: c.y, button: "left", clickCount: 1 });
      await sleep(140);
      const during = await evaluate(`window.__niubee.keys.${keyName}`);
      await send("Input.dispatchMouseEvent", { type: "mouseReleased", x: c.x, y: c.y, button: "left", clickCount: 1 });
      await sleep(140);
      const after = await evaluate(`window.__niubee.keys.${keyName}`);
      check(`button ${id} press/release drives ${keyName}`, during === 1 && after === 0, `pressed=${during} released=${after}`);
    };
    await pressBtn("btn-right", "right");
    await pressBtn("btn-left", "left");
    await pressBtn("btn-jump", "jump");

    // 6. Input responsiveness (the per-tick-history fix): holding a direction
    //    collects orbs, and the gain PERSISTS after release. Under the old
    //    constant-input re-sim, releasing the key reset the trajectory to the
    //    idle one (collected fell back to baseline); with history it stays high.
    const c0 = await evaluate("window.__niubee.collected");
    await key("ArrowRight", 39, "keyDown");
    let peak = c0;
    const holdUntil = Date.now() + 1200;
    while (Date.now() < holdUntil) {
      const cc = await evaluate("window.__niubee.collected");
      if (cc > peak) peak = cc;
      await sleep(60);
    }
    await key("ArrowRight", 39, "keyUp");
    await sleep(600); // let the released trajectory settle
    const cAfter = await evaluate("window.__niubee.collected");
    const gain = peak - c0;
    check("holding right collects orbs beyond idle", gain >= 3, `idle=${c0} peak=${peak}`);
    check("movement persists after release (responsive controls)",
      cAfter >= c0 + Math.floor(gain * 0.5),
      `after=${cAfter} peak=${peak} idle=${c0} (retained ${gain > 0 ? Math.round(100 * (cAfter - c0) / gain) : 0}% of gain)`);

    // 7. Audio: the page's wasm SFX path synthesises PCM through the engine's
    //    audio subsystem (wired to Web Audio). Headless has no output device, so
    //    we verify the synthesis call returns bytes rather than audible playback.
    const sfxCollect = await evaluate("window.__niubee.sfxBytes(0)");
    const sfxClear = await evaluate("window.__niubee.sfxBytes(2)");
    check("page synthesises collect SFX via wasm", sfxCollect > 0, `bytes=${sfxCollect}`);
    check("page synthesises level-clear SFX via wasm", sfxClear > 0, `bytes=${sfxClear}`);
    const audioInfo = await evaluate("JSON.stringify(window.__niubee.audio)");
    check("audio subsystem reachable without error", typeof audioInfo === "string" && audioInfo.length > 0, String(audioInfo));

    // 7c. W5 (r212 spec section 6) MIXER-GRAPH STREAMING: the page renders the
    //     engine's audio_comp mixer graph (aud_render_frame output, synthesised
    //     at the device rate) into an AudioWorklet lane. Headless has no audible
    //     output device, so this verifies the STREAMING CHAIN end-to-end: the
    //     worklet module loaded, the main thread posted wasm-rendered chunks,
    //     and the worklet's own process() CONSUMED frames - the spec's
    //     acceptance criterion "the worklet receives frames".
    await evaluate("window.__niubee.refreshStreamStats()");
    await sleep(400);
    await evaluate("window.__niubee.refreshStreamStats()");
    await sleep(200);
    const st0 = JSON.parse(await evaluate("JSON.stringify(window.__niubee.audio.stream)"));
    check("AudioWorklet module loaded (workletReady)", st0.workletReady === true, JSON.stringify(st0).slice(0, 140));
    check("mixer stream posted wasm-rendered chunks", st0.chunksPosted > 0 && st0.framesPosted > 0, `chunks=${st0.chunksPosted} frames=${st0.framesPosted}`);
    // Let the worklet consume, then require forward progress in ITS OWN
    // counters (proves process() ran, not just that messages were posted).
    await sleep(700);
    await evaluate("window.__niubee.refreshStreamStats()");
    await sleep(200);
    const st1 = JSON.parse(await evaluate("JSON.stringify(window.__niubee.audio.stream)"));
    check("worklet consumed streamed frames (framesPlayed advanced)",
      st1.stats.framesPlayed > 0 && st1.stats.chunksReceived > 0,
      `received=${st1.stats.chunksReceived} played=${st1.stats.framesPlayed} underruns=${st1.stats.underruns}`);
    // Determinism + non-silence: two identical synchronous chunk renders must
    // match element-wise (browser-side counterpart of the Blood
    // audio_stream_tests pins; house rule - element-wise, never folded).
    const det = await evaluate(`(() => {
      const a = window.__niubee.audioStreamChunk(0, 2400);
      const b = window.__niubee.audioStreamChunk(0, 2400);
      if (a.n <= 0 || b.n <= 0 || a.n !== b.n) return { ok: false, why: "n " + a.n + "/" + b.n };
      let energy = 0;
      for (let i = 0; i < a.n; i++) {
        if (a.samples[i] !== b.samples[i]) return { ok: false, why: "mismatch at " + i };
        energy += Math.abs(a.samples[i]);
      }
      return { ok: energy > 1.0, n: a.n, energy: Math.round(energy * 100) / 100 };
    })()`);
    check("mixer stream chunk deterministic + non-silent (element-wise)", det.ok === true, JSON.stringify(det).slice(0, 100));

    // 8. PWA: the page links a web app manifest that serves valid JSON, so the
    //    game can be installed to the home screen as a standalone app.
    const pwa = await evaluate(`(async () => {
      const link = document.querySelector('link[rel="manifest"]');
      if (!link) return { linked: false };
      const r = await fetch(link.href);
      const m = await r.json();
      return { linked: true, status: r.status, name: m.name || "", display: m.display || "", icons: (m.icons || []).length };
    })()`, true);
    check("PWA manifest linked and served", pwa.linked && pwa.status === 200, JSON.stringify(pwa));
    check("manifest is standalone + has an icon", pwa.display === "standalone" && pwa.icons >= 1, `display=${pwa.display} icons=${pwa.icons}`);

    // 9. Level reset: the New Level button (same state-reset path the automatic
    //    level-clear advance uses) loads a fresh seed and restarts the tick.
    const seedBefore = await evaluate("window.__niubee.seed");
    await evaluate("document.getElementById('btn-new').click()");
    await sleep(180);
    const seedAfter = await evaluate("window.__niubee.seed");
    const tickAfter = await evaluate("window.__niubee.tick");
    check("New Level loads a fresh seed", seedBefore !== seedAfter, `${seedBefore} -> ${seedAfter}`);
    check("New Level restarts the tick counter", tickAfter < 60, `tick=${tickAfter} after reset`);

    // 9b. Sound mute toggle: flips the playSfx gate and persists the preference
    //     to localStorage. Restored at the end so later checks see default state.
    const muted0 = await evaluate("window.__niubee.muted");
    await evaluate("document.getElementById('btn-mute').click()");
    await sleep(120);
    const muted1 = await evaluate("window.__niubee.muted");
    const lsMuted = await evaluate("localStorage.getItem('niubee.muted.v1')");
    check("mute button toggles the sound gate", muted1 === !muted0, `before=${muted0} after=${muted1}`);
    check("mute preference persists to localStorage", lsMuted === (muted1 ? "1" : "0"), `ls=${lsMuted}`);
    await evaluate("document.getElementById('btn-mute').click()");
    await sleep(120);
    const muted2 = await evaluate("window.__niubee.muted");
    check("mute toggles back to original", muted2 === muted0, `restored=${muted2}`);

    // 10. Progress persistence: meta-progress survives a page reload through
    //     localStorage. Seed storage with a known value, reload, and confirm the
    //     reloaded page restores it (exercises the load path).
    const prog0 = await evaluate("JSON.stringify(window.__niubee.progress)");
    check("progress readable via hook", typeof prog0 === "string" && prog0.length > 0, String(prog0));
    await evaluate(`localStorage.setItem("niubee.progress.v1", JSON.stringify({ levelsCleared: 7, totalOrbsAll: 42 }))`);
    await send("Page.navigate", { url: `http://localhost:${PORT}/` });
    let status2 = "";
    const dl2 = Date.now() + TIMEOUT_MS;
    while (Date.now() < dl2) {
      status2 = await evaluate("window.__niubee ? window.__niubee.status : ''").catch(() => "");
      if (typeof status2 === "string" && status2.startsWith("Running:")) break;
      await sleep(200);
    }
    const prog1 = await evaluate("window.__niubee ? window.__niubee.progress : null").catch(() => null);
    check("progress persists across reload (localStorage)", prog1 && prog1.levelsCleared === 7 && prog1.totalOrbsAll === 42, JSON.stringify(prog1));

    ws.close();
  } catch (e) {
    console.error("test error:", e.message || e);
    failures++;
  } finally {
    cleanup();
  }

  console.log(failures === 0 ? "\nALL CHECKS PASSED" : `\n${failures} CHECK(S) FAILED`);
  process.exit(failures === 0 ? 0 : 1);
}

function spawnSyncShell(cmd, args) {
  const { spawnSync } = require("node:child_process");
  const r = spawnSync(cmd, args, { stdio: "inherit" });
  if (r.status !== 0) { console.error("build failed"); process.exit(1); }
}

main();