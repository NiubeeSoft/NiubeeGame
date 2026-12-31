# compute-demo — Arc C GPU compute pipelines + compute/render interop (consumer demo)

Headless proof of the host lane's FIRST GPU-COMPUTE surface: an input f32
buffer runs through the fixed per-element transform kernel (`out[i] = in[i]*2+1`)
via ONE compute dispatch and reads back through a dedicated `CopyDst|MapRead`
staging buffer. This is the witnessed capability that opens the engine's
GPU-compute era (particle systems / GPU skinning / image processing / reduction
build on this path later).

The INTEROP section (Arc C deepening part 2 — gap items 1+3) proves the compute
output CONSUMED by the render lane end-to-end: the fixed kernel's results are
bridged into a module-owned BGRA8Unorm modulation texture via
`CopyBufferToTexture` (the P0 probe REJECTED direct storage textures on naga v29;
the buffer→copy→texture bridge is the shipped architecture) and sampled by a
dedicated full-screen view pipeline into the scene target — a pixel readback
witnesses the compute output byte-for-byte with NO tolerance (the probe proved
the UNORM round-trip exact). N bridge calls per frame = N dispatches (the later
call wins via queue ordering — gap item 1 at entry level).

The PARTICLE section (Arc C deepening part 3 — the compute arc's gap-list item
1, the P2 stretch) lands the FLAGSHIP consumer: a STATEFUL GPU-computed particle
system. Position/velocity state PERSISTS in module-owned planar storage buffers
across dispatches (semi-implicit Euler — v += a*dt then p += v*dt — with a
reflect-at-bounds guard); ONE step call = ONE dispatch = ONE frame advanced;
the positions are bridged into the SHARED R127 modulation texture and consumed
by a dedicated particle-view pipeline that draws box-test distance-field dots
(per-particle f32-bit reconstruction from the texture bytes — truncation-safe
`u32(c*255+0.5)` + bitcast — so the pixel oracle is EXACT with no sqrt/FMA
exposure). The P0 probe verified the RMW feedback validates cleanly, consecutive
dispatches across submits see prior writes, the planar layout fits 32768
particles at the cap, and the over-capacity dispatch class is SILENT GPU-side
(the C-side count guard is load-bearing).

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

## Interop witnesses (all element-wise EXACT bytes; no tolerance needed)

