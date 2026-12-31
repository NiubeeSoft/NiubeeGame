#!/bin/sh
# U2 route B (round 96) signed-off host depth lane - native end-to-end check.
#
# WHAT THIS VERIFIES (the signed-off surface added this round):
#   leg 1  workspace parse health (`blood check`).
#   leg 2  regression: demo3d still builds and renders through the EXISTING
#          FFI chain (NiubeeRender3d.nh_draw_mesh_3d -> nh3d_draw_mesh),
#          proving the additive C/Blood changes broke nothing.
#   leg 3  C-harness end-to-end on real hardware (test_host.c precedent):
#          compiles a harness against the host TU + render3d_common.c and
#          asserts - fail-closed probe BEFORE init (rc 0); signed-off probe
#          live after init + atlas upload (bit0); invalid-descriptor refusals
#          (nmesh=0, nmesh>limit, stream overflow, NULL pointer -> rc 1);
#          and the occlusion scene rendered through nh3d_draw_mesh_list_3d:
#          near red quad drawn FIRST (clear), far blue quad SECOND - only a
#          working depth buffer keeps the near quad visible at center (THE
#          TEETH: without depth testing the far quad would overwrite it).
#          Readback pixels asserted element-wise (BGRA), never folded hashes.
#          ROUND 98 EXTENSION (U2 sampleable-depth sign-off): cap bit1 must
#          report the depth texture sampleable, and the nh3d_depth_sample_3d
#          pass must make the depth content readable through the existing
#          composite/copy-pixels path - near-quad center depth STRICTLY
#          smaller than far-quad ring depth (absolute ordering teeth), both
#          inside (0,1), cleared background exactly 1.0.
#          ROUND 99 EXTENSION (U2 depth-readback sign-off): cap bit2 must
#          report CopySrc depth readback live, and nh3d_depth_readback_3d
#          must hand back EXACT f32 depths: (a) ordering near<far<bg still
#          holds, (b) PRECISION WITNESS - the f32 readback differs from the
#          8-bit BGRA round-trip at the near probe AND sits off the 8-bit
#          grid (rn*255 fractional), (c) every sample within [0,1],
#          background exactly 1.0, (d) refusal forms (max_samples=0 / NULL
#          out -> 0) and the truncation count form.
#   leg 4  Blood-level end-to-end: a throwaway workspace (temp dir, zero repo
#          mutation) builds a mini package that drives the NiubeeDepth3d
#          service THROUGH the hd_ wrapper (host_depth.blood) - probe, batched
#          two-cube depth-tested draw, composite, readback, element-wise
#          occlusion asserts with self-calibrated tile colors. This is the
#          only leg that exercises Blood -> extern service -> C -> GPU ->
#          readback as one chain.
#          ROUND 98 EXTENSION: the same depth-sampling chain through
#          hd_depth_sampleable / hd_depth_sample with absolute near<far
#          depth-ordering asserts at probe pixels.
#          ROUND 99 EXTENSION: the same chain through
#          hd_depth_readback_available / hd_depth_readback with ordering,
#          bounds, projection-matched value and precision-witness asserts
#          (f32 readback vs the 8-bit round-trip byte).
#
# WHY NATIVE-ONLY (documented gaps, do NOT fake these legs):
#   - Windows: the win host lacks the offscreen readback family
#     (nh_init_offscreen/nh_copy_pixels/nh_pixel_bytes), so end-to-end pixel
#     verification is unavailable there (VM checklist fact). The signed-off
#     wrappers exist on win (real implementations rendering into the window
#     target), they just cannot be pixel-verified headlessly.
#   - wasip1: GPU paths cannot be verified under wasm (perf-demo single-leg
#     precedent).
#   - GPU-less CI runners: a Blood test that CALLS a host service would
#     hard-link wgpu-native and dyld-crash the ubuntu `blood test` job at
#     process load - which is why this feature ships NO Blood test file in
#     the workspace suite (packages/niubee.host tests proved to pull the
#     package's c_sources into every test binary) and verification lives here
#     instead, gated on the vendor library being present.
#
# PLACEMENT NOTE: the round-96 plan asked for runtime/host_depth.blood +
# runtime/host_depth_tests.blood. The CI separation lint (.github/workflows/
# ci.yml "engine/demo separation lint") forbids host-layer references under
# runtime/, and a runtime-declared extern service cannot be provided there at
# all (runtime/package.blood declares no .Ffi capability; its deps carry no
# allow_ffi - both verified by probe during the round). The wrapper therefore
# lives in packages/niubee.host/host_depth.blood (hd_ prefix kept), and this
# script carries the verification the task allowed as the alternative.
#
# REQUIREMENTS: blood toolchain on PATH; vendor wgpu-native fetched
# (scripts/fetch-wgpu.sh) for the platform; X11 dev headers on the linux leg.
# Exits non-zero on any mismatch. Teeth record (round 96): mutating the
# Blood leg's center expectation from the near tile to the far tile made the
# check FAIL (exit 1, delta 153 > 6) before reverting - the occlusion assert
# has teeth. Teeth record (round 98, U2 sampleable-depth): (A) inverting the
# C-harness ordering assert (dn < df -> dn > df) made the check FAIL (exit 1
# at leg 3) before reverting; the FIRST mutant run exposed a missing failure
# gate after the new depth section (it printed FAIL but exited 0) - fixed by
# gating g_fails before "checks green", then the mutant failed as required.
# (B) inverting the Blood leg's ordering assert (dn >= df -> df >= dn) made
# the check FAIL (exit 1 at leg 4, near=221 far=241) before reverting - both
# depth-ordering asserts have teeth.
# Teeth record (round 99, U2 depth-readback): four independent mutations,
# each confirmed firing before reverting - (A) leg-3 ordering inverted
# (rn < rf -> rn > rf): FAIL exit 1 at leg 3 ("readback ordering
# near<far<bg"); (B) leg-3 precision witness flipped to EXPECT the quantized
# value (dq > 1e-6 -> dq <= 1e-6): FAIL exit 1 at leg 3 ("f32 readback
# differs from 8-bit quantized value") - a full-precision readback cannot
# satisfy a quantization expectation; (C) leg-4 ordering inverted (rn >= rf
# -> rn <= rf): FAIL exit 1 at leg 4 (near=0.8685352 far=0.944802);
# (D) leg-4 precision witness flipped (dqn <= 1e-6 -> dqn > 1e-6): FAIL
# exit 1 at leg 4 (dqn=0.001868546). Both the ordering and the precision
# witness have teeth on BOTH legs.
set -eu
cd "$(dirname "$0")/.."
export PATH="$HOME/.blood/bin:$PATH"
REPO=$PWD
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

