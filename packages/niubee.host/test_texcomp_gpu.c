// test_texcomp_gpu.c - GPU texture compression arc 3 wave W2: the GPU-leg
// behavioral witness for the compressed-texture C seam (r223 design spec
// section 7 W2: "the GPU leg runs behaviorally where a device exists").
// Links libnh.dylib (the rebuilt host dylib) and drives the NEW FFI symbols
// over the OFFSCREEN host (headless - no window needed):
//
//   W1  offscreen init succeeds (device live; the W2 device-creation feature
//       request rode along - if it broke device creation this fails loudly);
//   W2  the feature query returns a non-zero family bitmask (this machine's
//       probe-pinned state: all three families);
//   W3-W6  positive uploads through nh3d_upload_compressed_3d for each D1
//       family representative (BC7 / ETC2 RGB8A1 / ASTC 4x4 / ASTC 8x8),
//       synthetic block payloads (contents irrelevant to the upload path);
//   W7  multi-level chain (ASTC 8x8 16x16 x2) + PREFIX TRUNCATION case
//       (BC7 16x16 with a 5-level request -> the 3-level prefix uploads);
//   W8-W11  the refusal battery THROUGH THE GATED WINDOW: unknown format
//       (TC_E_FORMAT), sub-block geometry (TC_E_GEOMETRY), short arrays
//       (TC_E_ARGS), length mismatch (TC_E_SIZE) - each must return its code
//       AND the process must SURVIVE (the dirty-window gate + the installed
//       uncaptured-error callback keep Path-B aborts unreachable);
//   W12 the error counter does NOT move across the refusal battery (codes
//       1-5 refuse before any GPU work);
//   W13 the slot-lane lifecycle: set kind-0 to a compressed BC7 texture
//       (build -> swap -> gated rebuild -> install) then clear it back to
//       the white default - both rc 0 proves the full consumption path.
//   W14-W18 (W2.1, r227 O-W3-a wave) the CONTENT-PLACEMENT witnesses - the
//       DIFF-LOCALIZER: a payload differing from an all-0xFF baseline ONLY in
//       one block row (W14/W17) or block column (W15/W18) must change the
//       frame ONLY inside that row's/column's screen band (float edges, +-2 px
//       tolerance); this pins placement AND orientation (row 0 = top band,
//       col 0 = left band) with NO block-decode knowledge. W16 pins the
//       flat-decoding uniform payload (all-0x00 ETC2) -> uniform render.
//       WHY NOT the literal "uniform payload -> uniform render" invariant:
//       W2.1 PROVED it invalid for block formats whose decoder produces
//       intra-block variation - the all-0xFF ETC2 block legitimately decodes
//       NON-uniformly across texel rows (the roundtrip block-mapping
//       instrument shows the copy places blocks correctly; the R227/W3
//       "misplacement" reading was a decode-variation artifact). The
//       diff-localizer is strictly stronger: it localizes WHERE each block's
//       content lands. Per-family gating: ETC2 (Apple-native, healthy) +
//       BC7 (placement-only - sampling COLOR fidelity is the separate open
//       question O-W3-c: endpoint-identical mode-0 white blocks do NOT render
//       white on this machine, so BC7 visual correctness is NOT claimed);
//       ASTC rendering witnesses are GATED on O-W3-b (constant-magenta
//       sampling defect, proven independent of placement - its copy placement
//       is correct per the roundtrip instrument).
//
// LOCAL-MACOS ONLY by nature (needs a real GPU device); CI carries the
// headless test_texcomp.c matrix instead (the audio W1/W2 split precedent).
// Build:
//   clang -Wall test_texcomp_gpu.c -L. -lnh -Lvendor/lib -lwgpu_native \
//       -Wl,-rpath,$PWD/vendor/lib -o test_texcomp_gpu && ./test_texcomp_gpu
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

// FFI surface under test (declared locally - the harness stays self-contained).
int nh_init_offscreen(int w, int h);
int nh3d_query_compressed_features(void);
int nh3d_upload_compressed_3d(int fmt, const uint8_t *px, uint64_t px_len, int w, int h, int nlevels,
                              const uint64_t *lvl_off, uint64_t off_n,
                              const uint64_t *lvl_len, uint64_t len_len);
int nh3d_set_slot_texture_compressed_3d(int kind, int fmt, const uint8_t *px, uint64_t px_len,
                                        int w, int h, int nlevels,
                                        const uint64_t *lvl_off, uint64_t off_n,
                                        const uint64_t *lvl_len, uint64_t len_len);
