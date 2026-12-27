// Minimal WASI shim to run a wasm32-wasip1 module under Node (only fd_write +
// proc_exit are imported). Used to verify the NiubeeGame runtime probe runs
// identically off-desktop.
const fs = require("fs");
const path = process.argv[2] || "/tmp/probe.wasm";
const mod = new WebAssembly.Module(fs.readFileSync(path));
let mem;
const imports = {
  wasi_snapshot_preview1: {
    fd_write: (fd, iovs, iovsLen, nwritten) => {
      const dv = new DataView(mem.buffer);
      const u8 = new Uint8Array(mem.buffer);
      const chunks = [];
      let total = 0;
      for (let i = 0; i < iovsLen; i++) {
        const ptr = dv.getUint32(iovs + i * 8, true);
        const len = dv.getUint32(iovs + i * 8 + 4, true);
        chunks.push(Buffer.from(u8.slice(ptr, ptr + len)));
        total += len;
      }
      if (fd === 1 || fd === 2) process.stdout.write(Buffer.concat(chunks));
      dv.setUint32(nwritten, total, true);
      return 0;
    },
    proc_exit: (code) => { process.exit(code >>> 0); },
  },
};
const inst = new WebAssembly.Instance(mod, imports);
mem = inst.exports.memory;
if (inst.exports.__wasm_call_ctors) inst.exports.__wasm_call_ctors();
inst.exports._start();