OS=$(uname -s)
case "$OS" in
  Darwin)
    HOST_SRC="packages/niubee.host/host.m"
    VENDOR_DIR="packages/niubee.host/vendor"
    WGPU_LIB="libwgpu_native.dylib"
    LIBENV_VAR="DYLD_LIBRARY_PATH"
    HOST_LIBS="-lwgpu_native -lm -framework Cocoa -framework QuartzCore -framework Metal -framework IOKit -framework AppKit"
    ;;
  Linux)
    HOST_SRC="packages/niubee.host/host_linux.c"
    VENDOR_DIR="packages/niubee.host/vendor-linux"
    WGPU_LIB="libwgpu_native.so"
    LIBENV_VAR="LD_LIBRARY_PATH"
    HOST_LIBS="-lwgpu_native -ldl -lpthread -lm -lX11"
    ;;
  *)
    echo "SKIP: $OS has no native GPU host leg (see header: win-offscreen readback gap; wasip1 GPU gap)."
    exit 0
    ;;
esac

if [ ! -f "$VENDOR_DIR/lib/$WGPU_LIB" ]; then
  echo "FAIL: $VENDOR_DIR/lib/$WGPU_LIB missing - run scripts/fetch-wgpu.sh first."
  exit 1
fi

echo "== leg 1: workspace parse health =="
blood check

echo "== leg 2: existing FFI chain regression (demo3d) =="
blood build demo.three.main --dev -o "$WORK/demo3d"
# dbg() reports on stderr - merge before grepping.
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/demo3d" 2>&1 | grep -q "rendered 14 frames"
echo "leg 2 ok: demo3d rendered 14 frames"

echo "== leg 3: signed-off C surface end-to-end (harness) =="
cat > "$WORK/hd_check.c" << 'CEOF'
// U2 route B (round 96) signed-off host depth lane - C harness (compiled
// against the host TU + render3d_common.c; test_host.c precedent). Asserts:
//   A. fail-closed probe BEFORE any host init (rc 0),
//   B. signed-off probe live after init + atlas upload (bit0),
//   C. invalid-descriptor refusals (C twin of hd_list_valid in host_depth.blood),
//   D. depth-tested occlusion through nh3d_draw_mesh_list_3d: near red quad
//      FIRST (clear_first=1), far blue quad SECOND - only a working depth
//      buffer keeps the near quad visible at center (THE TEETH: without depth
//      testing the far quad would overwrite it),
//   E. element-wise readback asserts (BGRA layout: byte0=B, byte1=G, byte2=R).
//   F. U2 sampleable-depth sign-off (round 98): cap bit1 live, the
//      nh3d_depth_sample_3d pass readable through composite/copy-pixels, and
//      absolute depth-ordering asserts (near < far at probe pixels).
//   G. U2 depth-readback sign-off (round 99): cap bit2 live, exact f32
//      readback via nh3d_depth_readback_3d - ordering near<far<bg, values
//      matching the scene projection, PRECISION WITNESS vs the 8-bit
//      round-trip (differs from dn/255 AND off the 8-bit grid), all samples
//      within [0,1], background exactly 1.0, refusal/truncation forms.
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <math.h>

extern int nh_init_offscreen(int w, int h);
extern int nh_upload_atlas(const uint8_t *px, uint32_t w, uint32_t h);
extern void nh_set_gi(float amb);
extern int nh_composite(void);
extern int nh_copy_pixels(uint8_t *dst, size_t n);
extern uint64_t nh_pixel_bytes(void);
extern int nh3d_depth_probe(void);
extern int nh3d_draw_mesh_list_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                                  const uint64_t *vert_off, const uint64_t *vert_n,
                                  const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                                  const float *view_proj, const float *light, float ambient, int clear_first);
extern int nh3d_depth_sample_3d(void);
extern int nh3d_depth_readback_3d(float *out, uint64_t max_samples);

#define W 64
#define H 64
static int g_fails = 0;
#define CHECK(cond, msg) do { if (!(cond)) { printf("[hdcheck] FAIL: %s\n", msg); g_fails++; } } while (0)

