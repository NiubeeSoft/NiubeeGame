// texcomp_common.h - GPU texture compression arc 3 wave W2 (r223 design spec
// docs/design-spec-gpu-texture-compression-r223.md section 6.3): the PURE
// validation + planning core for the compressed-texture upload seam.
//
// This header has ZERO webgpu/webgpu.h dependency (the audio_common.h D8
// precedent), so packages/niubee.host/test_texcomp.c links ONLY this TU and
// runs headless on any CI (ubuntu included) with no GPU - that is what makes
// the refusal matrix + geometry oracle CI-verifiable. The GPU orchestration
// (texture creation, staging, copies, submit) lives in render3d_common.c and
// CONSUMES the plan this TU derives; the two agree on ONE format table and
// ONE geometry rule (single source of truth, the R156 discipline).
//
// ---------------------------------------------------------------------------
// PROBE-PINNED PLATFORM RULES (throwaway probe, this machine: Apple M5 Ultra,
// macOS arm64, Metal, vendored wgpu-native v29.0.1.1 - recorded for the wave
// report; re-pin per platform class before widening):
//
// 1. FEATURE GATING: a device created WITHOUT the compression families in
//    requiredFeatures reports ZERO device features and REJECTS compressed
//    texture creation ("missing features" validation error) even when the
//    ADAPTER supports the family (O-10a re-pinned both directions). The host
//    layer therefore requests the adapter-supported families at device
//    creation (render3d_common.c nh3d_compressed_feature_request).
// 2. bytesPerRow: MUST be a multiple of 256 (COPY_BYTES_PER_ROW_ALIGNMENT)
//    for compressed buffer->texture copies TOO - block-width-only alignment
//    (64 B for a 16-wide BC7 row, 32 B for ETC2) is REJECTED at encode time.
//    NOTE: this CORRECTS the r223 spec section 6.3 prose ("compressed copy
//    alignment is block-width-based"); the 256 rule dominates. Since 256 is
//    a multiple of every D1 block byte width (8 and 16), rounding UP to 256
//    satisfies both rules simultaneously - the implemented rule is
//    bpr = ceil(row_bytes / 256) * 256.
// 3. Extents: a copy extent that is NOT a multiple of the format's block
//    dimensions is REJECTED (6x6 into a 4x4-block texture refused). Levels
//    whose derived dimensions fall below one block are therefore not
//    uploadable; the chain uploads up to the last block-multiple level
//    (PREFIX TRUNCATION - see texcomp_validate's contract).
// 4. (CORRECTED + EXTENDED BY W2.1 / r227 O-W3-a) rowsPerImage: the R226
//    probe found the level's PIXEL height validates on all three families;
//    W2.1's roundtrip block-mapping instrument (raw wgpu-native, watermark
//    payloads, copyTextureToBuffer readback) then proved rowsPerImage is
//    OBSERVATIONALLY INERT for compressed copies on wgpu-native v29/Metal
//    when bytesPerRow is EXPLICIT (rpr in {block_rows, pixel_height, UNDEF}
//    all yield identical position-preserving copies), and an UNDEFINED
//    bytesPerRow is REJECTED for multi-row copies ("Number of bytes per row
//    needs to be specified"). The shipped choice is rowsPerImage = block_rows
//    (= lh / block_h): semantically consistent with the staging slice (which
//    spans block_rows rows) and portable to backends that might address by
//    rpr. Extents stay PIXEL dimensions (block-multiples, probe rule 3).
// 5. The staging buffer must COVER the full copy range (offset + bpr*rows);
//    a short buffer is refused at encode time (OOB-copy validation).
// 6. A dirty uncaptured-error window (any Path-A validation error between
//    texture creation and command-buffer finish) MUST NOT be submitted:
//    wgpuQueueSubmit on such a window PANICS (Path-B abort, SIGABRT -
//    probe-pinned). render3d_common.c gates the window on nh3d_error_gen().
// ---------------------------------------------------------------------------
//
// Error-code doctrine (D8, fail-closed, never traps): every failure path
// returns a non-zero code; nothing here crashes or aborts. The codes are the
// FFI-visible return values of the nh3d_upload_compressed* / slot siblings.

