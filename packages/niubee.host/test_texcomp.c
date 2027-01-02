// test_texcomp.c - GPU texture compression arc 3 wave W2: Layer-1 pure-C
// contract harness for the compressed-texture validation core (r223 design
// spec section 6.3). Links ONLY texcomp_common.c (the D8 wgpu-free precedent),
// so it runs headless on any CI (ubuntu included) with NO GPU.
//
// Pins, ELEMENT-WISE (house rule: never folded hashes):
//   - the pinned D1 format table (all 8 entries' geometry + family bits;
//     out-of-table refusals);
//   - the feature gate (feats mask per family; missing bit refuses);
//   - the refusal matrix (args/format/feature/geometry/size codes, exact);
//   - the geometry oracle (per-level row_bytes/bpr/stage_off/src ranges and
//     the exact staging totals for BC7 / ETC2 / ASTC 4x4 / ASTC 8x8 chains);
//     W2.1 (r227 O-W3-a) corrects the stage totals to the BLOCK-row geometry
//     (BC7 1792 / ETC2 1024 / ASTC8x8 768) and adds the block_rows derivation
//     + the read-extent == src_len invariant (the OOB-read elimination);
//   - the PREFIX TRUNCATION rule (sub-block tail levels drop; requested vs
//     uploaded counts);
//   - determinism (two identical validations -> element-wise identical plans).
//
// test_audio.c precedent: prints per-pin PASS/FAIL lines, exits non-zero on
// any failure. Build:
//   cc -std=c11 -Wall -Wextra -Werror -O1 -o test_texcomp test_texcomp.c texcomp_common.c && ./test_texcomp
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "texcomp_common.h"

static int g_fail = 0;
static int g_pass = 0;

static void check(int ok, const char *name) {
    if (ok) { g_pass++; printf("[texcomp] %-62s PASS\n", name); }
    else    { g_fail++; printf("[texcomp] %-62s FAIL\n", name); }
}

// All three families enabled (this machine's probe-pinned state).
#define FEATS_ALL (TC_FEAT_BC | TC_FEAT_ETC2 | TC_FEAT_ASTC)

// ---------------------------------------------------------------------------
// Section T: table lookups.
// ---------------------------------------------------------------------------
static void test_table(void) {
    TexCompFmt f;
    // The eight D1 entries: geometry + family, element-wise.
    struct { uint32_t vk; uint32_t wgpu; uint32_t bw; uint32_t bh; uint32_t bpb; uint32_t fam; } exp[] = {
        { 145u, 0x3Eu, 4u, 4u, 16u, TC_FEAT_BC   },
        { 146u, 0x3Fu, 4u, 4u, 16u, TC_FEAT_BC   },
        { 149u, 0x42u, 4u, 4u,  8u, TC_FEAT_ETC2 },
        { 150u, 0x43u, 4u, 4u,  8u, TC_FEAT_ETC2 },
        { 157u, 0x4Au, 4u, 4u, 16u, TC_FEAT_ASTC },
        { 158u, 0x4Bu, 4u, 4u, 16u, TC_FEAT_ASTC },
        { 171u, 0x58u, 8u, 8u, 16u, TC_FEAT_ASTC },
        { 172u, 0x59u, 8u, 8u, 16u, TC_FEAT_ASTC },
    };
    for (size_t i = 0; i < sizeof(exp) / sizeof(exp[0]); i++) {
        char name[96];
        snprintf(name, sizeof(name), "table: vk=%u geometry+family exact", exp[i].vk);
        int ok = texcomp_lookup(exp[i].vk, &f)
              && f.vk_format == exp[i].vk && f.webgpu_fmt == exp[i].wgpu
              && f.block_w == exp[i].bw && f.block_h == exp[i].bh
              && f.bytes_per_block == exp[i].bpb && f.family_bit == exp[i].fam;
        check(ok, name);
    }
    // Out-of-table refusals (neighbors + extremes).
    uint32_t bad[] = { 0u, 144u, 147u, 148u, 151u, 156u, 159u, 170u, 173u, 185u, 0xFFFFFFFFu };
    for (size_t i = 0; i < sizeof(bad) / sizeof(bad[0]); i++) {
        char name[96];
        snprintf(name, sizeof(name), "table: vk=%u refused (out of table)", bad[i]);
        check(texcomp_lookup(bad[i], &f) == 0, name);
    }
    check(texcomp_lookup(145u, NULL) == 0, "table: NULL out refused");
}

