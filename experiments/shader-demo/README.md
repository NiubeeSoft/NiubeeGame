# shader-demo — Arc C user-editable shaders (consumer demo)

Headless proof of the host lane's user-shader surface: a normal-debug
palette scene (three disjoint quads, one constant normal each) rendered
through a USER-PROVIDED fragment shader (plus the R251 OPTIONAL user vertex
stage - see below), with exact per-quad byte oracles, a double-run
determinism check, BMP witnesses (`/tmp/shader-demo-normal.bmp` + the R251
`/tmp/shader-demo-vsdisp.bmp`), and the Phase-0 invalid-shader contract at
the consumer level (invalid source registers CPU-side; the enabled draw fails
closed; re-registering resets the compile latch - on BOTH the fragment and
the vertex side).

Run the check: `sh scripts/shader-demo-check.sh` (mac/linux GPU legs; other
OSes skip with exit 0 — standing gaps).

## How a user writes a shader

The engine supplies a FIXED prelude (the main pipeline's `vs_mesh` vertex
stage + the full six-binding table). Your source appends after it and must
define the conventional fragment entry point:

```wgsl
@fragment fn fs_user(i: VsOut) -> @location(0) vec4f {
    return vec4f(i.nrm, 1.0);   // normal-debug: each face reads its axis color
}
```

What you get (full table in `packages/niubee.host/render3d_common.h`, Arc C
section; the R251 OPTIONAL vertex stage is documented below):

| binding | declaration (prelude supplies it)        | content                          |
|---------|------------------------------------------|----------------------------------|
| 0       | `var<uniform> vp: VP`                    | 144B: `m` mat4x4f @0, `lvp` mat4x4f @64 (light view-proj), `light` vec3f @128, `ambient` f32 @140 |
| 1       | `var tex: texture_2d<f32>`               | albedo atlas                     |
| 2       | `var samp: sampler`                      | atlas sampler                    |
| 3       | `var shadow_tex: texture_depth_2d`       | selected slot's shadow map       |
| 4       | `var csamp: sampler_comparison`          | Less comparison sampler          |
| 5       | `var<uniform> biasu: BiasU`              | 8B `{bias: f32}`                 |

`VsOut` interpolants: `clip: vec4f` (builtin position), `nrm: vec3f`,
`uv: vec2f`, `lsp: vec4f` (light-space position). Vertex inputs are the
standing stride-32 layout: `pos` @location(0), `nrm` @location(1), `uv`
@location(2). Color target BGRA8Unorm; depth attachment unchanged.

You may USE any SUBSET of the bindings (probe-verified legal on real Metal
v29) — declare only what your fragment reads. Do NOT redefine prelude symbols
(duplicate definitions fail the gated compile closed).

## Usage (Blood)

```blood
if niubee.host.hd_set_user_shader(src) {          // CPU-side register (gates: non-empty, <= 64 KiB, mentions fs_user)
    if niubee.host.hd_use_user_shader(1) {        // opt-in knob (DEFAULT OFF = built-ins everywhere)
        // ... draws now run through the user variant (precedence: user > PBR > cascade > PCF > binary)
        niubee.host.hd_use_user_shader(0)         // restore
    }
}
```

Failure contract (Phase-0 probe record in `scripts/host-depth-check.sh`'s
header): compilation is lazy at the first enabled draw and GATED on the
engine-wide error counter — any naga parse/semantic error FAILS THE DRAW
CLOSED (rc 1, diagnostic logged, default lanes untouched, one diagnostic per
bad registration via the compile latch). Residual always-fatal library classes
(unmapped reads, submit-over-mapped, use-of-invalid-handle) are unreachable
from this surface by construction.

## R251: Optional user vertex stage

The registered source may ALSO carry a vertex stage. When it MENTIONS
`vs_user` (the mention gate mirrors the `fs_user` gate - any valid source
defining the entry contains the string), the engine selects
`@vertex fn vs_user(i: VsIn) -> VsOut` as the pipeline's VERTEX entry instead
of the fixed prelude's `vs_mesh`; a source without the mention keeps `vs_mesh`
byte-identically (the standing default). The user vertex stage owns EVERY
`VsOut` interpolant:

```wgsl
@vertex fn vs_user(i: VsIn) -> VsOut {
    var o: VsOut;
    var p = i.pos * 0.5;               // example: scale about the origin
    o.clip = vp.m * vec4f(p, 1.0);
    o.nrm = i.nrm;
    o.uv = i.uv;
    o.lsp = vp.lvp * vec4f(p, 1.0);    // light-space position
    return o;
}
@fragment fn fs_user(i: VsOut) -> @location(0) vec4f {
    return vec4f(i.nrm, 1.0);
}
```

The demo witnesses this with a scaled palette (the three quad centers move to
-0.75 / 0 / +0.75; the displaced-center probes read the axis colors EXACTLY,
the original outer centers read the CLEAR color - the geometry provably moved
- and the frame differs from the fragment-only palette: teeth), the invalid-
vertex fail-closed contract (register CPU-side / draw fails closed / scene
no-mutation / recovery byte-identical), and the FALLBACK NEUTRALITY
(re-registering the fragment-only source restores `vs_mesh` BYTE-IDENTICALLY
to the palette frame). The second BMP witness is
`/tmp/shader-demo-vsdisp.bmp`.

LIMITATION (documented decision): the USER+uv1 lane always keeps its fixed
`vs_mesh_user_uv1` vertex stage - the extended lane's `VsIn`/`VsOut` shapes are
lane-specific, so one user vertex source cannot serve both lanes; a registered
`vs_user` definition is inert there (never selected).

`probe_abort_trap.c` is the Phase-0 standalone probe (21 modes, each in its
own process) that established the dual-path error mechanism on real Metal;
build it like:

```sh
cc -O1 -o probe probe_abort_trap.c \
   -I../../packages/niubee.host/vendor/include \
   -L../../packages/niubee.host/vendor/lib -lwgpu_native -lm
DYLD_LIBRARY_PATH=../../packages/niubee.host/vendor/lib ./probe cb-invalid-wgsl
```