#ifndef NH_TEXCOMP_COMMON_H
#define NH_TEXCOMP_COMMON_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---- Error codes (public surface; the FFI wrappers return these verbatim) --
// 0 = success. Non-zero = refusal (codes 1-5 and 7 happen with NO GPU work
// started; code 6 means a GPU resource failed INSIDE the gated window - the
// window was released and nothing was submitted).
#define TC_OK           0
#define TC_E_ARGS       1   // NULL pointer / zero dimension / bad nlevels domain
#define TC_E_FORMAT     2   // vk_format outside the pinned D1 table
#define TC_E_FEATURE    3   // the format's family bit absent from the feature mask
#define TC_E_GEOMETRY   4   // level-0 not block-multiple, or NO level uploadable
#define TC_E_SIZE       5   // level length mismatch, range out-of-bounds, overflow
#define TC_E_GPU        6   // GPU resource failure inside the gated window
#define TC_E_NOMEM      7   // staging allocation failure (refuse closed, no GPU work lost)

// ---- Compression family feature bits (the query bitmask layout) -----------
// Mirrors the WebGPU family feature names (TextureCompressionBC/ETC2/ASTC);
// the bit POSITIONS are this module's contract (bit0 BC, bit1 ETC2, bit2
// ASTC), independent of the wgpu enum values 0x4/0x6/0x7.
#define TC_FEAT_BC    0x1u
#define TC_FEAT_ETC2  0x2u
#define TC_FEAT_ASTC  0x4u

// ---- Pinned format table entry (the D1 subset; r223 spec section 6.2) -----
// vkFormat values are Vulkan enums, verified against vulkan_core.h (the SAME
// table runtime/ktx2_decode.blood pins - extension is additive on BOTH sides
// together). webgpu_fmt is the WebGPU enum VALUE from the vendored v29
// webgpu.h (BC7RGBAUnorm=0x3E ... ASTC8x8UnormSrgb=0x59); render3d_common.c
// lane casts it to its own format enum at the boundary (this TU stays free of
// any GPU-library dependency - the headless-testability precedent).
typedef struct TexCompFmt {
    uint32_t vk_format;        // Vulkan enum (the lookup key)
    uint32_t webgpu_fmt;       // WebGPU enum value (vendored v29 header)
    uint32_t block_w;          // block width in pixels
    uint32_t block_h;          // block height in pixels
    uint32_t bytes_per_block;  // block payload size in bytes
    uint32_t family_bit;       // TC_FEAT_* membership
} TexCompFmt;

// Table lookup: 1 on hit (*out filled), 0 on miss (out untouched). The table
// is the SINGLE SOURCE for block geometry on the GPU lane (the parser's table
// mirrors it; the headless harness pins both agree).
int texcomp_lookup(uint32_t vk_format, TexCompFmt *out);

// ---- Upload plan (pure integer derivation) --------------------------------
// Max chain length - mirrors render3d_common.h's NH3D_CHAIN_MAX_LEVELS (32).
#define TC_MAX_LEVELS 32u

// Pixel cap - mirrors runtime/ktx2_decode.blood's KTX2_MAX_PIXELS (16 Mi).
// Bounds the staging allocation fail-closed BEFORE any allocation.
#define TC_MAX_PIXELS 16777216u

// Staging ceiling (1 GiB) - defense in depth over the pixel cap.
#define TC_MAX_STAGE 0x40000000ull