// ---------------------------------------------------------------------------
// Section V: validation refusals (exact codes).
// ---------------------------------------------------------------------------
static void test_refusals(void) {
    TexCompPlan plan;
    uint64_t off[4], len[4];
    memset(&plan, 0, sizeof(plan));

    // NULL guards.
    off[0] = 0; len[0] = 256;
    check(texcomp_validate(145u, FEATS_ALL, 16, 16, 1, NULL, len, 256, &plan) == TC_E_ARGS, "refuse: NULL lvl_off");
    check(texcomp_validate(145u, FEATS_ALL, 16, 16, 1, off, NULL, 256, &plan) == TC_E_ARGS, "refuse: NULL lvl_len");
    check(texcomp_validate(145u, FEATS_ALL, 16, 16, 1, off, len, 256, NULL) == TC_E_ARGS, "refuse: NULL plan");

    // Args domain.
    check(texcomp_validate(145u, FEATS_ALL, 0, 16, 1, off, len, 256, &plan) == TC_E_ARGS, "refuse: zero width");
    check(texcomp_validate(145u, FEATS_ALL, 16, 0, 1, off, len, 256, &plan) == TC_E_ARGS, "refuse: zero height");
    check(texcomp_validate(145u, FEATS_ALL, 16, 16, 0, off, len, 256, &plan) == TC_E_ARGS, "refuse: nlevels=0");
    check(texcomp_validate(145u, FEATS_ALL, 16, 16, TC_MAX_LEVELS + 1, off, len, 256, &plan) == TC_E_ARGS, "refuse: nlevels>32");

    // Pixel cap (8192x8192 = 64 Mi > 16 Mi).
    check(texcomp_validate(145u, FEATS_ALL, 8192, 8192, 1, off, len, 1, &plan) == TC_E_SIZE, "refuse: pixel cap");

    // Format table gate.
    check(texcomp_validate(144u, FEATS_ALL, 16, 16, 1, off, len, 256, &plan) == TC_E_FORMAT, "refuse: vk=144 not in table");
    check(texcomp_validate(185u, FEATS_ALL, 16, 16, 1, off, len, 256, &plan) == TC_E_FORMAT, "refuse: vk=185 not in table");

    // Feature gate (per family).
    check(texcomp_validate(145u, 0u, 16, 16, 1, off, len, 256, &plan) == TC_E_FEATURE, "refuse: BC7 with feats=0");
    check(texcomp_validate(149u, TC_FEAT_BC, 16, 16, 1, off, len, 128, &plan) == TC_E_FEATURE, "refuse: ETC2 with BC-only feats");
    check(texcomp_validate(157u, TC_FEAT_BC | TC_FEAT_ETC2, 16, 16, 1, off, len, 256, &plan) == TC_E_FEATURE, "refuse: ASTC4x4 without ASTC bit");
    check(texcomp_validate(171u, TC_FEAT_BC | TC_FEAT_ETC2, 16, 16, 1, off, len, 64, &plan) == TC_E_FEATURE, "refuse: ASTC8x8 without ASTC bit");
    // Positive gates: each family's own bit suffices.
    len[0] = 256;
    check(texcomp_validate(145u, TC_FEAT_BC, 16, 16, 1, off, len, 256, &plan) == TC_OK, "gate: BC7 with BC bit only");
    len[0] = 128;
    check(texcomp_validate(149u, TC_FEAT_ETC2, 16, 16, 1, off, len, 128, &plan) == TC_OK, "gate: ETC2 with ETC2 bit only");
    len[0] = 256;
    check(texcomp_validate(157u, TC_FEAT_ASTC, 16, 16, 1, off, len, 256, &plan) == TC_OK, "gate: ASTC4x4 with ASTC bit only");

    // Geometry: level-0 not block-multiple.
    check(texcomp_validate(145u, FEATS_ALL, 6, 16, 1, off, len, 256, &plan) == TC_E_GEOMETRY, "refuse: BC7 base 6x16 (width sub-block)");
    check(texcomp_validate(171u, FEATS_ALL, 16, 12, 1, off, len, 64, &plan) == TC_E_GEOMETRY, "refuse: ASTC8x8 base 16x12 (height sub-block)");

    // Size/range rules (BC7 16x16, exact len 256).
    len[0] = 256;
    check(texcomp_validate(145u, FEATS_ALL, 16, 16, 1, off, len, 256, &plan) == TC_OK, "base: BC7 16x16 1-level ok");
    len[0] = 255;
    check(texcomp_validate(145u, FEATS_ALL, 16, 16, 1, off, len, 256, &plan) == TC_E_SIZE, "refuse: level len short by 1");
    len[0] = 257;
    check(texcomp_validate(145u, FEATS_ALL, 16, 16, 1, off, len, 256, &plan) == TC_E_SIZE, "refuse: level len long by 1");
    len[0] = 256;
    off[0] = 256;   // range starts exactly at EOF -> len 256 does not fit
    check(texcomp_validate(145u, FEATS_ALL, 16, 16, 1, off, len, 256, &plan) == TC_E_SIZE, "refuse: range at EOF overflow");
    off[0] = 300;   // beyond EOF entirely
    check(texcomp_validate(145u, FEATS_ALL, 16, 16, 1, off, len, 256, &plan) == TC_E_SIZE, "refuse: offset beyond px_len");
    off[0] = 0;
    // Inter-level padding is ALLOWED (px_len beyond the summed level lengths).
    check(texcomp_validate(145u, FEATS_ALL, 16, 16, 1, off, len, 4096, &plan) == TC_OK, "allow: px_len padding beyond levels");
}

