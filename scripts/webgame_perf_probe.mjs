// Web-game render performance probe: measures niubee_render_input_hist wall time
// at several tick depths directly in Node.js (web.wasm is a zero-import cdylib,
// so no browser/server is needed - the render call is pure computation).
//
// Usage: node scripts/webgame_perf_probe.mjs   (from the repo root)
//
// Purpose: validate/monitor the re-simulation cost model documented in
// docs/开发状态与测试指南.md section 4 (cost ~= fixed overhead + rate x ticks).
// Expected asymptotic rate ~0.34-0.37 us/tick on V8-class engines; a large
// regression here means a change made the per-tick sim/render path slower.
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const bytes = readFileSync(join(root, "experiments/wasm-web/web.wasm"));
const { instance } = await WebAssembly.instantiate(bytes, {});
const ex = instance.exports;
if (ex.__wasm_call_ctors) ex.__wasm_call_ctors();

const W = 448, H = 280, need = W * H * 3;
const ptr = ex.blood_alloc(need, 1);
const HIST_CAP = 1 << 20;
const histPtr = ex.blood_alloc(HIST_CAP, 1);
// Deterministic input pattern with some movement/jump activity.
const hv = new Uint8Array(ex.memory.buffer, histPtr, HIST_CAP);
for (let i = 0; i < HIST_CAP; i++) hv[i] = (i % 7 === 0) ? 6 : (i % 3 === 0 ? 2 : 1);
const seed = 12345n;

function measure(ticks, iters = 3) {
  const times = [];
  for (let k = 0; k < iters; k++) {
    const t0 = process.hrtime.bigint();
    const ret = ex.niubee_render_input_hist(ptr, need, histPtr, HIST_CAP, seed, BigInt(ticks));
    const t1 = process.hrtime.bigint();
    times.push(Number(t1 - t0) / 1e6);
    if (Number(ret & 0xFFFFFFFFn) !== need) throw new Error("render failed at ticks=" + ticks);
  }
  times.sort((a, b) => a - b);
  return times[Math.floor(iters / 2)]; // median
}

console.log("web-game render probe (niubee_render_input_hist, median of 3):");
console.log("ticks | median ms | us/tick");
for (const t of [1000, 3000, 10000, 30000]) {
  const ms = measure(t);
  console.log(`${t} | ${ms.toFixed(2)} | ${((ms * 1000) / t).toFixed(3)}`);
}
console.log("model: cost ~= fixed overhead (~0.8ms) + ~0.34-0.38us/tick (incl. shake trig) (see dev guide section 4)");
