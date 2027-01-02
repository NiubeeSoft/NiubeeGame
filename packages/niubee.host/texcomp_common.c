// texcomp_common.c - GPU texture compression arc 3 wave W2: the PURE
// validation + planning core (see texcomp_common.h for the full contract and
// the probe-pinned platform rules). ZERO webgpu dependency (the audio_common.c
// D8 precedent) - test_texcomp.c links ONLY this TU and runs headless on any
// CI. The GPU orchestration lives in render3d_common.c and consumes the plan
// derived here; ONE format table, ONE geometry rule (single source of truth).

#include "texcomp_common.h"

// ---- The pinned D1 format table (r223 spec section 6.2) -------------------
// vkFormat values verified against vulkan_core.h (the SAME values
// runtime/ktx2_decode.blood pins - keep the two tables in sync when widening);
// webgpu_fmt values verified against the vendored v29 webgpu.h:1075-1126.
// Extension is ADDITIVE on both sides together (a new row here needs a
// matching parser-table row + a headless-harness pin).
static const TexCompFmt k_texcomp_table[] = {
    // vk    wgpu   bw  bh  bpb  family
    { 145u, 0x3Eu, 4u, 4u, 16u, TC_FEAT_BC   },  // BC7_UNORM_BLOCK            -> BC7RGBAUnorm
    { 146u, 0x3Fu, 4u, 4u, 16u, TC_FEAT_BC   },  // BC7_SRGB_BLOCK             -> BC7RGBAUnormSrgb
    { 149u, 0x42u, 4u, 4u,  8u, TC_FEAT_ETC2 },  // ETC2_R8G8B8A1_UNORM_BLOCK  -> ETC2RGB8A1Unorm
    { 150u, 0x43u, 4u, 4u,  8u, TC_FEAT_ETC2 },  // ETC2_R8G8B8A1_SRGB_BLOCK   -> ETC2RGB8A1UnormSrgb
    { 157u, 0x4Au, 4u, 4u, 16u, TC_FEAT_ASTC },  // ASTC_4x4_UNORM_BLOCK       -> ASTC4x4Unorm
    { 158u, 0x4Bu, 4u, 4u, 16u, TC_FEAT_ASTC },  // ASTC_4x4_SRGB_BLOCK        -> ASTC4x4UnormSrgb
    { 171u, 0x58u, 8u, 8u, 16u, TC_FEAT_ASTC },  // ASTC_8x8_UNORM_BLOCK       -> ASTC8x8Unorm
    { 172u, 0x59u, 8u, 8u, 16u, TC_FEAT_ASTC },  // ASTC_8x8_SRGB_BLOCK        -> ASTC8x8UnormSrgb
};

#define TEXCOMP_TABLE_LEN (sizeof(k_texcomp_table) / sizeof(k_texcomp_table[0]))

int texcomp_lookup(uint32_t vk_format, TexCompFmt *out) {
    size_t i;
    if (out == NULL) return 0;
    for (i = 0; i < TEXCOMP_TABLE_LEN; i++) {
        if (k_texcomp_table[i].vk_format == vk_format) {
            *out = k_texcomp_table[i];
            return 1;
        }
    }
    return 0;
}

