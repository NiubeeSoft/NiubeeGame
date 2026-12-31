# shader-demo — Arc C user-editable shaders (consumer demo)

Headless proof of the host lane's user-fragment surface: a normal-debug
palette scene (three disjoint quads, one constant normal each) rendered
through a USER-PROVIDED fragment shader, with exact per-quad byte oracles,
a double-run determinism check, a BMP witness
(`/tmp/shader-demo-normal.bmp`), and the Phase-0 invalid-shader contract at
the consumer level (invalid source registers CPU-side; the enabled draw fails
closed; re-registering resets the compile latch).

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
section):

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

`probe_abort_trap.c` is the Phase-0 standalone probe (21 modes, each in its
own process) that established the dual-path error mechanism on real Metal;
build it like:

```sh
cc -O1 -o probe probe_abort_trap.c \
   -I../../packages/niubee.host/vendor/include \
   -L../../packages/niubee.host/vendor/lib -lwgpu_native -lm
DYLD_LIBRARY_PATH=../../packages/niubee.host/vendor/lib ./probe cb-invalid-wgsl
```