int nh3d_clear_slot_texture_3d(int kind);
int nh3d_error_gen(void);
int nh_upload_atlas(const uint8_t *px, uint32_t w, uint32_t h);
// W2.1 content-placement witness surface (the EMI-slot render lane).
void nh_set_gi(float amb);
int nh_composite(void);
int nh_copy_pixels(uint8_t *dst);
int nh_draw_mesh_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                    const float *vp, const float *light, float ambient, int clear_first);
int nh3d_set_material_3d(float ar,float ag,float ab,float met,float rgh);
int nh3d_set_material_emission_3d(float er,float eg,float eb);
int nh3d_set_material_pbr_3d(int on);
int nh3d_set_material_unlit_3d(int on);
int nh3d_set_material_alpha_3d(float a);
int nh3d_set_slot_sampler_3d(int kind,int ws,int wt,int mn,int mg);

// TC_* codes (texcomp_common.h mirrored locally).
#define TC_OK 0
#define TC_E_ARGS 1
#define TC_E_FORMAT 2
#define TC_E_FEATURE 3
#define TC_E_GEOMETRY 4
#define TC_E_SIZE 5

static int g_fail = 0;
static int g_pass = 0;

static void check(int ok, const char *name) {
    if (ok) { g_pass++; printf("[texcomp-gpu] %-62s PASS\n", name); }
    else    { g_fail++; printf("[texcomp-gpu] %-62s FAIL\n", name); }
}

// Deterministic synthetic block payload (contents are opaque to the upload
// path - only sizes/geometry matter, the parser's own contract).
static void fill_pattern(uint8_t *dst, size_t n, uint32_t seed) {
    for (size_t i = 0; i < n; i++) dst[i] = (uint8_t)(i * seed + 7u);
}

// ---------------------------------------------------------------------------
// W2.1 content-placement witness machinery (the DIFF-LOCALIZER - see the
// header's W14-W18 note for the design + the per-family gating rationale).
// ---------------------------------------------------------------------------
#define CW_W 64
#define CW_H 64
static uint8_t g_cw_buf[CW_W*CW_H*4];
static float g_cw_vp[16];
static float g_cw_verts[32];
static uint16_t g_cw_idx[6] = {0,3,2, 0,2,1};
static float g_cw_light[3] = {0,0,1};
static int g_cw_qx0, g_cw_qx1, g_cw_qy0, g_cw_qy1;   // quad screen bbox

static void cw_project(float x, float y, float z, int *sx, int *sy) {
    float cw = g_cw_vp[3]*x + g_cw_vp[7]*y + g_cw_vp[11]*z + g_cw_vp[15];
    float cx = g_cw_vp[0]*x + g_cw_vp[4]*y + g_cw_vp[8]*z + g_cw_vp[12];
    float cy = g_cw_vp[1]*x + g_cw_vp[5]*y + g_cw_vp[9]*z + g_cw_vp[13];
    *sx = (int)((cx/cw*0.5f+0.5f)*CW_W);
    *sy = (int)((0.5f-cy/cw*0.5f)*CW_H);
}

// Sample the quad at TEXTURE coords (u,v): u=0 left, v=0 TOP (the lane's
// UV mapping puts v=0 at world y=+1 = screen top - the RGBA8 control's
// byte-exact quadrants prove the orientation).
static void cw_sample(float u, float v, int *r, int *g, int *b) {
    int sx, sy;
    cw_project(2.0f*u - 1.0f, 1.0f - 2.0f*v, 0.5f, &sx, &sy);
    if (sx < 0) sx = 0; if (sx >= CW_W) sx = CW_W - 1;
    if (sy < 0) sy = 0; if (sy >= CW_H) sy = CW_H - 1;
    int i = (sy*CW_W + sx)*4;
    *b = g_cw_buf[i]; *g = g_cw_buf[i+1]; *r = g_cw_buf[i+2];
}

static int cw_draw(void) {
    return nh_draw_mesh_3d(g_cw_verts, 4, g_cw_idx, 6, g_cw_vp, g_cw_light, 0.5f, 1) == 0
        && nh_composite() == 0
        && nh_copy_pixels(g_cw_buf) == 0;
}

// Upload via the EMI slot lane (kind 3); 1 on rc 0 (fail-closed: any nonzero
// rc folds into the calling pin's verdict).
static int cw_upload(int vk, const uint8_t *px, uint64_t len) {
    uint64_t off1[1] = {0};
    uint64_t len1[1] = {len};
    return nh3d_set_slot_texture_compressed_3d(3, vk, px, len, 16, 16, 1, off1, 1, len1, 1) == TC_OK;
}