// Solid-color RGBA8 atlas (8x8 grid of 32px cells): tile 0 red, tile 1 blue,
// rest mid-gray. Tile t occupies u,v in [(t%8)/8,(t%8+1)/8] x [(t/8)/8,(t/8+1)/8],
// matching uv_cell() in runtime/mesh3d.blood.
static void make_atlas(uint8_t *px) {
    memset(px, 0, (size_t)256 * 256 * 4);
    for (int y = 0; y < 256; y++) {
        for (int x = 0; x < 256; x++) {
            int t = (y / 32) * 8 + (x / 32);
            uint8_t r = 128, g = 128, b = 128;
            if (t == 0) { r = 255; g = 0; b = 0; }
            else if (t == 1) { r = 0; g = 0; b = 255; }
            size_t i = ((size_t)y * 256 + (size_t)x) * 4;
            px[i] = r; px[i + 1] = g; px[i + 2] = b; px[i + 3] = 255;
        }
    }
}

// Camera-facing quad: center (0,0,zc), half-size hs, normal +Z (toward the
// camera at origin looking down -Z), CCW winding seen from +Z (front face;
// the pipeline culls Back with frontFace CCW). UVs cover atlas tile fully.
static void add_quad(float *v, uint16_t *idx, int base_v, int base_i,
                     float zc, float hs, int tile) {
    float tu = (float)((tile % 8) / 8.0f);
    float tv = (float)((tile / 8) / 8.0f);
    float du = 1.0f / 8.0f;
    float xs[4] = { -hs, hs, hs, -hs };
    float ys[4] = { -hs, -hs, hs, hs };
    float us[4] = { tu, tu + du, tu + du, tu };
    float vs[4] = { tv, tv, tv + du, tv + du };
    for (int k = 0; k < 4; k++) {
        float *p = v + (base_v + k) * 8;
        p[0] = xs[k]; p[1] = ys[k]; p[2] = zc;
        p[3] = 0.0f; p[4] = 0.0f; p[5] = 1.0f;
        p[6] = us[k]; p[7] = vs[k];
    }
    idx[base_i + 0] = (uint16_t)base_v; idx[base_i + 1] = (uint16_t)(base_v + 1); idx[base_i + 2] = (uint16_t)(base_v + 2);
    idx[base_i + 3] = (uint16_t)base_v; idx[base_i + 4] = (uint16_t)(base_v + 2); idx[base_i + 5] = (uint16_t)(base_v + 3);
}

// Perspective projection mirroring runtime/math3d.blood mat4_perspective
// (column-major GL/WebGPU layout; view = identity for the origin camera).
static void perspective(float *m, float fovy, float aspect, float znear, float zfar) {
    memset(m, 0, 16 * sizeof(float));
    float f = 1.0f / tanf(fovy * 0.5f);
    m[0] = f / aspect;
    m[5] = f;
    m[10] = (zfar + znear) / (znear - zfar);
    m[11] = -1.0f;
    m[14] = (2.0f * zfar * znear) / (znear - zfar);
}