// ---------------------------------------------------------------------------
// Section G: geometry oracle (positive plans, element-wise).
// ---------------------------------------------------------------------------
static void test_oracle(void) {
    TexCompPlan plan;
    uint64_t off[TC_MAX_LEVELS], len[TC_MAX_LEVELS];

    // BC7 16x16, full 5-level request -> prefix 3 (16,8,4; 2 and 1 sub-block).
    for (uint32_t k = 0; k < 5; k++) {
        uint32_t d = 16u >> k; if (d == 0) d = 1;
        off[k] = 0;   // ranges irrelevant for the prefix shape check below
        len[k] = (d / 4u) * (d / 4u) * 16u;
    }
    // Exact per-level lengths for the FIRST THREE levels (the uploaded prefix):
    // L0 16x16 = 4x4 blocks * 16 B = 256; L1 8x8 = 2x2 blocks * 16 B = 64;
    // L2 4x4 = 1 block * 16 B = 16. The oracle pins the PLAN, not real block
    // payloads; the lengths must equal the derived exact sizes.
    len[0] = 4u * 4u * 16u;
    len[1] = 2u * 2u * 16u;
    len[2] = 1u * 1u * 16u;
    check(texcomp_validate(145u, FEATS_ALL, 16, 16, 5, off, len, 1u << 20, &plan) == TC_OK, "oracle: BC7 16x16 x5 validates");
    check(plan.nlevels == 3u && plan.requested_levels == 5u, "oracle: BC7 prefix truncates 5->3");
    check(plan.fmt.vk_format == 145u && plan.fmt.webgpu_fmt == 0x3Eu, "oracle: BC7 fmt resolved");
    check(plan.levels[0].lw == 16 && plan.levels[0].lh == 16 && plan.levels[0].row_bytes == 64 && plan.levels[0].bpr == 256, "oracle: BC7 L0 dims+bpr");
    check(plan.levels[1].lw == 8 && plan.levels[1].lh == 8 && plan.levels[1].row_bytes == 32 && plan.levels[1].bpr == 256, "oracle: BC7 L1 dims+bpr");
    check(plan.levels[2].lw == 4 && plan.levels[2].lh == 4 && plan.levels[2].row_bytes == 16 && plan.levels[2].bpr == 256, "oracle: BC7 L2 dims+bpr");
    // W2.1 (r227 O-W3-a): block_rows = lh / block_h; the staging slice spans
    // BLOCK rows (level_stage = bpr * block_rows), never the pixel height.
    check(plan.levels[0].block_rows == 4 && plan.levels[1].block_rows == 2 && plan.levels[2].block_rows == 1, "oracle: BC7 block_rows 4/2/1");
    // W2.1 READ-EXTENT invariant (the OOB-read elimination): every level's
    // staging read extent (block_rows * row_bytes) == the validated level
    // size (src_len) exactly - the GPU lane can never read past lvl_len.
    check(plan.levels[0].block_rows * plan.levels[0].row_bytes == plan.levels[0].src_len && plan.levels[1].block_rows * plan.levels[1].row_bytes == plan.levels[1].src_len && plan.levels[2].block_rows * plan.levels[2].row_bytes == plan.levels[2].src_len, "oracle: BC7 read-extent == src_len all levels");
    check(plan.levels[0].stage_off == 0 && plan.levels[1].stage_off == 256u * 4u && plan.levels[2].stage_off == 256u * 4u + 256u * 2u, "oracle: BC7 stage offsets cumulative (block-row)");
    check(plan.stage_total == 256u * 4u + 256u * 2u + 256u * 1u, "oracle: BC7 stage total 1792 (block-row)");
    {
        int aligned = 1;
        for (uint32_t k = 0; k < plan.nlevels; k++) if (plan.levels[k].stage_off % 256u != 0) aligned = 0;
        check(aligned, "oracle: every stage offset 256-aligned");
    }

    // ETC2 RGB8A1 16x16 single level: row 4*8=32 -> bpr 256; len 128.
    off[0] = 0; len[0] = 128;
    check(texcomp_validate(149u, FEATS_ALL, 16, 16, 1, off, len, 128, &plan) == TC_OK, "oracle: ETC2 16x16 validates");
    check(plan.levels[0].row_bytes == 32 && plan.levels[0].bpr == 256 && plan.levels[0].src_len == 128, "oracle: ETC2 dims+bpr+len");
    check(plan.levels[0].block_rows == 4 && plan.levels[0].block_rows * plan.levels[0].row_bytes == plan.levels[0].src_len, "oracle: ETC2 block_rows 4 + read-extent == src_len");
    check(plan.stage_total == 256u * 4u, "oracle: ETC2 stage total 1024 (block-row)");

    // ASTC 8x8 16x16 two levels (16,8 - both block-multiple): prefix 2.
    off[0] = 0;    len[0] = 2 * 2 * 16;   // 64
    off[1] = 64;   len[1] = 1 * 1 * 16;   // 16
    check(texcomp_validate(171u, FEATS_ALL, 16, 16, 2, off, len, 80, &plan) == TC_OK, "oracle: ASTC8x8 16x16 x2 validates");
    check(plan.nlevels == 2u, "oracle: ASTC8x8 prefix 2 (no truncation)");
    check(plan.levels[0].row_bytes == 32 && plan.levels[0].bpr == 256, "oracle: ASTC8x8 L0 bpr");
    check(plan.levels[0].block_rows == 2 && plan.levels[1].block_rows == 1, "oracle: ASTC8x8 block_rows 2/1");
    check(plan.levels[1].stage_off == 256u * 2u && plan.levels[1].src_off == 64, "oracle: ASTC8x8 L1 offsets verbatim (block-row)");
    check(plan.stage_total == 256u * 2u + 256u * 1u, "oracle: ASTC8x8 stage total 768 (block-row)");

    // ASTC 8x8 base 8x8 with a 2-level request -> prefix 1 (4x4 sub-block).
    off[0] = 0; len[0] = 16;
    off[1] = 16; len[1] = 16;   // ignored (beyond prefix) but array-readable
    check(texcomp_validate(171u, FEATS_ALL, 8, 8, 2, off, len, 32, &plan) == TC_OK, "oracle: ASTC8x8 8x8 base validates");
    check(plan.nlevels == 1u && plan.requested_levels == 2u, "oracle: ASTC8x8 8x8 truncates 2->1");

    // sRGB twins resolve to their own wgpu values.
    off[0] = 0; len[0] = 256;
    check(texcomp_validate(146u, FEATS_ALL, 16, 16, 1, off, len, 256, &plan) == TC_OK && plan.fmt.webgpu_fmt == 0x3Fu, "oracle: BC7 sRGB twin 0x3F");
    len[0] = 128;
    check(texcomp_validate(150u, FEATS_ALL, 16, 16, 1, off, len, 128, &plan) == TC_OK && plan.fmt.webgpu_fmt == 0x43u, "oracle: ETC2 sRGB twin 0x43");
    len[0] = 256;
    check(texcomp_validate(158u, FEATS_ALL, 16, 16, 1, off, len, 256, &plan) == TC_OK && plan.fmt.webgpu_fmt == 0x4Bu, "oracle: ASTC4x4 sRGB twin 0x4B");
    len[0] = 64;
    check(texcomp_validate(172u, FEATS_ALL, 16, 16, 1, off, len, 64, &plan) == TC_OK && plan.fmt.webgpu_fmt == 0x59u, "oracle: ASTC8x8 sRGB twin 0x59");
}