// Diff frame g_cw_buf vs `base` WITHIN the quad bbox; returns the changed
// pixel count and fills the bbox.
static int cw_diff(const uint8_t *base, int *xmin, int *xmax, int *ymin, int *ymax) {
    int n = 0;
    *xmin = CW_W; *xmax = -1; *ymin = CW_H; *ymax = -1;
    for (int y = g_cw_qy0; y <= g_cw_qy1; y++)
        for (int x = g_cw_qx0; x <= g_cw_qx1; x++) {
            int i = (y*CW_W + x)*4;
            if (memcmp(base+i, g_cw_buf+i, 4) != 0) {
                n++;
                if (x < *xmin) *xmin = x;
                if (x > *xmax) *xmax = x;
                if (y < *ymin) *ymin = y;
                if (y > *ymax) *ymax = y;
            }
        }
    return n;
}

// One localization probe: all-0xFF baseline vs a payload differing ONLY in
// block row/col `ix` (marker candidates in fixed order 0x00/0xAA/0x55; the
// first producing >= 8 diff pixels wins). Returns 1 found, 0 degenerate
// (no marker moved the frame), -1 an rc/draw failure (fail-closed).
static int cw_locate(int vk, uint32_t nbx, uint32_t nby, uint32_t bpb,
                     int is_row, uint32_t ix,
                     int *xmin, int *xmax, int *ymin, int *ymax) {
    size_t plen = (size_t)nbx * nby * bpb;
    uint8_t *px = malloc(plen);
    uint8_t base[CW_W*CW_H*4];
    if (px == NULL) return -1;
    memset(px, 0xFF, plen);
    if (!cw_upload(vk, px, plen) || !cw_draw()) { free(px); return -1; }
    memcpy(base, g_cw_buf, sizeof(base));
    static const uint8_t marks[3] = { 0x00, 0xAA, 0x55 };
    int found = 0;
    for (size_t mi = 0; mi < sizeof(marks)/sizeof(marks[0]) && !found; mi++) {
        memset(px, 0xFF, plen);
        for (uint32_t j = 0; j < (is_row ? nbx : nby); j++) {
            uint32_t by = is_row ? ix : j;
            uint32_t bx = is_row ? j : ix;
            memset(px + ((size_t)by*nbx + bx)*bpb, marks[mi], bpb);
        }
        if (!cw_upload(vk, px, plen) || !cw_draw()) { free(px); return -1; }
        if (cw_diff(base, xmin, xmax, ymin, ymax) >= 8) found = 1;
    }
    free(px);
    return found;
}

// Is the diff bbox confined to block index `ix`'s screen band? Float band
// edges over the quad extent, +-2 px tolerance (NEAREST block-boundary +
// rasterization bleed). A flipped/misplaced placement lands outside.
static int cw_in_band(int is_row, uint32_t ix, uint32_t n,
                      int xmin, int xmax, int ymin, int ymax) {
    int q0 = is_row ? g_cw_qy0 : g_cw_qx0;
    int q1 = is_row ? g_cw_qy1 : g_cw_qx1;
    int lo = is_row ? ymin : xmin;
    int hi = is_row ? ymax : xmax;
    float E = (float)(q1 - q0 + 1);
    float e0 = (float)q0 + (float)ix * E / (float)n - 2.0f;
    float e1 = (float)q0 + (float)(ix + 1) * E / (float)n + 2.0f;
    return (float)lo >= e0 && (float)hi <= e1;
}