int main(void) {
    // A. fail-closed probe BEFORE any host init.
    CHECK(nh3d_depth_probe() == 0, "probe must be 0 before init");

    if (!nh_init_offscreen(W, H)) { printf("[hdcheck] FAIL: nh_init_offscreen\n"); return 1; }

    uint8_t atlas[256 * 256 * 4];
    make_atlas(atlas);
    CHECK(nh_upload_atlas(atlas, 256, 256) > 0, "atlas upload");
    nh_set_gi(1.0f); // pure passthrough through fs_comp (black light target)

    // B. signed-off probe live after init + atlas upload (the probe mirrors
    // nh_draw_mesh's preconditions: the depth-tested pipeline binds the atlas).
    int caps = nh3d_depth_probe();
    CHECK((caps & 1) != 0, "depth-stencil bit must be set after init+atlas");
    printf("[hdcheck] caps=%d\n", caps);

    // Scene streams: near red quad (tile 0) + far blue quad (tile 1).
    // INDEX CONTRACT: each mesh's indices are 0-based relative to its own
    // sub-range (the C core copies sub-ranges to buffer offset 0), so both
    // quads are built with base_v=0/base_i=0 at their stream positions and
    // described by exact counts (4 verts / 6 idx each).
    static float verts[2 * 4 * 8];
    static uint16_t idx[2 * 6];
    add_quad(verts, idx, 0, 0, -2.0f, 0.5f, 0);  // mesh 0: near, red
    add_quad(verts + 32, idx + 6, 0, 0, -6.0f, 2.5f, 1); // mesh 1: far, blue (verts 4..7, relative idx)
    const uint64_t voff[2] = { 0, 4 }, vn[2] = { 4, 4 };
    const uint64_t ioff[2] = { 0, 6 }, inn[2] = { 6, 6 };
    float vp[16];
    perspective(vp, 1.0471976f, 1.0f, 0.1f, 100.0f);
    float light[3] = { 0.5f, 0.8f, 0.3f };
    float ln = sqrtf(0.25f + 0.64f + 0.09f);
    light[0] /= ln; light[1] /= ln; light[2] /= ln;

    // C. invalid-descriptor refusals (fail closed; frame untouched).
    CHECK(nh3d_draw_mesh_list_3d(verts, 16, idx, 12, voff, vn, ioff, inn, 0, vp, light, 1.0f, 1) == 1, "nmesh=0 refused");
    CHECK(nh3d_draw_mesh_list_3d(verts, 16, idx, 12, voff, vn, ioff, inn, 9, vp, light, 1.0f, 1) == 1, "nmesh=9 refused");
    const uint64_t vbo[2] = { 0, 12 }, vbn[2] = { 8, 8 }; // 12+8 > 16 -> overflow refused
    CHECK(nh3d_draw_mesh_list_3d(verts, 16, idx, 12, vbo, vbn, ioff, inn, 2, vp, light, 1.0f, 1) == 1, "vert overflow refused");
    CHECK(nh3d_draw_mesh_list_3d(NULL, 16, idx, 12, voff, vn, ioff, inn, 2, vp, light, 1.0f, 1) == 1, "null verts refused");

    // D. the signed-off batched draw: near FIRST (clear), far SECOND.
    CHECK(nh3d_draw_mesh_list_3d(verts, 16, idx, 12, voff, vn, ioff, inn, 2, vp, light, 1.0f, 1) == 0, "batched draw rc");
    CHECK(nh_composite() == 0, "composite rc");

    // E. readback + element-wise occlusion asserts (BGRA: byte0=B, byte1=G, byte2=R).
    uint64_t n = nh_pixel_bytes();
    CHECK(n == (uint64_t)(W * H * 4), "pixel bytes");
    static uint8_t px[W * H * 4];
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "copy pixels");
    if (g_fails != 0) { printf("[hdcheck] %d failure(s) before asserts\n", g_fails); return 1; }
    // BGRA pixel access: channel c (0=B, 1=G, 2=R, 3=A) of pixel (x, y).
    #define PXC(x, y, c) (px[((size_t)(y) * W + (size_t)(x)) * 4 + (size_t)(c)])
    // Center: the near quad must survive the depth test (red dominant).
    CHECK(PXC(32, 32, 2) > 150 && (int)PXC(32, 32, 2) - (int)PXC(32, 32, 0) > 100, "center pixel red (near occludes far via depth)");
    // Ring band (outside the near silhouette, inside the far quad): blue.
    CHECK((int)PXC(50, 32, 0) - (int)PXC(50, 32, 2) > 100 && PXC(50, 32, 0) > 150, "ring pixel (50,32) blue");
    CHECK((int)PXC(14, 32, 0) - (int)PXC(14, 32, 2) > 100 && PXC(14, 32, 0) > 150, "ring pixel (14,32) blue");
    CHECK((int)PXC(32, 50, 0) - (int)PXC(32, 50, 2) > 100 && PXC(32, 50, 0) > 150, "ring pixel (32,50) blue");
    CHECK((int)PXC(32, 14, 0) - (int)PXC(32, 14, 2) > 100 && PXC(32, 14, 0) > 150, "ring pixel (32,14) blue");
    // Whole-frame counters (element-wise scan, never a folded hash): both
    // quads' contributions present; a depth-broken frame would erase red.
    int red_n = 0, blue_n = 0;
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            uint8_t rr = PXC(x, y, 2), bb = PXC(x, y, 0);
            if (rr > 150 && rr > bb && (int)rr - (int)bb > 100) red_n++;
            if (bb > 150 && bb > rr && (int)bb - (int)rr > 100) blue_n++;
        }
    }
    CHECK(red_n > 100 && blue_n > 100, "occlusion pattern counters");
    printf("[hdcheck] red=%d blue=%d\n", red_n, blue_n);
    if (g_fails != 0) { printf("[hdcheck] %d failure(s) before depth section\n", g_fails); return 1; }
    // F. U2 sampleable-depth sign-off (round 98): cap bit1 must report the
    // depth texture sampleable, and the depth-sampling pass must make the
    // depth content readable through the existing composite/copy-pixels path
    // (gi=1 passthrough set above; light target black from the clear_first
    // draw). Depth-ordering teeth: the near quad's center-pixel depth must be
    // STRICTLY SMALLER than the far quad's ring-pixel depth (nearer occludes
    // farther => smaller depth) - absolute, no calibration window. The cleared
    // background must read exactly 1.0 (byte 255).
    CHECK((nh3d_depth_probe() & 2) != 0, "sampleable bit set (round 98)");
    CHECK(nh3d_depth_sample_3d() == 0, "depth-sample pass rc");
    CHECK(nh_composite() == 0, "composite rc (depth viz)");
    CHECK(nh_copy_pixels(px, (size_t)n) == 0, "copy pixels (depth viz)");
    uint8_t dn = PXC(32, 32, 2);   // near quad center (red tile region)
    uint8_t df = PXC(50, 32, 2);   // far quad ring (blue tile region)
    uint8_t db = PXC(2, 2, 2);     // background: cleared depth = 1.0
    printf("[hdcheck] depth near=%u far=%u bg=%u\n", (unsigned)dn, (unsigned)df, (unsigned)db);
    CHECK(dn < df, "near depth strictly smaller than far depth");
    CHECK(dn > 0 && dn < 255, "near depth inside (0,1)");
    CHECK(df > 0 && df < 255, "far depth inside (0,1)");
    CHECK(db == 255, "background depth reads cleared 1.0");
    // G. U2 depth-readback sign-off (round 99): cap bit2 must report the
    // CopySrc readback lane live, and nh3d_depth_readback_3d must hand back
    // EXACT f32 depths. Re-render the occlusion scene first for determinism
    // (the sample pass left the depth texture untouched, but a fresh
    // clear+draw makes the geometry below unambiguous). Count-form rc:
    // positive = samples written, 0 = closed (documented in render3d_common.h).
    CHECK((nh3d_depth_probe() & 4) != 0, "readback bit set (round 99)");
    CHECK(nh3d_draw_mesh_list_3d(verts, 16, idx, 12, voff, vn, ioff, inn, 2, vp, light, 1.0f, 1) == 0, "re-draw rc");
    static float dr[W * H];
    int nr = nh3d_depth_readback_3d(dr, (uint64_t)(W * H));
    CHECK(nr == W * H, "readback sample count");
    // Refusal forms (fail closed: 0 = closed, never partial garbage).
    CHECK(nh3d_depth_readback_3d(dr, 0) == 0, "max_samples=0 refused");
    CHECK(nh3d_depth_readback_3d(NULL, (uint64_t)(W * H)) == 0, "null out refused");
    CHECK(nh3d_depth_readback_3d(dr, 16) == 16, "truncated readback count");
    // Expected NDC-z from the scene projection (mirrors the shader's f32
    // math; view = identity, quad at constant view z): clip_z = m10*(-zc)
    // + m14, w = zc, NDC-z = clip_z / w (WebGPU z range [0,1]).
    float m10 = (100.0f + 0.1f) / (0.1f - 100.0f);
    float m14 = (2.0f * 100.0f * 0.1f) / (0.1f - 100.0f);
    float en = (m10 * -2.0f + m14) / 2.0f;   // near quad, z=-2 (~0.9019019)
    float ef = (m10 * -6.0f + m14) / 6.0f;   // far quad, z=-6  (~0.9686353)
    float rn = dr[32 * 64 + 32];             // near probe (quad center)
    float rf = dr[32 * 64 + 50];             // far probe (ring pixel)
    float rb = dr[2 * 64 + 2];               // background probe (cleared)
    printf("[hdcheck] readback near=%.9f want=%.9f far=%.9f want=%.9f bg=%.9f (8bit near=%u)\n",
           (double)rn, (double)en, (double)rf, (double)ef, (double)rb, (unsigned)dn);
    CHECK(fabsf(rn - en) <= 0.0002f, "near readback matches projection");
    CHECK(fabsf(rf - ef) <= 0.0002f, "far readback matches projection");
    // (a) ORDERING still holds through the exact path: near < far < bg.
    CHECK(rn < rf && rf < rb, "readback ordering near<far<bg");
    // (b) FULL-PRECISION WITNESS: the f32 readback differs from the 8-bit
    // BGRA round-trip at the near probe (dn = round(depth*255) from the
    // grayscale path above), and rn*255 sits OFF the 8-bit grid - neither
    // is possible for a quantized value.
    float qn = (float)dn / 255.0f;
    float dq = fabsf(rn - qn);
    // Distance to the NEAREST 1/255 grid point, in quantization-step units:
    // any 8-bit-quantized value sits exactly ON the grid (distance 0); the
    // calibrated scene's true depth (~229.985 steps) sits ~0.015 steps off.
    // Threshold 0.001 keeps a wide margin below the scene's value while
    // staying orders above the exact-zero a quantized value would give.
    float frac = fabsf(rn * 255.0f - rintf(rn * 255.0f));
    printf("[hdcheck] witness |f32-8bit|=%.9f grid-dist=%.6f\n", (double)dq, (double)frac);
    CHECK(dq > 0.000001f, "f32 readback differs from 8-bit quantized value");
    CHECK(frac > 0.001f, "readback off the 8-bit quantization grid");
    // (c) BOUNDS: every sample within [0,1]; the background probe reads the
    // cleared depth exactly 1.0.
    int oob = 0;
    for (int k = 0; k < W * H; k++) { if (dr[k] < 0.0f || dr[k] > 1.0f) oob++; }
    CHECK(oob == 0, "all readback depths within [0,1]");
    CHECK(rb == 1.0f, "background readback exactly 1.0");
    if (g_fails != 0) { printf("[hdcheck] %d failure(s)\n", g_fails); return 1; }
    printf("[hdcheck] checks green\n");
    return 0;
}
CEOF
cc -O1 -o "$WORK/hd_check" "$WORK/hd_check.c" "$HOST_SRC" packages/niubee.host/render3d_common.c \
   -I"$VENDOR_DIR/include" -L"$VENDOR_DIR/lib" $HOST_LIBS