// ---------------------------------------------------------------------------
// Section D: determinism (element-wise, house rule).
// ---------------------------------------------------------------------------
static void test_determinism(void) {
    TexCompPlan a, b;
    uint64_t off[TC_MAX_LEVELS], len[TC_MAX_LEVELS];
    for (uint32_t k = 0; k < 3; k++) {
        uint32_t d = 16u >> k; if (d == 0) d = 1;
        off[k] = (uint64_t)k * 1024;
        len[k] = (d / 4u) * (d / 4u) * 16u;
    }
    int ra = texcomp_validate(145u, FEATS_ALL, 16, 16, 3, off, len, 1u << 20, &a);
    int rb = texcomp_validate(145u, FEATS_ALL, 16, 16, 3, off, len, 1u << 20, &b);
    check(ra == TC_OK && rb == TC_OK, "determinism: both runs succeed");
    int same = (ra == rb) && (a.nlevels == b.nlevels) && (a.requested_levels == b.requested_levels)
            && (a.stage_total == b.stage_total)
            && (a.fmt.vk_format == b.fmt.vk_format) && (a.fmt.webgpu_fmt == b.fmt.webgpu_fmt);
    for (uint32_t k = 0; k < a.nlevels && same; k++) {
        same = a.levels[k].lw == b.levels[k].lw && a.levels[k].lh == b.levels[k].lh
            && a.levels[k].block_rows == b.levels[k].block_rows
            && a.levels[k].row_bytes == b.levels[k].row_bytes && a.levels[k].bpr == b.levels[k].bpr
            && a.levels[k].stage_off == b.levels[k].stage_off && a.levels[k].src_off == b.levels[k].src_off
            && a.levels[k].src_len == b.levels[k].src_len;
    }
    check(same, "determinism: plans element-wise identical");
}

int main(void) {
    test_table();
    test_refusals();
    test_oracle();
    test_determinism();
    printf("[texcomp] pass=%d fail=%d\n", g_pass, g_fail);
    if (g_fail == 0) printf("ALL GREEN\n");
    return g_fail == 0 ? 0 : 1;
}