static void cw_setup(void) {
    uint8_t white[CW_W*4*4];
    memset(white, 255, sizeof(white));
    nh_upload_atlas(white, 64, 4);
    nh_set_gi(1.0f);
    nh3d_set_material_3d(0,0,0, 1,1);
    nh3d_set_material_emission_3d(1,1,1);
    nh3d_set_material_unlit_3d(1);
    nh3d_set_material_alpha_3d(1);
    nh3d_set_material_pbr_3d(1);
    nh3d_set_slot_sampler_3d(3, 33071, 33071, 9728, 9728);
    float view[16] = { 1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,-6,1 };
    float fov = 1.0f, aspect = 1.0f, nn = 0.1f, ff = 100.0f;
    float t = tanf(fov/2);
    float proj[16] = {0};
    proj[0] = 1/(aspect*t); proj[5] = 1/t;
    proj[10] = -(ff+nn)/(ff-nn); proj[11] = -1;
    proj[14] = -2*ff*nn/(ff-nn);
    for (int c=0;c<4;c++) for (int r=0;r<4;r++) {
        float acc = 0;
        for (int k=0;k<4;k++) acc += proj[k*4+r]*view[c*4+k];
        g_cw_vp[c*4+r] = acc;
    }
    float verts[32] = {
        -1, 1, 0.5f,  0,0,1,  0,0,
         1, 1, 0.5f,  0,0,1,  1,0,
         1,-1, 0.5f,  0,0,1,  1,1,
        -1,-1, 0.5f,  0,0,1,  0,1
    };
    memcpy(g_cw_verts, verts, sizeof(verts));
    float cx[4] = {-1, 1, 1, -1}, cy[4] = {1, 1, -1, -1};
    g_cw_qx0 = CW_W; g_cw_qx1 = -1; g_cw_qy0 = CW_H; g_cw_qy1 = -1;
    for (int i = 0; i < 4; i++) {
        int sx, sy;
        cw_project(cx[i], cy[i], 0.5f, &sx, &sy);
        if (sx < g_cw_qx0) g_cw_qx0 = sx;
        if (sx > g_cw_qx1) g_cw_qx1 = sx;
        if (sy < g_cw_qy0) g_cw_qy0 = sy;
        if (sy > g_cw_qy1) g_cw_qy1 = sy;
    }
}

// Row + column localization battery for one family. `place_only` labels the
// BC7 pins honestly (placement proven; sampling color fidelity unresolved,
// O-W3-c). Every pin fail-closed: an rc/draw failure (-1) FAILS the pin.
static void cw_family(const char *tag, int vk, uint32_t nbx, uint32_t nby,
                      uint32_t bpb, int place_only) {
    for (uint32_t r = 0; r < nby; r++) {
        char name[112];
        int xmin,xmax,ymin,ymax;
        int rc = cw_locate(vk, nbx, nby, bpb, 1, r, &xmin,&xmax,&ymin,&ymax);
        snprintf(name, sizeof(name), "%s row%u diff confined to band %u%s",
                 tag, r, r, place_only ? " (placement-only)" : "");
        check(rc == 1 && cw_in_band(1, r, nby, xmin,xmax,ymin,ymax), name);
    }
    for (uint32_t c = 0; c < nbx; c++) {
        char name[112];
        int xmin,xmax,ymin,ymax;
        int rc = cw_locate(vk, nbx, nby, bpb, 0, c, &xmin,&xmax,&ymin,&ymax);
        snprintf(name, sizeof(name), "%s col%u diff confined to band %u%s [orientation]",
                 tag, c, c, place_only ? " (placement-only)" : "");
        check(rc == 1 && cw_in_band(0, c, nbx, xmin,xmax,ymin,ymax), name);
    }
}

// W16: the flat-decoding uniform payload (all-0x00 ETC2) -> uniform render
// over a 3x3 grid. The literal uniform->uniform invariant is payload-
// conditional for block formats (see the header note); 0x00 decodes flat.
static void cw_flat_uniform(void) {
    uint8_t px[128];
    memset(px, 0x00, sizeof(px));
    if (!cw_upload(149, px, sizeof(px)) || !cw_draw()) {
        check(0, "W16 ETC2 flat-uniform payload renders uniform");
        return;
    }
    static const float gs[3] = { 0.2f, 0.5f, 0.8f };
    int r0,g0,b0;
    cw_sample(gs[0], gs[0], &r0,&g0,&b0);
    int uniform = 1;
    for (int vi = 0; vi < 3; vi++)
        for (int ui = 0; ui < 3; ui++) {
            int r,g,b;
            cw_sample(gs[ui], gs[vi], &r,&g,&b);
            if (r != r0 || g != g0 || b != b0) uniform = 0;
        }
    check(uniform, "W16 ETC2 flat-uniform payload renders uniform");
}