env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/hd_check"

echo "== leg 4: Blood-level end-to-end (hd_ wrapper via throwaway workspace) =="
WS="$WORK/ws"
mkdir -p "$WS/packages" "$WS/hdexp"
# Real-directory copies (symlinks are rejected by the workspace loader);
# APFS clones where available, plain copies otherwise. Exclude the unused
# vendor variants + stale binaries to keep the copy small.
cp -Rc "$REPO/runtime" "$WS/runtime" 2>/dev/null || cp -R "$REPO/runtime" "$WS/runtime"
cp -Rc "$REPO/packages/niubee.host" "$WS/packages/niubee.host" 2>/dev/null || cp -R "$REPO/packages/niubee.host" "$WS/packages/niubee.host"
rm -rf "$WS/packages/niubee.host/vendor-win" "$WS/packages/niubee.host/vendor-android" \
       "$WS/packages/niubee.host/test_host" "$WS/packages/niubee.host/libnh.dylib"
printf 'Workspace { members: ["runtime", "packages/*", "hdexp"] }\n' > "$WS/workspace.blood"
cat > "$WS/hdexp/package.blood" << 'PEOF'
Package {
    name: "hd.check"
    version: "0.1.0"
    deps: [
        Dep { name: "niubee.runtime" }
        Dep { name: "niubee.host", allow_ffi: true }
    ]
}
PEOF
cat > "$WS/hdexp/main.blood" << 'BEOF'
namespace hd.check

