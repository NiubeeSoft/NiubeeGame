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

    printf("[texcomp-gpu] pass=%d fail=%d total_errs=%d\n", g_pass, g_fail, nh3d_error_gen());
    if (g_fail == 0) printf("ALL GREEN\n");
    return g_fail == 0 ? 0 : 1;
}