int texcomp_validate(uint32_t vk_format, uint32_t feats,
                     uint32_t w, uint32_t h, uint32_t nlevels,
                     const uint64_t *lvl_off, const uint64_t *lvl_len,
                     uint64_t px_len, TexCompPlan *plan) {
    TexCompFmt fmt;
    uint32_t k;
    uint64_t stage_total = 0;
    uint32_t prefix = 0;
    // First pass over the levels' DERIVED dimensions (the parser's rule
    // verbatim: max(1, base >> level)) to find the uploadable PREFIX and to
    // pre-flight every dimension/size guard BEFORE touching the plan.
    uint32_t lw[TC_MAX_LEVELS];
    uint32_t lh[TC_MAX_LEVELS];
    uint32_t bry[TC_MAX_LEVELS];   // W2.1: BLOCK rows per level (= lh/block_h)
    uint64_t expect[TC_MAX_LEVELS];

    if (plan == NULL || lvl_off == NULL || lvl_len == NULL) return TC_E_ARGS;
    if (w == 0 || h == 0) return TC_E_ARGS;
    if (nlevels == 0 || nlevels > TC_MAX_LEVELS) return TC_E_ARGS;
    if ((uint64_t)w * (uint64_t)h > (uint64_t)TC_MAX_PIXELS) return TC_E_SIZE;
    if (!texcomp_lookup(vk_format, &fmt)) return TC_E_FORMAT;
    if ((feats & fmt.family_bit) == 0u) return TC_E_FEATURE;
    // Level 0 must be block-multiple: the base texture's own subresource is
    // the sampler's anchor; a sub-block base has NO uploadable level at all.
    if (w % fmt.block_w != 0u || h % fmt.block_h != 0u) return TC_E_GEOMETRY;

    for (k = 0; k < nlevels; k++) {
        uint64_t dw = (uint64_t)w >> k;
        uint64_t dh = (uint64_t)h >> k;
        uint64_t nbx, nby;
        if (dw == 0) dw = 1;   // ktx2_mip_dim's floor exactly
        if (dh == 0) dh = 1;
        if (dw % fmt.block_w != 0u || dh % fmt.block_h != 0u) break;  // sub-block: stop the prefix
        lw[k] = (uint32_t)dw;
        lh[k] = (uint32_t)dh;
        bry[k] = (uint32_t)(dh / fmt.block_h);   // exact: divisibility checked above
        nbx = dw / fmt.block_w;
        nby = dh / fmt.block_h;
        // nbx*nby*bpb: with w*h <= TC_MAX_PIXELS and blocks >= 4x4x8B this
        // stays far inside u64 (the parser's own bound argument).
        expect[k] = nbx * nby * fmt.bytes_per_block;
        prefix = k + 1u;
    }
    if (prefix == 0u) return TC_E_GEOMETRY;   // level 0 passed above, so unreachable defensively

    // Second pass: per-level range/length validation + staging layout.
    for (k = 0; k < prefix; k++) {
        uint32_t row_bytes = (lw[k] / fmt.block_w) * fmt.bytes_per_block;
        uint32_t bpr = ((row_bytes + 255u) / 256u) * 256u;   // probe rule 2
        // W2.1 (r227 O-W3-a fix): the staging slice spans BLOCK rows, never
        // the pixel height - compressed level data is BLOCK-row organized.
        // bry[k] * row_bytes == expect[k] == lvl_len[k] exactly (validated
        // below), so the GPU lane's staging read can never pass src_len.
        uint64_t level_stage = (uint64_t)bpr * (uint64_t)bry[k];
        // Range check BY SUBTRACTION (tamper-resistant idiom).
        if (lvl_off[k] > px_len) return TC_E_SIZE;
        if (lvl_len[k] > px_len - lvl_off[k]) return TC_E_SIZE;
        // EXACT-size rule: the level's bytes must equal the derived block
        // multiple (the parser's own sized==expect rule mirrored).
        if (lvl_len[k] != expect[k]) return TC_E_SIZE;
        if (stage_total + level_stage > (uint64_t)TC_MAX_STAGE) return TC_E_SIZE;
        plan->levels[k].lw = lw[k];
        plan->levels[k].lh = lh[k];
        plan->levels[k].block_rows = bry[k];
        plan->levels[k].row_bytes = row_bytes;
        plan->levels[k].bpr = bpr;
        plan->levels[k].stage_off = stage_total;
        plan->levels[k].src_off = lvl_off[k];
        plan->levels[k].src_len = lvl_len[k];
        stage_total += level_stage;
    }
    plan->fmt = fmt;
    plan->nlevels = prefix;
    plan->requested_levels = nlevels;
    plan->stage_total = stage_total;
    return TC_OK;
}