// U2 route B (round 96) signed-off host depth lane - Blood-level end-to-end
// leg: drives the NiubeeDepth3d service through the hd_ wrapper
// (host_depth.blood) over the offscreen host, renders a near-red-cube /
// far-blue-cube scene with the near cube drawn FIRST (clear) and the far cube
// SECOND, and asserts element-wise that only a working depth buffer keeps the
// near cube visible at center (without depth testing the far cube would
// overwrite it - the teeth of this check). Expected tile colors are read back
// from the uploaded atlas itself (self-calibrating, no duplicated color
// table). Teeth record (round 96): comparing the center against the FAR tile
// instead made this leg FAIL (exit 1) before reverting.
// ROUND 98 EXTENSION (U2 sampleable-depth sign-off): after the color asserts,
// hd_depth_sampleable / hd_depth_sample run the depth-sampling pass and the
// readback must show the near cube's center-pixel depth STRICTLY SMALLER than
// the far cube's ring-pixel depth (absolute ordering teeth), both strictly
// inside (0,1).

pub fn main() -> u8 {
    provide { niubee.host.NiubeeHost } {
        provide { niubee.host.NiubeeRenderTex } {
            provide { niubee.host.NiubeeRenderLight } {
                provide { niubee.host.NiubeeDepth3d } {
                    run()
                }
            }
        }
    }
}

