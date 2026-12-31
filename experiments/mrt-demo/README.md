# mrt-demo — Arc C multiple render targets (consumer demo)

Headless proof of the host lane's TWO-TARGET render surface: a normal-debug
palette scene (three disjoint quads, one constant normal each) rendered
through ONE draw that writes BOTH targets — target 0 = the scene color (the
binary variant's `fs_mesh` computation replicated verbatim, so the MRT frame's
scene channel is BYTE-IDENTICAL to the non-MRT frame) and target 1 = the
module-owned auxiliary BGRA8Unorm view (normal-debug content; each quad reads
its own exact axis color).

Run the check: `sh scripts/mrt-demo-check.sh` (mac/linux GPU legs; other OSes
skip with exit 0 — standing gaps).

## Witnesses (all element-wise EXACT; no tolerance needed)

| witness | claim |
|---------|-------|
| `neutrality framediff=0` | target 0 (via composite) == the binary baseline frame, element-wise |
| `probe L/M/R ... expect ...` | aux target palette: (255,0,0)/(0,255,0)/(0,0,255) at the three quad centers |
| `aux cleared=N content=M` | both the (0,0,0,255) clear AND fragment content present (non-vacuity) |
| `precedence framediff=0` | with the USER knob also ON the MRT variant still wins (frame == binary baseline; user bytes appear nowhere) |
| `determinism scene/aux framediff=0` | double-run identity on BOTH targets |
| `invalid knob refused` | `hd_use_mrt(2)` / `hd_use_mrt(-1)` refuse closed |
| BMP byte-identity | `/tmp/mrt-demo-aux.bmp` identical across two independent process runs |

## Conventions exercised

Full table in `packages/niubee.host/render3d_common.h`, MRT section. Summary:

- **Target 0**: scene color, BGRA8Unorm, UNCHANGED (`h->scene_view`). The MRT
  fragment stage replicates `fs_mesh`'s shading verbatim (albedo + Lambert +
  shadow factor), so target 0's content is byte-identical to the binary
  variant's output for the same scene.
- **Target 1**: the auxiliary view, BGRA8Unorm, module-owned (created lazily
  from the init-fixed dimensions). Content: `vec4f(i.nrm, 1.0)` (raw normal
  components; the UNORM domain clamps negatives — every witness here uses
  non-negative axis normals, so the oracle bytes are exact).
- **Fragment entry**: the struct-return shape (the naga v29-verified MRT form):
  `@fragment fn fs_mrt(i: VsOut) -> FragOut` with
  `FragOut { @location(0) c0: vec4f, @location(1) c1: vec4f }`. The comma-
  separated multi-value return syntax is NOT implemented in naga v29 (Phase-0
  probe finding).
- **Precedence**: MRT > USER > PBR > cascade > PCF > binary. While the MRT
  knob is ON the other knobs are ignored for main-mesh draws (the user WGSL
  contract is single-output; composing it with MRT would rely on undocumented
  leniency and yield a meaningless auxiliary view — documented decision).
- **Failure contract**: the creation windows are counter-gated (the R117
  Phase-0 contract); an out-of-domain knob value refuses closed; the lane
  latches its first creation failure (an OFF→ON knob transition resets it).

The authoritative numeric validation lives in `scripts/host-depth-check.sh`
section V; this demo carries the consumer-facing chain.