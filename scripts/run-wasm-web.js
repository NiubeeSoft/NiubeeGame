// Load a wasm32-unknown-unknown NiubeeGame build and call an exported function
// from JavaScript — exactly the browser integration model (WebAssembly.instantiate
// + call an export), minus the DOM. Used to verify the engine's wasm is a standard,
// JS-callable module before wiring a real WebGPU/canvas render host.
//
// Usage: node scripts/run-wasm-web.js <web.wasm> [seed] [ticks]
const fs = require("fs");
const path = process.argv[2] || "/tmp/web.wasm";
const seed = BigInt(process.argv[3] || "12345");
const ticks = BigInt(process.argv[4] || "300");
const buf = fs.readFileSync(path);
WebAssembly.instantiate(buf, {}).then(({ instance }) => {
    if (instance.exports.__wasm_call_ctors) instance.exports.__wasm_call_ctors();
    const r = instance.exports.niubee_sim_checksum(seed, ticks);
    console.log("checksum=" + r.toString());
}).catch((e) => {
    console.error("ERR " + e);
    process.exit(1);
});