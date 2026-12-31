# compute-demo — Arc C GPU compute pipelines (consumer demo)

Headless proof of the host lane's FIRST GPU-COMPUTE surface: an input f32
buffer runs through the fixed per-element transform kernel (`out[i] = in[i]*2+1`)
via ONE compute dispatch and reads back through a dedicated `CopyDst|MapRead`
staging buffer. This is the witnessed capability that opens the engine's
GPU-compute era (particle systems / GPU skinning / image processing / reduction
build on this path later).

Run the check: `sh scripts/compute-demo-check.sh` (mac/linux GPU legs; other
OSes skip with exit 0 — standing gaps).

## Witnesses (all element-wise EXACT f32; no tolerance needed)

| witness | claim |
|---------|-------|
| `n=200 workgroups=4` | dispatch shape: ceil(200/64)=4 workgroups (n is NOT a workgroup multiple — the count guard is exercised) |
| `oracle mismatches=0` + `probe i=0/1/199 ... ok=true` | `out[i] == 2*in[i]+1` exactly for every element (probes 1.0 / 3.0 / 399.0) |
| `guard kept=56 sentinel=-999.0` | caller-side COUNT CONTRACT: the end-to-end path delivers exactly n values; the output tail [n, 256) keeps its sentinel (no leak past the requested count) |
| `determinism diff=0` | double-run element-wise identity |
| `distinct changed=200` + `distinct oracle mismatches=0` | `in2[i]=3i+1 -> out3[i]=6i+3`: every element differs from run 1 AND matches its own closed form (the kernel computes, it does not copy) |
| `invalid input refused` | undersized output / oversized input (> HD_COMPUTE_MAX_ELEMS) refuse closed at the local gates |
| raw-artifact byte-identity | `/tmp/compute-demo-out.bin` (LE f32 bits) identical across two independent process runs |

## Conventions exercised

Full record in `packages/niubee.host/render3d_common.h`, compute section (the
Phase-0 probe findings + conventions table + failure contract). Summary:

- **Kernel**: the module owns ONE fixed-convention compute WGSL source — a
  per-element transform `out[i] = in[i]*2+1` over f32 samples. Entry point
  `cs_main`, `@compute @workgroup_size(64)`.
- **Binding table** (group 0): `0: var<storage, read_write> input`,
  `1: var<storage, read_write> output`, `2: var<uniform> params: Params` where
  `Params = { count: u32 }` (a 16-byte buffer; the count is written per
  dispatch). ALL storage bindings are `read_write`: wgpu v29's layout storage
  bindings default to LOAD|STORE access and pipeline validation matches
  STRICTLY, so a `read` binding fails validation (Phase-0 probe finding);
  read-only semantics for binding 0 are by convention.
- **Count passing**: the kernel learns `n` from the uniform, NOT `arrayLength`
  (which returns the FULL bound size). The bind group is STABLE (created once
  at the cap size); per dispatch the engine writes `n` into the uniform in
  place and the kernel guards `gid.x >= params.count`.
- **Buffers** (module-owned, lazily created at NH3D_COMPUTE_MAX_ELEMS = 65536
  f32): input/output = `Storage|CopySrc|CopyDst`; the count uniform =
  `Uniform|CopyDst`; the readback staging = `CopyDst|MapRead` (a Storage buffer
  CANNOT be mapped directly — the R99 texture-readback pattern transfers 1:1).
- **Readback ordering**: the R99 submit -> MapAsync(AllowSpontaneous) ->
  DevicePoll(wait=true) -> GetMappedRange -> copy -> Unmap (verbatim).
- **Failure contract**: the module/pipeline/bind-group creation windows are
  counter-gated (the R117 Phase-0 contract); any Path-A creation error fails
  the call closed (rc 1), the diagnostic is logged, the render lanes untouched;
  the lane latches its first creation failure. `dispatch(0,0,0)` is a valid
  no-op; the engine guards zero/out-of-cap counts as logic refusals.
- **Independence / neutrality**: the lane needs an initialized host's
  device+queue ONLY (no atlas/scene/cap-bit dependency) and is NEVER compiled
  unless a compute entry is first called — consumers that never call it are
  byte-identical by construction.

The authoritative numeric validation lives in `scripts/host-depth-check.sh`
section W; this demo carries the consumer-facing chain.