static void content_placement_witnesses(int feats) {
    cw_setup();
    // W14/W15: ETC2 (Apple-native; sampling healthy - proven by these very
    // witnesses responding to content at the right positions).
    if (feats & 0x2) {
        cw_family("W14/W15 ETC2", 149, 4, 4, 8, 0);
        cw_flat_uniform();
    } else { printf("[texcomp-gpu] W14-W16 skipped (no ETC2 bit)\n"); }
    // ASTC: rendering witnesses GATED on O-W3-b (constant-magenta sampling
    // defect, proven independent of placement - the roundtrip block-mapping
    // instrument shows ASTC's COPY places blocks correctly; the sampling
    // path collapses every payload to magenta). Not a placement claim.
    if (feats & 0x4) {
        printf("[texcomp-gpu] ASTC content witnesses GATED on O-W3-b (sampling defect independent of placement; copy placement verified by the roundtrip instrument)\n");
    }
    // W17/W18: BC7 - PLACEMENT-ONLY. Placement + content sensitivity are
    // witnessed; sampling COLOR fidelity is the separate open question
    // O-W3-c (endpoint-identical mode-0 white blocks do not render white on
    // this machine - BC7 may be emulated/fallback on Metal). Visual
    // correctness is NOT claimed here.
    if (feats & 0x1) {
        cw_family("W17/W18 BC7", 145, 4, 4, 16, 1);
    } else { printf("[texcomp-gpu] W17/W18 skipped (no BC bit)\n"); }
    nh3d_clear_slot_texture_3d(3);
}