| witness | claim |
|---------|-------|
| `interop pre-lane refused` | the view render BEFORE any bridge call refuses closed (U2 form — it never samples undefined content) |
| `interop oracle mismatches=0` + `interop probe i2-00/i2-3232/i2-6363 ... ok=true` | FULL-FRAME exact pixel oracle: the frame's BGRA bytes at (px,py) equal `out[ti]`'s LE f32 bits as (B,G,R) with A forced 255, `ti = ty*256+tx`, texel `(4px+2, 4py+2)` (the orientation convention the vertex stage's v-flip makes direct); probes 1029.0 / 66821.0 / 130557.0 |
| `interop frame non-vacuous` | the center carries compute-view content, not the clear color |
| `interop determinism diff=0` + interop-artifact byte-identity | double-run frame identity AND `/tmp/compute-demo-interop.bin` (16384 BGRA bytes) identical across two independent process runs |
| `interop distinct changed=4096` + `interop distinct oracle mismatches=0` | `in2[i]=3i+1 -> out2[ti]=6*ti+3`: every pixel differs from the first frame AND matches its own closed form (the kernel computes, it does not copy) |
| `interop multi-dispatch changed=4096` + `interop multi-dispatch oracle mismatches=0` | TWO bridge calls in ONE frame (in2 then in), ONE view render — the LATER dispatch wins via queue ordering (gap item 1 at entry level) |
| `interop partial changed=65` + `interop partial unchanged=4031` + `interop partial oracle mismatches=0` | partial-update containment (the copy-geometry teeth): n=1540 = rows_full 6 + rem 4 — the TWO-BOX copy path with a PIXEL-VISIBLE remainder (probed ti=1538 at (0,1)); texels ≥ n keep their prior content |
| `interop invalid input refused` | empty input / oversized input (> HD_COMPUTE_MAX_ELEMS) / clear_first outside {0,1} refuse closed at the local gates |

## Particle witnesses (Arc C part 3 — all element-wise EXACT; no tolerance needed)

Schedule: 8 particles, dyadic-exact (x_i = (6i+3.5)/64, y = 8.5/64, vy = 0.25,
gy = 0.25, bounds = 1.0, dt = 0.5) — every product exactly representable, so
the CPU closed-form mirror is EXACT (zero FMA exposure). Trajectory: y =
8.5/64 → 20.5/64 → 36.5/64 → 56.5/64 → BOUNCE@1.0 (vy flips) → … → 8/64 at
frame 8 (the guard fires at frame 4 — witnessed).

| witness | claim |
|---------|-------|
| `particles pre-lane refused` | the step BEFORE any seed + the view BEFORE any bridge refuse closed (U2 forms — they never integrate/sample undefined state) |
| `particles seeded n=8` | the lazy gated creation happened at the seed call |
| `particles frame0 oracle mismatches=0` + `particles probe cp-3-8/cp-3-20 ... ok=true` | FULL-FRAME box-test EXACT pixel oracle: lit (255,255,255,255) iff some particle has \|(bx+0.5)/64−x\| < 0.02 AND \|(by+0.5)/64−y\| < 0.02; else (0,0,0,255); probes: particle 0's 3×3 block center lit, far pixel dark |
| `particles multi-frame oracle mismatches=0` + `particles multi-frame motion=48` | the CPU mirror matches EXACTLY at frames 1–3 (stateful feedback across submits) AND the y+vy lanes differ from frame-0 (16 samples/frame × 3 = 48 — the state persists and advances) |
| `particles pixel motion changed=432` + `particles frame3 oracle mismatches=0` | the dots MOVED across frames: 144 pixels × 3 RGB bytes differ between frame-0 and frame-3 (disjoint 3×3 blocks) AND frame-3 matches its own oracle (the frame-3 positions) |
| `particles containment violations=0 bounce-mirror mismatches=0` + `particles bounce witnessed (final y=0.125)` | every position stays within [0,bounds] at every frame (frames 4–8); the bounce branch (clamp + velocity flip) mirrored exactly; non-vacuous final y |
| `particles determinism diff=0` + particle-artifact byte-identity | re-seed + re-run the full schedule → readback diff=0; `/tmp/compute-demo-particles.bin` (128 bytes LE f32) + `/tmp/compute-demo-pview.bin` (16384 BGRA bytes) identical across two independent process runs |
| `particles invalid input refused` | empty/odd/mismatched/oversized seeds, dt=0 / NaN dt / negative bounds steps, view n=0 / n>count / bad clear_first, bridge n>count refuse closed |

## Part-4 witnesses (Arc C part 4 — all element-wise EXACT; no tolerance needed)

Schedules: the Y schedule verbatim (130 particles — x_i = ((i%64)+0.5)/64,
y_i = ((i/64)*4+8.5)/64, vy = 0.25, gy = 0.25, bounds = 1.0, dt = 0.5 —
dyadic-exact, CPU mirror EXACT) + the PRODUCTION-SCALE grid (1024 particles,
32×32 — x_i = ((i%32)+0.5)/32, y_i = ((i/32)+0.5)/32).

| witness | claim |
|---------|-------|
| `cover pre-lane refused` | the cover-view BEFORE any cover call refuses closed (U2 form — it never samples undefined content); the pre-seed U2 forms (cover / step-indirect before any seed) are pinned host-side by the zpre fresh-process run |
| `cover frame0 oracle mismatches=0` + `cover frame0 lit=393` + `particles probe cv-3-8/cv-3-20 ... ok=true` | FULL-FRAME coverage EXACT pixel oracle: lit (255,255,255,255) iff the coverage texel at the NEAREST-SAMPLING mapping (tx = floor((bx+0.5)*256/64) = 4bx+2 — probe-proven against the GPU's nearest sampling) is 1.0, where the texel is lit iff some particle box-hits its center; census 393 = the Y6 box-test census EXACTLY (the two sampling resolutions agree on the dyadic schedule) |
| `cover indirect oracle mismatches=0` + `cover indirect twin diff=0` | INDIRECT EQUIVALENCE: 4 step_indirect frames match the CPU mirror EXACTLY element-wise ([pos\|vel]); a regular-step TWIN run is BYTE-IDENTICAL to the indirect state (same kernel, different dispatch mechanism) |
| `cover pixel motion changed=2340` + `cover frame3 oracle mismatches=0` | the dots MOVED through the coverage path: 780 pixels × 3 RGB bytes differ between frame-0 and frame-3 (393+387 disjoint bands — the Z3/Y6b census EXACTLY) AND frame-3 matches its own oracle (the frame-3 mirror positions) |
| `cover scale oracle mismatches=0` + `cover scale lit=4096` + `cover scale n=1024 production-scale witness` | PRODUCTION SCALE: 1024 particles through the coverage path (the population scale the R128 box-test view cannot carry — O(count)-per-fragment, measured ~27.8 ms/frame at the full 32768 cap on a 64×64 frame); the dense grid's dots overlap (spacing 1/32 < diameter 0.04) → the frame saturates (census 4096 pins the saturation state; the element-wise oracle is the discriminating witness via the 130-particle frames) |
| `cover determinism diff=0` + part-4-artifact byte-identity | re-seed + re-run the indirect schedule → readback diff=0; `/tmp/compute-demo-indirect.bin` (2080 bytes LE f32) + `/tmp/compute-demo-coview.bin` (16384 BGRA bytes) identical across two independent process runs |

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

## Interop conventions (deepening part 2)

Full record in `packages/niubee.host/render3d_common.h`, interop section (the
Phase-0 probe verdicts + conventions table + failure contract). Summary:

- **Bridge**: `nh3d_compute_to_texture` reuses the R126 compute lane VERBATIM
  (ZERO new compute resources) and bridges the output storage buffer into the
  module-owned modulation texture (BGRA8Unorm, 256×256 = NH3D_COMPUTE_MAX_ELEMS
  pixels, `COPY_DST|TEXTURE_BINDING`) via `CopyBufferToTexture` — a PURE BYTE
  COPY (the f32 LE bytes b0..b3 land at pixel i as B=b0, G=b1, R=b2, A=b3).
  Copy geometry is EXACT (no stale-texel leakage): full rows as one box + the
  remainder row as a second box; texels ≥ n are NEVER written. ONE submit per
  call (fire-and-forget GPU→GPU; queue ordering makes the texture visible to
  every LATER submit — no readback, no map/poll).
- **Consumer**: `nh3d_compute_view_render` draws a full-screen triangle
  (vertex_index-generated, NO vertex buffer) through a dedicated pipeline
  (own two-binding layout: texture + nearest sampler) sampling the modulation
  texture RAW with alpha forced to 1.0. The vertex stage flips v so screen
  pixel (px,py) maps DIRECTLY row-major to texel/buffer index. No depth
  attachment (the dsample-lane precedent); on clear_first=1 the light target
  also clears to black (the fs_comp pure-passthrough precondition).
- **Pre-lane refusal (U2 form)**: the view render BEFORE any bridge call
  refuses closed (rc 1) before creating anything — it never samples undefined
  content.
- **Failure contract**: the modulation-texture + view-lane creation windows are
  counter-gated (the R117 contract inherited verbatim); any Path-A error fails
  the call closed (rc 1), the diagnostic is logged, the render lanes untouched;
  the lane latches its first creation failure. The encode+finish window is
  checked too (the copy-encoding error classes surface at Finish — the probe
  matrix).
- **Neutrality**: NEITHER entry creates anything unless first called; there is
  NO knob and NO precedence interaction (the view render is a DEDICATED entry,
  not a mesh-lane variant — the MRT > USER > PBR > cascade > PCF > binary chain
  is UNTOUCHED). Consumers that never call them are byte-identical by
  construction.

## Particle conventions (deepening part 3)

Full record in `packages/niubee.host/render3d_common.h`, particle section (the
Phase-0 probe findings + conventions table + failure contract). Summary:

- **Kernel**: the module owns ONE fixed-convention particle-integrator WGSL
  source — semi-implicit Euler (house convention: velocity FIRST) over planar
  [x,y] positions/velocities with a reflect-at-bounds guard. Binding table
  (group 0): `0: var<storage, read_write> pos`, `1: var<storage, read_write>
  vel` (BOTH genuinely read-modify-written — the stateful part), `2:
  var<uniform> params: PParams` where `PParams = {dt, gx, gy, bounds, count}`
  (a 32-byte buffer). Entry point `cs_main`; workgroup 64; the kernel guards
  `gid.x >= params.count`.
- **State lifecycle**: pos/vel buffers created LAZILY at the cap size on the
  first seed (counter-gated + latched); the state PERSISTS across calls (seed
  writes once, every step integrates in place, readback/bridge copy out); NO
  reset path (create-once-use-many — a re-seed overwrites in place). Capacity:
  NH3D_PARTICLE_MAX = 32768 (65536 f32 / 2 per particle — probe-verified at
  the full cap).
- **Dispatch**: one step call = ONE dispatch = ONE frame (N calls/frame = N
  dispatches — the R127 entry-level convention). The over-capacity dispatch
  class is SILENT GPU-side (probe matrix) → the C-side count guard is
  load-bearing; non-finite/non-positive dt/bounds refuse closed before any
  GPU work.
- **Bridge**: `nh3d_compute_particles_to_texture` copies the pos buffer's
  first 2n f32 (positions ONLY — vel never bridges) into the SHARED R127
  modulation texture via the same two-box geometry (K = 2n samples); ONE submit
  (fire-and-forget). The transform bridge clears the particle-view live flag
  (that bridge overwrites the texture with non-particle content).
- **Particle view**: `nh3d_compute_particles_view_render` draws n dots through
  a dedicated pipeline (vs_pview full-screen triangle + fs_pview: per-particle
  f32-bit reconstruction + BOX dot test + dynamic uniform-count loop). Pixel
  oracle EXACT (white/black, no tolerance). Cost caveat: the loop is O(count)
  texture loads per fragment — witness-scale counts only (large populations
  want a tiled/instanced renderer — CLOSED by the part-4 coverage field pass
  below; the box-test view stays available as the witness-scale oracle).
- **Failure contract**: the compute-lane + view-lane creation windows are
  counter-gated (the R117 contract) with DISJOINT latches (g_3d_part_failed /
  g_3d_pv_failed; the shared texture keeps the R127 latch); the encode+finish
  windows are checked too (the R127 discipline — a dirty Finish releases the
  handle and NEVER submits it). The teeth prove BOTH gate layers load-bearing
  (bad entry + dropped creation gate → graceful via the finish gate; bad entry
  + BOTH gates dropped → SIGABRT at submit).
- **Neutrality**: NO particle entry creates anything unless first called;
  consumers that never call them are byte-identical by construction (the
  shared modulation texture is itself lazy).

## Part-4 conventions (deepening part 4 — tiled field pass + indirect dispatch)

Full record in `packages/niubee.host/render3d_common.h`, part-4 section (the
Phase-0 probe verdicts + conventions table + failure contract). Summary:

- **The problem**: the R128 box-test view's per-fragment cost is O(count)
  texture loads (measured ~27.8 ms/frame at the full 32768 cap on a 64×64
  frame; LINEAR in fragments × count — dead at production frame sizes).
- **Coverage kernel**: `nh3d_compute_particles_cover` runs ONE fixed-convention
  WGSL source — one thread per texel of the FIXED 256×256 field (a 1D dispatch
  of EXACTLY 1024 workgroups × 64 = 65536 threads), each looping k in [0,
  count) over the particle state buffer DIRECTLY (exact f32 — no texture
  reconstruction on the compute side) and box-testing the texel center uv
  against the dot box (abs+compare only — the CPU oracle is EXACT). Writes the
  BINARY coverage flag. DETERMINISTIC: one writer per element, fixed loop
  order, NO atomics. Binding table (group 0): `0: pos storage read_write` (the
  particle lane's buffer), `1: var<uniform> cnt: CParams` (16 bytes: count +
  radius), `2: cov storage read_write` (65536 f32).
- **Coverage texture**: DEDICATED (NOT the shared R127 modulation texture —
  that one carries positions and is invalidated by the transform bridge; the
  coverage view stays live across transform bridges). BGRA8Unorm 256×256,
  `COPY_DST|TEXTURE_BINDING`; bridged via a SINGLE-box CopyBufferToTexture
  (65536 f32 = 256 rows × 1024 bytesPerRow — every texel written) in the SAME
  encoder as the dispatch (the R127 same-encoder pattern; ONE submit).
- **Coverage view**: `nh3d_compute_particles_cover_view_render` samples the
  coverage texture ONCE PER FRAGMENT (nearest, O(1) regardless of population —
  the arc's headline), reconstructs the f32 byte-exactly (the R128
  truncation-safe form), outputs vec4(v,v,v,1.0). NO uniform (the field carries
  everything). Pass shape: the R127/R128 view-render precedent. Cover-entry
  granularity: NO count parameter (the whole seeded system; subset rendering
  remains available through the R128 box-test view — BOTH paths ship).
- **Indirect dispatch**: `nh3d_compute_particles_step_indirect` — the step
  entry's twin with the dispatch going through a GPU args buffer (`COPY_DST|
  INDIRECT`, {x,y,z} = {ceil(count/64),1,1}) via DispatchWorkgroupsIndirect.
  The KERNEL is the R128 integrator VERBATIM (zero new shader surface). SAFETY
  MODEL: (1) the args are written CPU-SIDE ONLY at this landing (rewritten from
  the seeded count on every call — validated before upload); (2) the kernel's
  `gid.x >= params.count` guard makes over-dispatch within limits inert
  (probe-proven); (3) over-limit args are a SILENT no-op (probe-proven) — a
  future GPU-side writer (LOD/culling stage) inherits the guard as the
  load-bearing defense and MUST clamp to cap (documented contract).
- **P0 probe verdicts** (the selection evidence): indirect dispatch SUPPORTED
  end-to-end (args usage matrix + error classes mapped); instanced quads
  FEASIBLE but feature-gated behind the native-only VertexWritableStorage
  (rejected as the production path: portability risk); the coverage field pass
  SELECTED (strongest precedent chain — every component proven in R126-R128 or
  newly probed green; true O(1)-per-fragment; exact oracle continuity); screen-
  space tiling REJECTED-by-design (no per-tile range source without sorting/
  atomics or a CPU readback per frame).
- **Failure contract**: the coverage compute lane + coverage-view lane keep
  DISJOINT latches (g_3d_cov_failed / g_3d_cpv_failed — the R128 precedent);
  the indirect args buffer keeps its own tiny latch; every creation window is
  counter-gated where shader-sensitive; the encode+finish windows are checked
  (the R127 discipline).
- **Neutrality**: NO part-4 entry creates anything unless first called; the
  coverage lane shares ONLY the particle lane's pos buffer (read-only binding)
  — consumers that never call the entries are byte-identical by construction.

The authoritative numeric validation lives in `scripts/host-depth-check.sh`
sections W (compute) + X (interop) + Y (particles) + Z (part-4; the zpre
fresh-process run pins the pre-lane U2 refusals); this demo carries the
consumer-facing chain.