// One level's derived copy plan. Dimensions follow the PARSER's derivation
// EXACTLY (runtime/ktx2_decode.blood ktx2_mip_dim: lw = max(1, w >> level)),
// so an import-side Ktx2Image's chain crosses byte-for-byte.
typedef struct TexCompLevelPlan {
    uint32_t lw;           // level width in pixels (block-multiple, >= block_w)
    uint32_t lh;           // level height in PIXELS (texture extents ONLY -
                           //   NOT the copy rows; see block_rows, W2.1)
    uint32_t block_rows;   // W2.1 (r227 O-W3-a fix): the number of BLOCK rows
                           //   in the source data (= lh / block_h; the
                           //   geometry rule guarantees exact divisibility).
                           //   The staging loop iterates THIS (block_rows x
                           //   row_bytes == src_len exactly - the OOB-read
                           //   elimination, ASAN-witnessed) and the copy's
                           //   rowsPerImage is THIS (consistent with the
                           //   staging slice; empirically inert for addressing
                           //   on wgpu-native v29/Metal - header rule 4).
                           //   Compressed level data is BLOCK-row organized;
                           //   lh stays for the texture EXTENTS.
    uint32_t row_bytes;    // (lw / block_w) * bytes_per_block (exact, no padding)
    uint32_t bpr;          // ceil(row_bytes / 256) * 256 (probe rule 2)
    uint64_t stage_off;    // cumulative staging offset (256-aligned by construction)
    uint64_t src_off;      // = lvl_off[level] verbatim (caller-supplied)
    uint64_t src_len;      // = lvl_len[level] (validated == the exact block size)
} TexCompLevelPlan;

typedef struct TexCompPlan {
    TexCompFmt fmt;             // the resolved table entry
    uint32_t nlevels;           // the DERIVED prefix count (<= input nlevels)
    uint32_t requested_levels;  // the input nlevels verbatim (diagnostics)
    TexCompLevelPlan levels[TC_MAX_LEVELS];
    uint64_t stage_total;       // the single staging buffer's exact size
} TexCompPlan;

// Full validation + plan derivation (NO GPU work - pure integer math).
//
// CONTRACT:
//  - vk_format must be in the pinned table (else TC_E_FORMAT).
//  - feats must carry the format's family bit (else TC_E_FEATURE) - the
//    caller passes the cached adapter/device feature mask.
//  - w/h > 0, w*h <= TC_MAX_PIXELS, and level 0's dimensions MUST be
//    block-multiples (else TC_E_GEOMETRY / TC_E_SIZE for the pixel cap).
//  - nlevels in [1, TC_MAX_LEVELS] (else TC_E_ARGS).
//  - CHAIN PREFIX (probe rule 3): levels derive as max(1, base >> k); the
//    plan covers the longest prefix whose EVERY level is block-multiple
//    (dimensions shrink monotonically, so once a level is sub-block the rest
//    are too). A prefix of length 0 (level 0 itself sub-block) refuses
//    TC_E_GEOMETRY. Truncation is the DOCUMENTED deviation from the r223
//    spec's D7 letter ("mipLevelCount = levelCount"): sub-block levels are
//    not copyable on any conformant backend, so the GPU texture carries
//    mipLevelCount = the prefix; the file's own levels are consumed as-is
//    up to that point (no engine-side mip GENERATION - D7's spirit kept).
//  - Per uploaded level: lvl_len[k] must EQUAL the exact block-multiple size
//    (nbx*nby*bytes_per_block - the parser's own rule) else TC_E_SIZE; the
//    range [lvl_off[k], lvl_off[k]+lvl_len[k]) must lie inside px_len,
//    checked BY SUBTRACTION (tamper-resistant idiom) else TC_E_SIZE.
//    Inter-level padding (KTX2 scheme-0 4-alignment) is ALLOWED - px_len may
//    exceed the summed level lengths (the data region is passed verbatim).
//  - W2.1 STAGING READ EXTENT: block_rows[k] * row_bytes[k] == lvl_len[k]
//    EXACTLY for every uploaded level (the OOB-read elimination: the GPU
//    lane's staging loop copies precisely this many bytes per level, never
//    past the validated range). level_stage = bpr * block_rows (BLOCK rows,
//    never the pixel height lh - the r227 O-W3-a defect).
//  - Overflow: the staging total must stay inside TC_MAX_STAGE (else
//    TC_E_SIZE); all intermediate math is u64.
//
// On ANY refusal the plan is untouched (fail-closed, zero partial state).
// On success *plan holds the full copy plan (stage_total = the exact buffer
// size the GPU lane allocates).
int texcomp_validate(uint32_t vk_format, uint32_t feats,
                     uint32_t w, uint32_t h, uint32_t nlevels,
                     const uint64_t *lvl_off, const uint64_t *lvl_len,
                     uint64_t px_len, TexCompPlan *plan);

#ifdef __cplusplus
}
#endif

#endif // NH_TEXCOMP_COMMON_H