// Headless two-peer lockstep assertion runner for the net-demo wasm module.
// Instantiates net.wasm once and drives two independent JS peer objects through the
// stateless pure exports - no network, no browser, fully CI-verifiable. Phases:
// (1) convergence - identical histories produce identical fingerprints at every beat;
// (2) forced desync - a corrupted word is detected at the next beat, localized exactly
// by niubee_ls_input_diff, and healed by truncation plus the authoritative suffix,
// after which beats re-converge to the original clean run; (3) determinism - repeated
// queries return identical words and the state-fill size checks behave.
//
// Usage: node scripts/run-net-demo.js <net.wasm>
const fs = require("fs");
const path = process.argv[2] || "/tmp/netdemo.wasm";

const SEED = 42n;
const TICKS = 300;
const BEAT = 10;          // LS_BEAT_INTERVAL (net_lockstep.blood)
const STATE_CAP = 4200;   // generous upper bound for world_state_vec lanes
const CORRUPT_TICK = 137;

function fail(msg) { console.error("netdemo FAIL: " + msg); process.exit(1); }

// Deterministic input script (test data, not simulation - the determinism rule governs
// the simulation path only): right-held movement with periodic jump+hold bursts and a
// short left burst, exercising all four codec bits.
function makeScript(n) {
    const words = [];
    for (let i = 0; i < n; i++) {
        const phase = i % 60;
        let w = 2; // bit1 = right
        if (phase >= 30 && phase < 34) w = 1 | 4 | 8; // left + jump + held
        if (phase % 20 === 0) w |= 4 | 8;             // periodic jump + held
        words.push(w);
    }
    return words;
}

const buf = fs.readFileSync(path);
WebAssembly.instantiate(buf, {}).then(({ instance }) => {
    const ex = instance.exports;
    if (ex.__wasm_call_ctors) ex.__wasm_call_ctors();

    // Scratch regions for u64 histories (views are rebuilt per call because the
    // simulation may grow wasm memory, detaching typed-array views).
    const histPtr = ex.blood_alloc(TICKS * 8, 1);
    const outPtr = ex.blood_alloc(STATE_CAP * 8, 1);
    if (!histPtr || !outPtr) fail("scratch allocation failed");

    function writeHist(words) {
        const view = new BigInt64Array(instance.exports.memory.buffer, histPtr, words.length);
        for (let i = 0; i < words.length; i++) view[i] = BigInt(words[i]);
    }
    function stepFp(words, upto) {
        writeHist(words);
        return ex.niubee_ls_step_fp(SEED, histPtr, words.length, BigInt(upto));
    }

    const script = makeScript(TICKS);

    // Phase 1: convergence - identical histories agree at every beat.
    const fpA = [];
    for (let t = BEAT; t <= TICKS; t += BEAT) {
        const fa = stepFp(script, t);
        const fb = stepFp(script, t);
        if (fa !== fb) fail("beat " + t + ": peers diverged on identical histories");
        fpA.push(fa);
    }
    console.log("phase1 convergence OK (" + fpA.length + " beats, seed " + SEED + ")");

    // Phase 2: forced desync - corrupt one peer's words, detect at the next beat,
    // localize exactly, heal via truncation + authoritative suffix, re-converge.
    // The corrupted run replaces the right-only stretch around tick 137 with
    // left-only: a guaranteed state difference even when the clean player is
    // wall-pinned (empirically, extra rightward acceleration there is absorbed by
    // the contact solver, so a cancelling or identical-effect word would leave the
    // fingerprint legitimately in sync - state equivalence is the correct verdict).
    const corrupt = script.slice();
    corrupt[CORRUPT_TICK] = 1;
    corrupt[CORRUPT_TICK + 1] = 1;
    corrupt[CORRUPT_TICK + 2] = 1;
    const fpPre = stepFp(corrupt, 130);   // last beat before corruption: must match clean
    if (fpPre !== fpA[12]) fail("pre-corruption beat 130 differs from the clean run");
    const fpPost = stepFp(corrupt, 140);  // first beat after corruption: must differ
    if (fpPost === fpA[13]) fail("desync at tick " + CORRUPT_TICK + " was not detected at beat 140");
    // Localize: the input diff must report the corrupted tick exactly.
    writeHist(script);
    const bPtr = ex.blood_alloc(TICKS * 8, 1);
    const bView = new BigInt64Array(instance.exports.memory.buffer, bPtr, TICKS);
    for (let i = 0; i < TICKS; i++) bView[i] = BigInt(corrupt[i]);
    const idx = ex.niubee_ls_input_diff(histPtr, TICKS, bPtr, TICKS, BigInt(TICKS));
    if (idx !== BigInt(CORRUPT_TICK)) fail("input_diff reported " + idx + ", expected " + CORRUPT_TICK);
    // Heal: truncate at the divergence and adopt the authoritative suffix.
    const healed = corrupt.slice(0, CORRUPT_TICK).concat(script.slice(CORRUPT_TICK));
    writeHist(healed);
    // The healed history must differ from the corrupt one exactly at the corrupted tick.
    const healIdx = ex.niubee_ls_input_diff(histPtr, TICKS, bPtr, TICKS, BigInt(TICKS));
    if (healIdx !== BigInt(CORRUPT_TICK)) fail("healed history still diverges at " + healIdx);
    // Post-heal beats re-converge to the original clean run.
    for (let t = 150; t <= TICKS; t += BEAT) {
        if (stepFp(healed, t) !== fpA[(t - BEAT) / BEAT]) fail("post-resync beat " + t + " did not converge");
    }
    console.log("phase2 desync detect/localize/heal OK (tick " + CORRUPT_TICK + ", re-converged >= 150)");

    // Phase 3: determinism + state-fill size checks.
    const again = stepFp(script, TICKS);
    if (again !== fpA[fpA.length - 1]) fail("repeated final query differs");
    writeHist(script);
    const filled = ex.niubee_ls_state_fill(outPtr, STATE_CAP, SEED, histPtr, TICKS, BigInt(TICKS));
    const filledN = Number(BigInt(filled));
    if (filledN <= 0 || filledN > STATE_CAP) fail("state_fill returned " + filled);
    const tinyPtr = ex.blood_alloc(8, 1);
    const tooSmall = ex.niubee_ls_state_fill(tinyPtr, 1, SEED, histPtr, TICKS, BigInt(TICKS));
    if (tooSmall !== 0n) fail("state_fill did not refuse an undersized buffer");
    console.log("phase3 determinism + state-fill OK (" + filledN + " words)");

    console.log("netdemo: all phases green");
}).catch((e) => { console.error("ERR " + e); process.exit(1); });