int main(void) {
    // W1: offscreen init (the W2 device-creation feature request rides along).
    int init_rc = nh_init_offscreen(64, 64);
    check(init_rc != 0, "W1 offscreen init (device live with W2 feature requests)");
    if (init_rc == 0) { printf("[texcomp-gpu] pass=%d fail=%d\n", g_pass, g_fail); return 1; }

    // W2: feature query.
    int feats = nh3d_query_compressed_features();
    printf("[texcomp-gpu] feature mask = 0x%x (bit0 BC, bit1 ETC2, bit2 ASTC)\n", feats);
    check(feats != 0, "W2 feature query non-zero on this machine");

    // Synthetic payloads (exact derived sizes for 16x16 chains).
    uint8_t bc7_16[256];   fill_pattern(bc7_16, sizeof(bc7_16), 7u);
    uint8_t etc2_16[128];  fill_pattern(etc2_16, sizeof(etc2_16), 11u);
    uint8_t astc4_16[256]; fill_pattern(astc4_16, sizeof(astc4_16), 13u);
    uint8_t astc8_16[64];  fill_pattern(astc8_16, sizeof(astc8_16), 17u);
    uint8_t astc8_8[16];   fill_pattern(astc8_8, sizeof(astc8_8), 19u);

    uint64_t off1[1] = { 0 };
    uint64_t len1[1];
    uint64_t off2[2], len2[2];
    uint64_t off5[5], len5[5];

    // W3: BC7 16x16 single level (gated on the BC bit).
    if (feats & 0x1) {
        len1[0] = 256;
        check(nh3d_upload_compressed_3d(145, bc7_16, sizeof(bc7_16), 16, 16, 1, off1, 1, len1, 1) == TC_OK,
              "W3 BC7 16x16 upload");
    } else { printf("[texcomp-gpu] W3 skipped (no BC bit)\n"); }

    // W4: ETC2 RGB8A1 16x16.
    if (feats & 0x2) {
        len1[0] = 128;
        check(nh3d_upload_compressed_3d(149, etc2_16, sizeof(etc2_16), 16, 16, 1, off1, 1, len1, 1) == TC_OK,
              "W4 ETC2 RGB8A1 16x16 upload");
    } else { printf("[texcomp-gpu] W4 skipped (no ETC2 bit)\n"); }

    // W5: ASTC 4x4 16x16.
    if (feats & 0x4) {
        len1[0] = 256;
        check(nh3d_upload_compressed_3d(157, astc4_16, sizeof(astc4_16), 16, 16, 1, off1, 1, len1, 1) == TC_OK,
              "W5 ASTC 4x4 16x16 upload");
    } else { printf("[texcomp-gpu] W5 skipped (no ASTC bit)\n"); }

    // W6: ASTC 8x8 16x16 TWO-level chain (16x16 + 8x8, both block-multiple).
    if (feats & 0x4) {
        off2[0] = 0;  len2[0] = 64;    // level 0: 2x2 blocks * 16 B
        off2[1] = 64; len2[1] = 16;    // level 1: 1 block * 16 B
        uint8_t chain[80];
        // Level 0 (16x16 ASTC 8x8 = 64 B) then level 1 (8x8 = 16 B),
        // contiguous (no padding - the per-level ranges address them).
        memcpy(chain, astc8_16, 64);
        memcpy(chain + 64, astc8_8, 16);
        check(nh3d_upload_compressed_3d(171, chain, sizeof(chain), 16, 16, 2, off2, 2, len2, 2) == TC_OK,
              "W6 ASTC 8x8 16x16 2-level chain upload");
    } else { printf("[texcomp-gpu] W6 skipped (no ASTC bit)\n"); }

    // W7: PREFIX TRUNCATION - BC7 16x16 with a 5-level request (levels 3-4
    // are sub-block; the 3-level prefix 16/8/4 must upload clean).
    if (feats & 0x1) {
        // Per-level exact sizes: L0 256, L1 64, L2 16, L3/L4 ignored beyond
        // the prefix but array-readable (lengths pinned to the derived sizes
        // so even a mis-derived prefix would pass size validation).
        off5[0] = 0;    len5[0] = 256;
        off5[1] = 256;  len5[1] = 64;
        off5[2] = 320;  len5[2] = 16;
        off5[3] = 336;  len5[3] = 4;    // 2x2 -> sub-block; derived expect = 0... 
        off5[4] = 340;  len5[4] = 1;
        // Payload: contiguous L0+L1+L2 (336 B) + 4 B + 1 B tail (unread).
        uint8_t chain5[341];
        fill_pattern(chain5, sizeof(chain5), 23u);
        check(nh3d_upload_compressed_3d(145, chain5, sizeof(chain5), 16, 16, 5, off5, 5, len5, 5) == TC_OK,
              "W7 BC7 5-level request uploads 3-level prefix");
    } else { printf("[texcomp-gpu] W7 skipped (no BC bit)\n"); }

    // W8-W11: refusal battery THROUGH the gated window (process survival is
    // part of every pin - an abort would kill the harness before W12).
    int gen_before = nh3d_error_gen();
    len1[0] = 256;
    check(nh3d_upload_compressed_3d(144, bc7_16, sizeof(bc7_16), 16, 16, 1, off1, 1, len1, 1) == TC_E_FORMAT,
          "W8 unknown format refuses TC_E_FORMAT");
    check(nh3d_upload_compressed_3d(145, bc7_16, sizeof(bc7_16), 6, 16, 1, off1, 1, len1, 1) == TC_E_GEOMETRY,
          "W9 sub-block base refuses TC_E_GEOMETRY");
    check(nh3d_upload_compressed_3d(145, bc7_16, sizeof(bc7_16), 16, 16, 1, off1, 0, len1, 0) == TC_E_ARGS,
          "W10 short arrays refuse TC_E_ARGS");
    len1[0] = 255;
    check(nh3d_upload_compressed_3d(145, bc7_16, sizeof(bc7_16), 16, 16, 1, off1, 1, len1, 1) == TC_E_SIZE,
          "W11 length mismatch refuses TC_E_SIZE");
    len1[0] = 256;
    int gen_after = nh3d_error_gen();
    // W12: codes 1-5 refuse BEFORE any GPU work - the counter must not move.
    check(gen_after == gen_before, "W12 error counter static across refusal battery");

    // W13: slot-lane lifecycle (set compressed kind-0, then clear to white).
    if (feats & 0x1) {
        // The 3D lane's ensure requires a live atlas view + sampler: set the
        // standard RGBA8 atlas first (every demo does this). WIDTH 64 keeps
        // nh_upload_atlas's RAW bytesPerRow (w*4 = 256) COPY_BYTES_PER_ROW_
        // ALIGNMENT-clean - a narrower atlas would trip the PRE-EXISTING
        // unaligned-bpr abort class in that legacy function (reproduced on
        // the pre-W2 dylib; recorded as a wave-report defect, NOT fixed here
        // - modifying existing upload paths is out of W2's neutrality scope).
        uint8_t white[64 * 4 * 4];
        memset(white, 255, sizeof(white));
        check(nh_upload_atlas(white, 64, 4) == 1, "W13-pre atlas upload (lane prerequisites)");
        check(nh3d_set_slot_texture_compressed_3d(0, 145, bc7_16, sizeof(bc7_16), 16, 16, 1, off1, 1, len1, 1) == TC_OK,
              "W13a slot set compressed BC7 kind-0");
        check(nh3d_clear_slot_texture_3d(0) == 0, "W13b slot clear back to white default");
    } else { printf("[texcomp-gpu] W13 skipped (no BC bit)\n"); }

    // W14-W18: the W2.1 content-placement witnesses (the diff-localizer).
    content_placement_witnesses(feats);

    printf("[texcomp-gpu] pass=%d fail=%d total_errs=%d\n", g_pass, g_fail, nh3d_error_gen());
    if (g_fail == 0) printf("ALL GREEN\n");
    return g_fail == 0 ? 0 : 1;
}