fn run() -> u8 needs { niubee.host.NiubeeHost, niubee.host.NiubeeRenderTex, niubee.host.NiubeeRenderLight, niubee.host.NiubeeDepth3d } {
    // Wrapper contract (pure, pre-init): documented rc mapping.
    if !niubee.host.hd_rc_ok(niubee.host.HD_RC_OK) { dbg("hdcheck: rc ok broken"); return 1u8 }
    if niubee.host.hd_rc_ok(niubee.host.HD_RC_FAIL) { dbg("hdcheck: rc fail-open broken"); return 1u8 }

    if niubee.host.NiubeeHost.nh_init_offscreen(64, 64) <= 0 {
        dbg("hdcheck: offscreen init failed")
        return 1u8
    }
    let atlas = niubee.runtime.synth_atlas()
    if niubee.host.NiubeeRenderTex.nh_upload_atlas(atlas.view_of(), niubee.runtime.ATLAS_PX, niubee.runtime.ATLAS_PX) <= 0 {
        dbg("hdcheck: atlas upload failed")
        return 1u8
    }
    // Signed-off capability probe through the wrapper (fail closed). Probe
    // runs AFTER init + atlas upload: the depth-tested pipeline binds the
    // atlas, so the probe mirrors nh_draw_mesh's preconditions (before the
    // atlas exists it correctly reports 0/unavailable).
    if !niubee.host.hd_depth_available() {
        dbg("hdcheck: depth lane unavailable on this host")
        return 1u8
    }
    // Pure 3D passthrough through fs_comp: black light target + ambient 1.
    niubee.host.NiubeeRenderLight.nh_set_gi(1.0f32)

    // Scene: near red cube (tile 6) at z=-2, far blue cube (tile 3) at z=-6.
    let near = niubee.runtime.mesh_cube_tile(niubee.runtime.v3(0.0f32, 0.0f32, -2.0f32), 0.5f32, 6u64)
    let far = niubee.runtime.mesh_cube_tile(niubee.runtime.v3(0.0f32, 0.0f32, -6.0f32), 2.5f32, 3u64)
    let vv = Vec.new<f32>()
    niubee.runtime.mesh_flatten(near, mut vv)
    niubee.runtime.mesh_flatten(far, mut vv)
    let ii = Vec.new<u16>()
    niubee.runtime.mesh_indices_u16(near, mut ii)
    niubee.runtime.mesh_indices_u16(far, mut ii)
    // Mesh-list descriptors: two 24-vert / 36-idx sub-ranges of the streams.
    let vo = Vec.new<u64>()
    vo.push(0u64)
    vo.push(24u64)
    let vn = Vec.new<u64>()
    vn.push(24u64)
    vn.push(24u64)
    let io = Vec.new<u64>()
    io.push(0u64)
    io.push(36u64)
    let inn = Vec.new<u64>()
    inn.push(36u64)
    inn.push(36u64)
    let proj = niubee.runtime.mat4_perspective(1.0471976f32, 1.0f32, 0.1f32, 100.0f32)
    let view = niubee.runtime.mat4_look_at(niubee.runtime.v3(0.0f32, 0.0f32, 0.0f32), niubee.runtime.v3(0.0f32, 0.0f32, -1.0f32), niubee.runtime.v3(0.0f32, 1.0f32, 0.0f32))
    let vp = niubee.runtime.mat4_mul(proj, view)
    let vpv = Vec.new<f32>()
    let k = 0u64
    while k < 16u64 {
        vpv.push(vp.m[k])
        k = k + 1u64
    }
    let ld = niubee.runtime.v3_norm(niubee.runtime.v3(0.5f32, 0.8f32, 0.3f32))
    let lv = Vec.new<f32>()
    lv.push(ld.x)
    lv.push(ld.y)
    lv.push(ld.z)

    // The signed-off batched draw: near FIRST (clear_first=1), far SECOND.
    if !niubee.host.hd_draw_mesh_list(vv.view_of(), vv.len(), ii.view_of(), ii.len(), vo.view_of(), vn.view_of(), io.view_of(), inn.view_of(), 2u64, vpv.view_of(), lv.view_of(), 1.0f32, 1) {
        dbg("hdcheck: batched depth draw refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: composite failed")
        return 1u8
    }
    let n = niubee.host.NiubeeHost.nh_pixel_bytes()
    if n != 64u64 * 64u64 * 4u64 {
        dbg("hdcheck: pixel bytes=${n}")
        return 1u8
    }
    let buf = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut buf)

    // Self-calibrated expected colors: tile 6 cell-center and tile 3
    // cell-center straight from the uploaded atlas (RGBA).
    let av = atlas.view_of()
    let near_i = (16u64 * 256u64 + 208u64) * 4u64
    let far_i = (16u64 * 256u64 + 112u64) * 4u64
    let er = av[near_i]
    let eg = av[near_i + 1u64]
    let eb = av[near_i + 2u64]
    let fr = av[far_i]
    let fg = av[far_i + 1u64]
    let fb = av[far_i + 2u64]

    // Element-wise occlusion asserts (BGRA readback: byte0=B, byte1=G, byte2=R).
    let c = (32u64 * 64u64 + 32u64) * 4u64
    let cr = buf[c + 2u64]
    let cg = buf[c + 1u64]
    let cb = buf[c]
    let dcr = if cr > er { cr - er } else { er - cr }
    let dcg = if cg > eg { cg - eg } else { eg - cg }
    let dcb = if cb > eb { cb - eb } else { eb - cb }
    if dcr > 6u8 || dcg > 6u8 || dcb > 6u8 {
        dbg("hdcheck: center pixel not near-tile color (${cr},${cg},${cb}) want (${er},${eg},${eb})")
        return 1u8
    }
    // Ring pixels (outside the near silhouette, inside the far cube): far color.
    let r1 = (32u64 * 64u64 + 8u64) * 4u64
    let r2 = (32u64 * 64u64 + 56u64) * 4u64
    let dr1 = buf[r1 + 2u64]
    let dg1 = buf[r1 + 1u64]
    let db1 = buf[r1]
    let dr2 = buf[r2 + 2u64]
    let dg2 = buf[r2 + 1u64]
    let db2 = buf[r2]
    let e1r = if dr1 > fr { dr1 - fr } else { fr - dr1 }
    let e1g = if dg1 > fg { dg1 - fg } else { fg - dg1 }
    let e1b = if db1 > fb { db1 - fb } else { fb - db1 }
    if e1r > 6u8 || e1g > 6u8 || e1b > 6u8 {
        dbg("hdcheck: ring pixel 1 not far-tile color (${dr1},${dg1},${db1}) want (${fr},${fg},${fb})")
        return 1u8
    }
    let e2r = if dr2 > fr { dr2 - fr } else { fr - dr2 }
    let e2g = if dg2 > fg { dg2 - fg } else { fg - dg2 }
    let e2b = if db2 > fb { db2 - fb } else { fb - db2 }
    if e2r > 6u8 || e2g > 6u8 || e2b > 6u8 {
        dbg("hdcheck: ring pixel 2 not far-tile color (${dr2},${dg2},${db2}) want (${fr},${fg},${fb})")
        return 1u8
    }
    // Whole-frame counters (element-wise scan, never a folded hash): both
    // cubes' contributions must be present - the far cube alone would erase
    // the red count if depth testing failed.
    let red_n = 0u64
    let blue_n = 0u64
    let p = 0u64
    while p < 64u64 * 64u64 {
        let b4 = p * 4u64
        let rr = buf[b4 + 2u64]
        let bb = buf[b4]
        if rr > 150u8 && bb < rr && rr - bb > 100u8 { red_n = red_n + 1u64 }
        if bb > 150u8 && rr < bb && bb - rr > 100u8 { blue_n = blue_n + 1u64 }
        p = p + 1u64
    }
    if red_n < 100u64 || blue_n < 100u64 {
        dbg("hdcheck: occlusion pattern broken red=${red_n} blue=${blue_n}")
        return 1u8
    }
    // ---- U2 sampleable-depth sign-off leg (round 98) ----
    // The wrapper refuses closed without cap bit1; the sample pass then
    // writes normalized depth as grayscale into the scene target. Re-composite
    // (gi=1 + black light target = passthrough) and read back: the near cube's
    // center-pixel depth must be STRICTLY SMALLER than the far cube's ring-
    // pixel depth (absolute ordering teeth), both strictly inside (0,1).
    if !niubee.host.hd_depth_sampleable() {
        dbg("hdcheck: sampleable bit missing")
        return 1u8
    }
    if !niubee.host.hd_depth_sample() {
        dbg("hdcheck: depth-sample pass refused")
        return 1u8
    }
    if niubee.host.NiubeeRenderLight.nh_composite() != 0 {
        dbg("hdcheck: composite (depth viz) failed")
        return 1u8
    }
    let buf2 = Vec.filled<u8>(n, 0u8)
    niubee.host.NiubeeHost.nh_copy_pixels(mut buf2)
    let dn = buf2[c + 2u64]
    let df = buf2[r1 + 2u64]
    dbg("[hdcheck-blood] depth near=${dn} far=${df}")
    if dn >= df {
        dbg("hdcheck: depth ordering broken near=${dn} far=${df}")
        return 1u8
    }
    if dn == 0u8 || dn == 255u8 || df == 0u8 || df == 255u8 {
        dbg("hdcheck: depth bounds broken near=${dn} far=${df}")
        return 1u8
    }
    // ---- U2 depth-readback sign-off leg (round 99) ----
    // The wrapper refuses closed without cap bit2; the readback hands back
    // EXACT f32 depths (no 8-bit quantization). Assert: count form, ordering
    // near<far (cube scene - see note below), every sample within [0,1],
    // values matching the scene projection, and the PRECISION WITNESS
    // against the 8-bit round-trip byte dn from the sample pass above (the
    // f32 must differ from dn/255 by more than float noise - a quantized
    // value could not). Count-form rc: positive = samples written, 0 =
    // closed.
    if !niubee.host.hd_depth_readback_available() {
        dbg("hdcheck: readback bit missing")
        return 1u8
    }
    let dr = Vec.filled<f32>(4096u64, 0.0f32)
    let nr = niubee.host.hd_depth_readback(mut dr, 4096u64)
    if nr != 4096 {
        dbg("hdcheck: readback count broken nr=${nr}")
        return 1u8
    }
    // Refusal form: max_samples=0 refuses closed BEFORE FFI (rc 0).
    let r0 = niubee.host.hd_depth_readback(mut dr, 0u64)
    if r0 != 0 {
        dbg("hdcheck: max_samples=0 not refused r0=${r0}")
        return 1u8
    }
    let rn = dr[32u64 * 64u64 + 32u64]
    let rf = dr[32u64 * 64u64 + 50u64]
    dbg("[hdcheck-blood] readback near=${rn} far=${rf}")
    // (a) ORDERING + (c) BOUNDS (element-wise scan, never a folded hash).
    // NOTE: this leg's scene is CUBES, not the C harness's quads - the far
    // cube's front face (half-size 2.5 at distance 3.5) covers the WHOLE
    // viewport, so there is no cleared-background pixel here (the
    // background-exactly-1.0 check lives in the C harness leg, whose far
    // quad leaves (2,2) uncovered). Ordering is therefore near < far only.
    if rn >= rf {
        dbg("hdcheck: readback ordering broken near=${rn} far=${rf}")
        return 1u8
    }
    let oob_n = 0u64
    let q = 0u64
    while q < 4096u64 {
        if dr[q] < 0.0f32 || dr[q] > 1.0f32 { oob_n = oob_n + 1u64 }
        q = q + 1u64
    }
    if oob_n != 0u64 {
        dbg("hdcheck: readback out-of-bounds samples=${oob_n}")
        return 1u8
    }
    // Expected NDC-z from the scene projection (view = identity): the
    // probes hit the cubes' CAMERA-FACING faces - near cube center z=-2
    // half-size 0.5 -> front face z=-1.5; far cube center z=-6 half-size
    // 2.5 -> front face z=-3.5. clip_z = m10*(-zc) + m14, w = -zc,
    // NDC-z = clip_z/w.
    let m10 = (100.0f32 + 0.1f32) / (0.1f32 - 100.0f32)
    let m14 = (2.0f32 * 100.0f32 * 0.1f32) / (0.1f32 - 100.0f32)
    let en = (m10 * -1.5f32 + m14) / 1.5f32
    let ef = (m10 * -3.5f32 + m14) / 3.5f32
    let den = if rn > en { rn - en } else { en - rn }
    let def = if rf > ef { rf - ef } else { ef - rf }
    if den > 0.0002f32 || def > 0.0002f32 {
        dbg("hdcheck: readback off projection near=${rn} want=${en} far=${rf} want=${ef}")
        return 1u8
    }
    // (b) FULL-PRECISION WITNESS: the f32 readback differs from the 8-bit
    // round-trip value (dn/255, dn from the grayscale sample pass above) by
    // more than float noise - impossible for a quantized value.
    let qn = dn.to_f32() / 255.0f32
    let dqn = if rn > qn { rn - qn } else { qn - rn }
    dbg("[hdcheck-blood] witness |f32-8bit|=${dqn} (8bit=${qn})")
    if dqn <= 0.000001f32 {
        dbg("hdcheck: precision witness broken (readback looks quantized) dqn=${dqn}")
        return 1u8
    }
    dbg("[hdcheck-blood] checks green caps red=${red_n} blue=${blue_n}")
    return 0u8
}
BEOF
(
  cd "$WS"
  blood pkg lock
  blood build hd.check.main --dev -o "$WORK/hdcheck-blood"
  env "$LIBENV_VAR=$REPO/$VENDOR_DIR/lib" "$WORK/hdcheck-blood"
)

echo "host-depth-check: all legs green (native $OS)"
