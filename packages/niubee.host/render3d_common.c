#include "render3d_common.h"
// wgpu.h carries the wgpu-native extensions (wgpuDevicePoll) that the
// round-99 depth-readback entry needs; every native host TU already includes
// both headers in this order (host.m / host_linux.c / host_win.c).
#include <webgpu/wgpu.h>
#include <string.h>
#include <stdint.h>
#include <stdio.h>  // fprintf - the Arc C uncaptured-error callback's logging
#include <stdlib.h> // malloc/free - the Arc C user-shader source store
#include <math.h>   // sqrtf - round-100 light-convention normalization

// Local string-view helper (same shape as the hosts' internal sv()).
static WGPUStringView sv3(const char *s) {
    WGPUStringView v;
    v.data = s;
    v.length = strlen(s);
    return v;
}

// ---- Arc C (user-editable shaders): the engine-wide uncaptured-error ------
// surface. See render3d_common.h's section note for the full mechanism record
// (the Phase-0 probe: Path A = the device's uncapturedErrorCallbackInfo slot,
// capturable; Path B = direct FFI panics at submit/map, always fatal). The
// three native hosts install nh3d_device_error_cb on their device descriptor;
// fail-closed lanes gate on the monotonic counter via nh3d_error_gen().
// THREADING: the library header warns the callback may fire at any time; the
// Phase-0 probe observed SYNCHRONOUS dispatch on the calling thread for every
// class tested, and the module's single-threaded-main assumption covers the
// gate pattern (a torn counter read only ever trips a gate closed, never
// open). g_3d_err_logged is callback-internal state guarded by the same
// assumption.
static volatile int g_3d_err_gen = 0;     // monotonic error counter (gate signal)

void nh3d_device_error_cb(WGPUDevice const *device, WGPUErrorType type,
                          WGPUStringView message, void *userdata1,
                          void *userdata2) {
    (void)device; (void)userdata1; (void)userdata2;
    int gen = ++g_3d_err_gen;
    // Flood-bounded logging (documented policy): the first NH3D_ERR_LOG_FIRST
    // errors log verbatim; thereafter one summary line every
    // NH3D_ERR_LOG_EVERY further errors. The counter stays exact regardless.
    if (gen <= NH3D_ERR_LOG_FIRST) {
        char buf[512];
        size_t n = message.length < sizeof(buf) - 1 ? message.length : sizeof(buf) - 1;
        if (message.data != NULL && n > 0) memcpy(buf, message.data, n);
        if (n == 0) buf[0] = '\0';
        fprintf(stderr, "nh3d: uncaptured device error #%d type=%d: %s\n",
                gen, (int)type, buf);
    } else if ((gen - NH3D_ERR_LOG_FIRST) % NH3D_ERR_LOG_EVERY == 0) {
        fprintf(stderr, "nh3d: uncaptured device error #%d (repeat details suppressed; counter live)\n", gen);
    }
}

int nh3d_error_gen(void) {
    return g_3d_err_gen;
}

// Forward declarations: the round-100 light-convention builder and the shadow
// resource core (both defined in the round-100 section below); nh3d_draw_mesh
// needs the former for the Phase-C uniform, nh3d_ensure needs the latter for
// the Phase-C coupling (the core never re-enters nh3d_ensure - no recursion).
// Round 103 adds the PCF pipeline lazy-ensure (defined in the round-103
// section at the file's end); nh3d_draw_mesh needs it for the opt-in branch.
// Round 107 adds the PBR pipeline lazy-ensure + the view-proj camera-position
// extraction (both defined in the round-107 section at the file's end);
// nh3d_draw_mesh needs them for the PBR opt-in branch (precedence over PCF -
// documented deviation W4 in render3d_common.h).
// Round 108 (multi-light slots): the slot-parameterized view-proj builder, the
// slot-1 resource ensure, the per-slot all-lit clear, the slot-aware single-mesh
// draw, and the five resize rebind helpers (defined in the post-round-104
// section) are forward-declared here because the draw path and the setters
// reference them before their definitions.
static void nh3d_shadow_viewproj_at(int slot, float *out);
static int nh3d_shadow_ensure_core(const Nh3dHost *h);
static int nh3d_shadow_ensure_slot1(const Nh3dHost *h);
static int nh3d_shadow_clear_slot(const Nh3dHost *h, int slot);
static int nh3d_draw_mesh_slot(const Nh3dHost *h, const float *verts, uint64_t nv,
                               const uint16_t *idx, uint64_t ni, const float *view_proj,
                               const float *light, float ambient, int clear_first,
                               int slot);
static WGPUBindGroup nh3d_rebind_main(const Nh3dHost *h, WGPUTextureView nview);
static WGPUBindGroup nh3d_rebind_sviz(const Nh3dHost *h, WGPUTextureView nview);
static WGPUBindGroup nh3d_rebind_pcf(const Nh3dHost *h, WGPUTextureView nview);
static WGPUBindGroup nh3d_rebind_svizp(const Nh3dHost *h, WGPUTextureView nview);
static WGPUBindGroup nh3d_rebind_pbr(const Nh3dHost *h, WGPUTextureView nview);
// Arc C part 8 (skinning shadow-slot variant): the skinning render lane's bind
// group captures g_3d_shview (binding 1), so it JOINS the resize rebuild list
// as site 13; this helper mirrors nh3d_skinr_ensure's entries exactly but reads
// the CURRENT shadow view passed EXPLICITLY (the R105 stale-handle discipline).
static WGPUBindGroup nh3d_rebind_skin(const Nh3dHost *h, WGPUTextureView nview);
// Arc C deepening part 28 (skinned CASCADE consumption): the skinning lane's
// DEDICATED cascade bind group (g_3d_skinr_bg_casc - the 9-entry cascade
// layout, bindings 1/2 = slot 0's TWO cascade range views) JOINS the resize
// rebuild list as site 19; this helper mirrors nh3d_skinr_casc_ensure's entries
// exactly but reads the CURRENT cascade views passed EXPLICITLY (the R105
// stale-handle discipline - the nh3d_rebind_casc dual-view form).
static WGPUBindGroup nh3d_rebind_skin_casc(const Nh3dHost *h, WGPUTextureView v0, WGPUTextureView v1);
// Arc C part 8: TENTATIVE forward declarations of the skinning render lane's
// globals - nh3d_rebind_skin and the resize rebuild list (site 13) reference
// them BEFORE the skinning section's real definitions (this file's single-TU
// layout puts the skinning lane near the end). The tentative defs merge with
// the real definitions in the skinning section (C99 6.9.2: at most one
// definition per TU; tentative defs are zero-initialized, matching the real
// defs' 0/NULL initializers exactly - no semantic difference).
static int g_3d_skinr_ready;
static WGPUBindGroupLayout g_3d_skinr_bgl;
static WGPUBindGroup g_3d_skinr_bg;
static WGPUBuffer g_3d_skin_vpub;
// Arc C deepening part 28: the skinning lane's DEDICATED cascade-lane globals
// (the same tentative-def merge pattern - the resize rebuild list (site 19),
// the slot-rebuild helper and the atlas-sampler rebuild reference them BEFORE
// the skinning section's real definitions).
static int g_3d_skinr_casc_ready;
static WGPUBindGroupLayout g_3d_skinr_casc_blay;
static WGPUPipelineLayout g_3d_skinr_casc_play;
static WGPUBindGroup g_3d_skinr_bg_casc;
static WGPUBuffer g_3d_skinr_cascub;
static int nh3d_pcf_ensure(const Nh3dHost *h);
static int nh3d_pbr_ensure(const Nh3dHost *h);
static int nh3d_vp_cam(const float *vp, float *out);
// Round 109 (GPU-lane cascades): the cascade draw-pipeline lazy-ensure, the
// per-slot cascade-resource ensure, the cascade draw bind-group rebind helper,
// the CPU-lane split-formula port and the band view-proj builder (all defined
// in the round-109 section at the file's end); nh3d_draw_mesh_slot needs the
// first three for the cascade opt-in branch (precedence over PCF - documented
// in render3d_common.h) and nh3d_shadow_clear_slot / nh3d_shadow_set_resolution
// need the cascade state they share.
static int nh3d_casc_ensure(const Nh3dHost *h);
static int nh3d_shadow_ensure_cascade(const Nh3dHost *h, int slot);
static WGPUBindGroup nh3d_rebind_casc(const Nh3dHost *h, WGPUTextureView v0, WGPUTextureView v1);
static void nh3d_cascade_split(float znear, float zfar, float blend, float *mid, float *band);
static void nh3d_shadow_band_viewproj_at(int slot, float zn, float zf, float *out);
static void nh3d_cascade_params_at(int slot, float *cu);
// Arc C (user-editable shaders): the gated lazy compile of the user-fragment
// pipeline variant (defined in the Arc C section at the file's end);
// nh3d_draw_mesh_slot needs it for the user opt-in branch (PRECEDENCE over
// PBR/cascade/PCF - documented in render3d_common.h).
static int nh3d_user_ensure(const Nh3dHost *h);
// Round-135 (GPU-lane alpha blending): the gated lazy creation of the
// TRANSPARENT pipeline variant (blend state + depth-write OFF; defined in the
// round-135 section after the material setters); nh3d_draw_mesh_slot needs it
// for the BOTTOM-of-chain transparency selection (material alpha < 1.0 while
// no higher-priority knob runs - documented in render3d_common.h).
static int nh3d_alpha_ensure(const Nh3dHost *h);
// Arc C MRT deepening: the gated lazy creation of the two-target pipeline
// variant + its auxiliary texture (defined in the MRT section at the file's
// end); nh3d_draw_mesh_slot needs it for the MRT opt-in branch (TOP
// PRECEDENCE over USER/PBR/cascade/PCF - documented in render3d_common.h).
static int nh3d_mrt_ensure(const Nh3dHost *h);
// Arc C part 12 (GPU tangent consumption): the tan-NRM pipeline variant's
// lazy creation + bind-group rebind helper (defined in the part-12 section
// after the slot-texture setters). The variant's bind group CAPTURES
// g_3d_shview (binding 3 - the PBR family composes the shadow factor), so it
// JOINS the resize rebuild list as site 14; the rebind helper mirrors
// nh3d_pbr_ensure's entries plus binding 10 (the NRM slot view) and reads the
// CURRENT shadow view passed EXPLICITLY (the R105 stale-handle discipline).
// TENTATIVE defs of the part-12 globals the resize path references before the
// section's real definitions (the skinning-lane tentative-def pattern above;
// the ready flag / group merge with their zero-initializers exactly).
static int nh3d_tannrm_ensure(const Nh3dHost *h);
static WGPUBindGroup nh3d_rebind_tannrm(const Nh3dHost *h, WGPUTextureView nview);
static int g_3d_tannrm_ready;
static WGPUBindGroup g_3d_tnbgb;
// Arc C part 14 (GPU multi-UV): the multi-UV pipeline variant's lazy creation
// + bind-group rebind helper (defined in the part-14 section after the NRM
// scale setter). The variant's bind group CAPTURES g_3d_shview (binding 3 -
// the PBR family composes the shadow factor) exactly like the tan-NRM
// variant, so it JOINS the resize rebuild list as site 15; the rebind helper
// mirrors nh3d_tannrm_ensure's entries plus binding 15 (the UvcU routing-flag
// uniform - a STATIC buffer object, recaptured like every other entry) and
// reads the CURRENT shadow view passed EXPLICITLY (the R105 stale-handle
// discipline). TENTATIVE defs of the part-14 globals the resize path references
// before the section's real definitions (the skinning-lane tentative-def
// pattern above; the ready flag / group merge with their zero-initializers
// exactly).
static int nh3d_uv1_ensure(const Nh3dHost *h);
static WGPUBindGroup nh3d_rebind_uv1(const Nh3dHost *h, WGPUTextureView nview);
static int g_3d_uv1_ready;
static WGPUBindGroup g_3d_uvbg;
// Arc C part 15 (composed shader variants): the COMPOSED tan+uv1 pipeline
// variant's lazy creation + bind-group rebind helper (defined in the part-15
// section after the multi-UV setter). The variant composes the R138 TBN prefix
// and the R140 select() routing into ONE kernel (stride-60 vertex state + the
// NRM/uv1/sampler capabilities of both parents); its bind group CAPTURES
// g_3d_shview (binding 3) exactly like both parents, so it JOINS the resize
// rebuild list as site 16; the rebind helper mirrors nh3d_rebind_uv1's entries
// (binding 15 = the composed variant's OWN UvcU buffer - dedicated, the
// R103 cross-lane-reuse lesson) and reads the CURRENT shadow view passed
// EXPLICITLY (the R105 stale-handle discipline). TENTATIVE defs of the part-15
// globals the resize path references before the section's real definitions (the
// skinning-lane tentative-def pattern above; the ready flag / group merge with
// their zero-initializers exactly).
static int nh3d_tbnuv1_ensure(const Nh3dHost *h);
static WGPUBindGroup nh3d_rebind_tbnuv1(const Nh3dHost *h, WGPUTextureView nview);
// Arc C part 16: the `base_on` parameter carries the per-draw base-uv1 field
// value (1 when the base_tex_uv1 module state is set AND the mesh gate passed;
// 0 otherwise - the INERT-to-factors-only outcome) computed ONCE by
// nh3d_draw_mesh_uv1's routing rule.
static int nh3d_draw_mesh_tbn_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                  const uint16_t *idx, uint64_t ni, const float *view_proj,
                                  const float *light, float ambient, int clear_first, int base_on);
static int g_3d_tbnuv1_ready;
static WGPUBindGroup g_3d_tbn_uvbg;
// Arc C part 17 (binary-family base-uv1 routing): the BINARY uv1 pipeline
// variant's lazy creation + draw helper (defined in the part-17 section after
// the part-16 base_tex_uv1 setter). The variant SHARES the part-14 multi-UV
// variant's resources - the 16-entry bind-group layout (g_3d_uv1_blay), the
// bind group (g_3d_uvbg), the stride-60 vertex buffer (g_3d_uvbuf) and the
// UvcU uniform (g_3d_uvcub) - so it JOINS the resize rebuild via site 15 with
// ZERO new capture sites (nh3d_binuv1_ensure routes through nh3d_uv1_ensure,
// which sets g_3d_uv1_ready and lands the site-15 rebuild). Its OWN pipeline
// object (g_3d_pipe_binuv1) carries the binary/Lambert fragment stage with the
// uv1 interpolant + the gated white-literal base sample (the R142 semantics
// mirrored onto the binary family). TENTATIVE defs of the part-17 globals the
// draw path references before the section's real definitions (the skinning-
// lane tentative-def pattern above; the ready flag merges with its zero-
// initializer exactly).
static int nh3d_binuv1_ensure(const Nh3dHost *h);
static int nh3d_draw_mesh_binuv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                 const uint16_t *idx, uint64_t ni, const float *view_proj,
                                 const float *light, float ambient, int clear_first, int base_on);
static int g_3d_binuv1_ready;
static WGPURenderPipeline g_3d_pipe_binuv1;
// Arc C part 18 (remaining binary-stage uv1 compositions): the ALPHA-uv1 and
// MRT-uv1 lazy pipeline variants + their draw helpers (defined in the part-18
// section after the part-17 binary uv1 section). BOTH share the part-14
// multi-UV variant's resources - the 16-entry bind-group layout (g_3d_uv1_blay),
// the bind group (g_3d_uvbg), the stride-60 vertex buffer (g_3d_uvbuf) and the
// UvcU uniform (g_3d_uvcub) - so each JOINS the resize rebuild via site 15 with
// ZERO new capture sites (their ensures route through nh3d_uv1_ensure; the
// MRT-uv1 ensure ALSO routes through nh3d_mrt_ensure for the shared auxiliary
// texture lifecycle). TENTATIVE defs of the part-18 globals the draw path
// references before the section's real definitions (the skinning-lane
// tentative-def pattern above; the ready flags merge with their zero-
// initializers exactly).
static int nh3d_alpha_uv1_ensure(const Nh3dHost *h);
static int nh3d_mrt_uv1_ensure(const Nh3dHost *h);
static int nh3d_draw_mesh_alpha_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                    const uint16_t *idx, uint64_t ni, const float *view_proj,
                                    const float *light, float ambient, int clear_first, int base_on);
static int nh3d_draw_mesh_mrt_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                  const uint16_t *idx, uint64_t ni, const float *view_proj,
                                  const float *light, float ambient, int clear_first, int base_on);
static int g_3d_alpha_uv1_ready;
static WGPURenderPipeline g_3d_pipe_alpha_uv1;
static int g_3d_mrt_uv1_ready;
static WGPURenderPipeline g_3d_pipe_mrt_uv1;
// Arc C part 19 (PCF+uv1 composition): the PCF-uv1 lazy pipeline variant + its
// DEDICATED 8-entry bind-group layout/bind group/PCFP uniform + the rebind
// helper + the draw helper (defined in the part-19 section after the part-18
// compositions). The variant SHARES the part-14 multi-UV variant's stride-60
// vertex buffer (g_3d_uvbuf) and UvcU uniform (g_3d_uvcub) via
// nh3d_uv1_ensure (the binuv1 DRY precedent), but carries its OWN 8-entry
// layout (the PCF variant's 7 bindings + UvcU@7 - the R144 probe's dedicated
// shape; PCFP has NO home in the shared 16-entry uv1 layout) + its OWN bind
// group (g_3d_pcfuv1_bg - captures the atlas view at binding 1 and the shadow
// view at binding 3, so it JOINS the resize rebuild list across the three
// rebuild paths as a NEW capture site) + its OWN 8-byte PCFP uniform buffer
// (g_3d_pcfuv1_ub - the stride-32 PCF lane's g_3d_pcfub stays untouched).
// TENTATIVE defs of the part-19 globals the resize path references before the
// section's real definitions (the skinning-lane tentative-def pattern above;
// the ready flag merges with its zero-initializer exactly).
static int nh3d_pcf_uv1_ensure(const Nh3dHost *h);
static WGPUBindGroup nh3d_rebind_pcf_uv1(const Nh3dHost *h, WGPUTextureView nview);
static int nh3d_draw_mesh_pcf_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                  const uint16_t *idx, uint64_t ni, const float *view_proj,
                                  const float *light, float ambient, int clear_first, int base_on);
static int g_3d_pcf_uv1_ready;
static WGPURenderPipeline g_3d_pipe_pcf_uv1;
static WGPUBindGroupLayout g_3d_pcfuv1_blay;
static WGPUBindGroup g_3d_pcfuv1_bg;
static WGPUBuffer g_3d_pcfuv1_ub;
// Arc C part 20 (CASCADE+uv1 composition): the CASCADE-uv1 lazy pipeline
// variant + its DEDICATED 9-entry bind-group layout/bind group/CascU uniform
// + the rebind helper + the draw helper (defined in the part-20 section after
// the part-19 compositions). The variant SHARES the part-14 multi-UV variant's
// stride-60 vertex buffer (g_3d_uvbuf) and UvcU uniform (g_3d_uvcub) via
// nh3d_uv1_ensure (the binuv1/pcfuv1 DRY precedent), but carries its OWN
// 9-entry layout (the CASCADE variant's 8 bindings - TWO depth textures +
// CascU - + UvcU@8; the R144 probe's dedicated shape, re-verified by the
// part-20 P0 probe) + its OWN bind group (g_3d_cascuv1_bg - captures BOTH
// slot-0 cascade views at bindings 3/4 + the atlas view at binding 1, so it
// JOINS the resize rebuild list across the three rebuild paths: scene-resize
// site 18 mirroring the sites 11/12 cascade rebind shape + the slot-rebuild
// ninth pointer + the atlas-sampler-rebuild fourteenth entry) + its OWN 16-byte
// CascU uniform buffer (g_3d_cascuv1_cb - the stride-32 cascade lane's
// g_3d_cascub stays untouched; nh3d_casc_ensure is NEVER called from this
// path). TENTATIVE defs of the part-20 globals the resize path references
// before the section's real definitions (the skinning-lane tentative-def
// pattern above; the ready flag merges with its zero-initializer exactly).
static int nh3d_casc_uv1_ensure(const Nh3dHost *h);
static WGPUBindGroup nh3d_rebind_casc_uv1(const Nh3dHost *h, WGPUTextureView v0, WGPUTextureView v1);
static int nh3d_draw_mesh_casc_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                   const uint16_t *idx, uint64_t ni, const float *view_proj,
                                   const float *light, float ambient, int clear_first, int base_on);
static int g_3d_casc_uv1_ready;
static WGPURenderPipeline g_3d_pipe_casc_uv1;
static WGPUBindGroupLayout g_3d_cascuv1_blay;
static WGPUBindGroup g_3d_cascuv1_bg;
static WGPUBuffer g_3d_cascuv1_cb;
// Arc C part 21 (USER+uv1 prelude-contract extension): the USER stage's uv1
// composition - the shader arc's LAST deferred stage-knob composition post-R146
// (the R144 feasibility matrix (e)). The design in one paragraph: R144 found
// the engine CANNOT inject the gated-base-sample semantics into user-authored
// fragment code - the composition could only PROVIDE the uv1 interpolant + the
// UvcU flags for the user shader to CONSUME itself (a prelude-contract
// EXTENSION), and the naive composition over the shared uv1 layout hits the
// binding-order silent-wrong class (the uv1 layout swaps MatU@5/BiasU@6 vs the
// user prelude's documented main order - a user reading biasu@5 would read
// MatU bytes; the part-21 P0 probe witnessed the swap SILENTLY rendering wrong
// bytes on real Metal). THIS part lands the contract extension: the extended
// prelude (kUserUv1Prelude = kUserShaderPrelude's declarations VERBATIM + the
// stride-60 VsIn additions + the uv1 VsOut interpolant + the UvcU struct/@15
// declaration) + the DEDICATED 14-entry bind-group layout (the MAIN layout's
// entry set verbatim - BiasU@5/MatU@6 MAIN ORDER PRESERVED - + UvcU@15, the
// multi-UV family convention; bindings 10/14 stay ABSENT exactly like the main
// layout, so a user source declaring them refuses fail-closed) + its OWN bind
// group (g_3d_useruv1_bg - captures the atlas view at binding 1 + g_3d_shview
// at binding 3 + the slot views at 7/8/9, so it JOINS the resize rebuild list
// across the three rebuild paths: scene-resize site 19 + the slot-rebuild tenth
// pointer + the atlas-sampler-rebuild fifteenth entry). The variant SHARES the
// part-14 multi-UV variant's stride-60 vertex buffer (g_3d_uvbuf) and UvcU
// uniform (g_3d_uvcub) via nh3d_uv1_ensure (the binuv1 DRY precedent). The
// user's registered source keeps supplying @fragment fn fs_user(i: VsOut); the
// extended VsOut's NEW uv1 field is ADDITIVE (pre-existing sources compile
// unchanged - they simply do not read it). The engine PROVIDES uv1 + UvcU; the
// user CONSUMES them per the documented contract (the gated-base sampling is
// the USER's own code gated on uvc.base_uv1 > 0.5 - R144's framing realized).
// TENTATIVE defs of the part-21 globals the resize/rebuild paths reference
// before the section's real definitions (the skinning-lane tentative-def
// pattern above; the ready/failed flags merge with their zero-initializers).
static int nh3d_user_uv1_ensure(const Nh3dHost *h);
static WGPUBindGroup nh3d_rebind_useruv1(const Nh3dHost *h, WGPUTextureView nview);
static int nh3d_draw_mesh_user_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                   const uint16_t *idx, uint64_t ni, const float *view_proj,
                                   const float *light, float ambient, int clear_first, int base_on);
static int g_3d_user_uv1_ready;
static int g_3d_user_uv1_failed;
static WGPURenderPipeline g_3d_pipe_user_uv1;
static WGPUBindGroupLayout g_3d_useruv1_blay;
static WGPUBindGroup g_3d_useruv1_bg;

// ---- Shared 3D mesh core: perspective + depth buffer + Lambert ----
// Host-independent wgpu C API shared by every native host (mac .m, win .c);
// see render3d_common.h for the interface. Draws indexed meshes into the
// host-provided scene target so each host's composite/present flow shows 3D
// scenes unchanged. The color-target format is BGRA8Unorm on all current
// hosts (their nh_gi_ensure creates the scene/light targets that way).
// ROUND 100 PHASE C (sanctioned behavior change): the fragment stage now
// samples the light-POV shadow map (binding 3/4) via textureSampleCompare
// (Less + light-ward comparison bias - a surface comparing against its OWN
// recorded depth reads LIT; the bias was the round-100 baked 0.002 literal and
// is the nh3d_shadow_set_bias module state since round 104, DEFAULT 0.002 =
// byte-neutral) and multiplies the lit color by the shadow factor (1.0 = lit,
// 0.0 = shadowed; binary this round). The main pipeline therefore REQUIRES the
// shadow target (nh3d_ensure creates it on its critical path - documented
// coupling). BEHAVIOR NEUTRALITY for existing consumers: the shadow target is
// CLEARED TO 1.0 AT CREATION (all-lit), so a consumer that draws meshes
// WITHOUT rendering a shadow map first sees factor 1.0 everywhere (ref <= 0.998
// < stored 1.0 under Less at the default bias) and byte-identical output to
// pre-round-100; only scenes that explicitly render a shadow map (or rely on
// the creation-time clear being overwritten) get modulation. Pre-verified on
// macOS arm64 / wgpu-native v29 before shipping (standalone probe: module +
// 5-binding pipeline + bind group + lit-path draw all validate on real Metal;
// the house abort trap makes pre-verification mandatory). Round-104 re-verified
// the 6-binding variant (BiasU added) with the same standalone-probe discipline.
// ROUND 134 (GPU-lane material honoring): fs_mesh now consumes the MatU
// material uniform at BINDING 6 (the shared g_3d_matub buffer - the R107/R112
// module-state family made REAL for the default lane): albedo factor x atlas
// texel, emission ADDED last (the mat_shade_pbr:199 convention), and the
// KHR_materials_unlit flag bypassing the lighting term AND the shadow
// modulation entirely (the sw3d lane's unlit semantics - out = albedo-term +
// emission, nothing else; the GPU lane additionally skips the shadow factor,
// documented deviation - the CPU lane carries no shadow term). NEUTRALITY
// (measured, not argued): the DEFAULT material state (white albedo / zero
// emission / unlit off) reduces the new body to the old one VALUE-FOR-VALUE
// (1.0x is IEEE-exact; x+0.0 is IEEE-exact) AND the probe measured the two
// fragment stages BYTE-IDENTICAL on real Metal (framediff=0 - no codegen
// drift; probe record: scripts/host-depth-check.sh header). The 7-entry
// layout joins the USER/MRT lanes' SHARED main layout automatically (their
// pipelines wrap g_3d_main_blay; the extra entry is unused-by-shader legal
// WebGPU - probed). See render3d_common.h's ROUND-134 section for the full
// design record.
static const char kMesh3dWgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    // Round-104: the comparison bias is a UNIFORM field now (the round-100
    // baked 0.002 literal moved into the shared BiasU buffer; the DEFAULT
    // module state IS 0.002, so consumers that never call nh3d_shadow_set_bias
    // get byte-identical output). Binding 5 (fragment-only uniform).
    "struct BiasU { bias: f32 };\n"
    // Round-134: the MatU material uniform (binding 6) - the SAME 64B buffer
    // object the PBR variant binds (g_3d_matub); sixteen plain f32 fields
    // (the FogP no-padding-trap pattern; the C-side upload order matches
    // exactly). fs_mesh reads ar/ag/ab (the albedo factor), er/eg/eb (the
    // emission triplet) and unlit (the KHR flag, stored as 0.0/1.0 in the
    // former pad4 slot - NO size change anywhere); metallic/roughness/cam*
    // are PBR-variant fields this stage ignores. Round-135: the former pad0
    // slot (@12) is now the albedo ALPHA factor (fs_mesh still IGNORES it -
    // only the transparent variant's fs_mesh_alpha consumes it; the rename
    // is codegen-neutral, probe-measured framediff=0 with a dirty field).
    // Arc C part 11: the former pad1 slot (@24) is now the OCCLUSION STRENGTH
    // factor (fs_mesh/fs_mesh_alpha consume it below; DEFAULT module state
    // 1.0 = the glTF spec default - with the white-default OCC texture the
    // ao term reduces to 1.0 EXACTLY, probe-measured framediff=0). fs_mesh
    // still IGNORES metallic/roughness/cam*/alpha.
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    "@group(0) @binding(5) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(6) var<uniform> matu: MatU;\n"
    // Arc C part 11 (slot textures): bindings 7/8/9 carry the MR/OCC/EMI slot
    // textures (the R136 CPU-arm consumption vocabulary mirrored GPU-side).
    // mr_tex is DECLARED but UNUSED by fs_mesh (the binary stage has no
    // metallic/roughness to feed - the PBR variant consumes it; the entry
    // stays declared for layout symmetry across the shared-layout variants,
    // the R134 binding-1/2-in-PBR precedent - unused entries are legal
    // WebGPU, pre-verified). occ_tex scales the AMBIENT floor only (ao =
    // 1 + (texel.r - 1) * strength, the sw3d lane's op order verbatim - the
    // direct-Lambert term stays unoccluded); emi_tex MULTIPLIES the emission
    // factors (emissiveTexture x emissiveFactor; survives the unlit bypass -
    // emission is not a light). The DEFAULT binding is the module-owned 1x1
    // WHITE texture (all channels 1.0 EXACTLY under UNORM->f32), so every
    // consumption term reduces to its pre-part-11 value IEEE-exactly
    // (x * 1.0; 1 + (1.0 - 1.0) * s = 1.0) - probe-measured framediff=0
    // old-vs-new at default state on real Metal/v29.
    "@group(0) @binding(7) var mr_tex: texture_2d<f32>;\n"
    "@group(0) @binding(8) var occ_tex: texture_2d<f32>;\n"
    "@group(0) @binding(9) var emi_tex: texture_2d<f32>;\n"
    // Arc C part 13 (slot samplers): bindings 11/12/13 carry the MR/OCC/EMI
    // slot SAMPLERS (the R136 CPU-arm sampler vocabulary mirrored GPU-side:
    // per-texture wrap/filter from the stored glTF enums). mr_samp stays
    // DECLARED-UNUSED exactly like mr_tex (layout symmetry across the shared-
    // layout variants); occ_samp/emi_samp feed the consumption terms below.
    // The DEFAULT captures bind h->sampler ITSELF (neutrality by construction -
    // the same handle object the pre-part-13 code sampled through).
    "@group(0) @binding(11) var mr_samp: sampler;\n"
    "@group(0) @binding(12) var occ_samp: sampler;\n"
    "@group(0) @binding(13) var emi_samp: sampler;\n"
    "@vertex fn vs_mesh(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    return o;\n"
    "}\n"
    "@fragment fn fs_mesh(i: VsOut) -> @location(0) vec4f {\n"
    // Round-134 material composition (the sw3d lane's fb_draw_mesh_3d_sw_mat
    // semantics mirrored GPU-side): albedo factor x atlas texel; emission
    // ADDED LAST (never multiplied); unlit bypasses the lighting term AND
    // the shadow modulation (early return BEFORE the shadow sample - the
    // CPU lane's unlit result is albedo-term + emission with nothing else,
    // and KHR_materials_unlit means immunity from scene lighting effects).
    // DEFAULT-STATE DEGENERATION (the neutrality mechanism): white albedo /
    // zero emission / unlit off reduces the body to the pre-round-134
    // computation VALUE-FOR-VALUE (vec3f(1,1,1)*tex == tex IEEE-exactly;
    // c + vec3f(0,0,0) == c IEEE-exactly) - and the standalone probe measured
    // the two stages BYTE-IDENTICAL on real Metal (framediff=0).
    // Arc C part 11 (slot textures, the R136 CPU-arm parity): the EMI texel
    // MULTIPLIES the emission factors (emissiveTexture x emissiveFactor;
    // sampled BEFORE the unlit branch so the multiply SURVIVES unlit - the
    // sw3d lane computes er/eg/eb once and adds them on EVERY path); the OCC
    // texel scales the AMBIENT floor only (ao = 1 + (texel.r - 1) * strength
    // - the sw3d lane's exact op order; the direct-Lambert term stays
    // unoccluded, glTF's occlusion-affects-global-illumination convention);
    // the unlit path keeps NO ambient term to occlude (the early return sits
    // before the ao computation - the sw3d "unlit keeps kk = 1" parity).
    // WHITE-DEFAULT DEGENERACY (the neutrality mechanism, probe-measured
    // framediff=0 old-vs-new): emt.rgb = (1,1,1) -> emv unchanged IEEE-
    // exactly; oct.r = 1 -> ao = 1 + 0*strength = 1 -> ao*ambient = ambient
    // IEEE-exactly. mr_tex is never sampled here (the binary stage has no
    // metallic/roughness - the PBR variant consumes it; the binding stays
    // declared for layout symmetry).
    "    let texc = textureSample(tex, samp, i.uv);\n"
    "    let alb = vec3f(matu.ar, matu.ag, matu.ab) * texc.rgb;\n"
    "    let emt = textureSample(emi_tex, emi_samp, i.uv);\n"  // part 13: EMI slot sampler
    "    let emv = vec3f(matu.er, matu.eg, matu.eb) * emt.rgb;\n"
    "    if (matu.unlit > 0.5) {\n"
    "        return vec4f(alb + emv, 1.0);\n"
    "    }\n"
    "    let oct = textureSample(occ_tex, occ_samp, i.uv);\n"  // part 13: OCC slot sampler
    "    let ao = 1.0 + (oct.r - 1.0) * matu.occ_strength;\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vp.light), 0.0);\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, su, i.lsp.z - biasu.bias);\n"
    "    let c = alb * (ao * vp.ambient + (1.0 - vp.ambient) * lam) * sh + emv;\n"
    "    return vec4f(c, 1.0);\n"
"}\n";

// Round-135: the TRANSPARENT-variant WGSL - the production kMesh3dWgsl body
// with ONE addition: the fs_mesh_alpha fragment entry composes the EFFECTIVE
// COVERAGE (the sw3d lane's ea: clamp(albedo_a x texel_alpha, 0, 1) - glTF's
// baseColorFactor.a x baseColorTexture.a composition, clamped fail-safe) and
// emits it as the output alpha on EVERY return path (unlit AND lit; emission
// does NOT touch coverage - the sw3d parity). The hardware blend state on the
// variant's color target (SrcAlpha / OneMinusSrcAlpha / Add - STRAIGHT alpha,
// the lane's output is NOT premultiplied) then computes the src-over composite
// out = src*a + dst*(1-a) per pixel - the sw3d lane's manual src-over formula
// realized by the fixed-function unit (documented divergence: hardware-fixed-
// function vs the CPU lane's manual composite; the dst ALPHA channel blends
// with the same factors on this lane - the sw3d lane leaves it untouched).
// SEPARATE source string (the kMesh3dPcfWgsl/kMesh3dPbrWgsl isolation
// precedent): the DEFAULT module string is NEVER touched by this lane, so
// opaque consumers are byte-identical by construction. PRE-VERIFIED on macOS
// arm64 / wgpu-native v29 via the standalone real-Metal probe BEFORE wiring
// (the house abort trap): blend-state pipeline on the mesh-lane shape, the
// closed-form src-over oracles (unlit + lit paths), the alpha@12 offset
// end-to-end, the depth convention (write OFF + test retained + stacking),
// and the old-vs-new framediff=0 rename neutrality - probe record:
// scripts/host-depth-check.sh header (section MB).
static const char kMesh3dAlphaWgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    // Round-135: the MatU material uniform with the alpha field CONSUMED (the
    // former pad0 slot @12 - the same 64B layout, no size change anywhere).
    // Arc C part 11: the former pad1 slot (@24) is now occ_strength (consumed
    // by fs_mesh_alpha below; DEFAULT 1.0 = inert with the white-default OCC
    // texture - the main module's rename mirrored here so ONE MatU vocabulary
    // spans every stage that declares it, the R135 all-five-modules precedent).
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    "@group(0) @binding(5) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(6) var<uniform> matu: MatU;\n"
    // Arc C part 11: the slot-texture bindings (7/8/9) - INHERITED by this
    // variant automatically through the SHARED main bind-group layout (the
    // R135 binding-6 inheritance precedent: g_3d_pipe_alpha wraps
    // g_3d_main_blay, so the extended entries ride along with zero new
    // capture sites; probe-verified on real Metal/v29 - the alpha pipeline
    // consumes occ_tex over the inherited layout with exact src-over oracles).
    // mr_tex stays declared-unused (the Lambert-family stage has no
    // metallic/roughness to feed).
    "@group(0) @binding(7) var mr_tex: texture_2d<f32>;\n"
    "@group(0) @binding(8) var occ_tex: texture_2d<f32>;\n"
    "@group(0) @binding(9) var emi_tex: texture_2d<f32>;\n"
    // Arc C part 13: the slot SAMPLERS (the main module's declarations
    // mirrored verbatim - this variant inherits the extended main layout, so
    // the entries ride along with zero new capture sites).
    "@group(0) @binding(11) var mr_samp: sampler;\n"
    "@group(0) @binding(12) var occ_samp: sampler;\n"
    "@group(0) @binding(13) var emi_samp: sampler;\n"
    "@vertex fn vs_mesh(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    return o;\n"
    "}\n"
    // fs_mesh_alpha: the fs_mesh body VERBATIM plus the coverage composition
    // (ea computed BEFORE the unlit branch so BOTH paths emit it; the lit
    // path's lighting/shadow terms are UNCHANGED - coverage rides the output
    // alpha, never the color terms). Arc C part 11: the slot-texture
    // consumption mirrors the extended fs_mesh body VERBATIM (EMI multiply
    // before the unlit branch - survives unlit; OCC ambient-floor scaling
    // after it - the unlit path keeps no ambient term to occlude; the white-
    // default degeneracy is IEEE-exact exactly as in fs_mesh).
    "@fragment fn fs_mesh_alpha(i: VsOut) -> @location(0) vec4f {\n"
    "    let texc = textureSample(tex, samp, i.uv);\n"
    "    let alb = vec3f(matu.ar, matu.ag, matu.ab) * texc.rgb;\n"
    "    let emt = textureSample(emi_tex, emi_samp, i.uv);\n"  // part 13: EMI slot sampler
    "    let emv = vec3f(matu.er, matu.eg, matu.eb) * emt.rgb;\n"
    "    let ea = clamp(matu.alpha * texc.a, 0.0, 1.0);\n"
    "    if (matu.unlit > 0.5) {\n"
    "        return vec4f(alb + emv, ea);\n"
    "    }\n"
    "    let oct = textureSample(occ_tex, occ_samp, i.uv);\n"  // part 13: OCC slot sampler
    "    let ao = 1.0 + (oct.r - 1.0) * matu.occ_strength;\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vp.light), 0.0);\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, su, i.lsp.z - biasu.bias);\n"
    "    let c = alb * (ao * vp.ambient + (1.0 - vp.ambient) * lam) * sh + emv;\n"
    "    return vec4f(c, ea);\n"
    "}\n";

#define MESH3D_MAX_VERTS 256
#define MESH3D_MAX_IDX 256

static int g_3d_ready = 0;
static WGPUBuffer g_3d_vbuf = NULL;
static WGPUBuffer g_3d_ibuf = NULL;
static WGPUBuffer g_3d_ubuf = NULL;
static WGPUBindGroup g_3d_bg = NULL;
static WGPURenderPipeline g_3d_pipe = NULL;
static WGPUTexture g_3d_depth = NULL;
static WGPUTextureView g_3d_dview = NULL;

// ---- U2 depth-readback sign-off (round 99) module state -------------------
// All lazily created by nh3d_dreadback_ensure on the first nh3d_depth_readback
// call: the existing init path (nh3d_ensure) gains no new failure modes beyond
// the sanctioned COPY_SRC usage bit on the depth texture itself (a device
// rejecting the combined usage fails ensure closed, exactly like any other
// creation error), so a device that rejects the staging buffer fails ONLY the
// readback entry (rc 0, fail closed) and never the pre-existing lanes.
static int g_3d_dr_ready = 0;
static WGPUBuffer g_3d_drb = NULL;   // MAP_READ|COPY_DST staging buffer
static uint32_t g_3d_dr_bpr = 0;     // bytesPerRow used at creation time
static uint64_t g_3d_dr_size = 0;    // staging buffer size in bytes

// WebGPU spec COPY_BYTES_PER_ROW_ALIGNMENT (the default limit value). The
// vendored wgpu-native v29 header does not expose copyBytesPerRowAlignment as
// a queryable WGPULimits field, so the spec constant is used directly: it is
// the minimum alignment any conformant backend enforces (Metal's actual
// requirement is lower), making every bytesPerRow we compute safe everywhere.
#define NH3D_COPY_BYTES_PER_ROW_ALIGN 256u

// ---- U2 sampleable-depth sign-off (round 98) module state -----------------
// All lazily created by nh3d_dsample_ensure on the first nh3d_depth_sample
// call: the existing init path (nh3d_ensure) gains no new failure modes, so
// a device that rejects the sampling resources fails ONLY the sample entry
// (rc 1, fail closed) and never the pre-existing depth-stencil lane.
static int g_3d_ds_ready = 0;
static WGPURenderPipeline g_3d_dspipe = NULL;
static WGPUBindGroup g_3d_dsbg = NULL;
static WGPUSampler g_3d_dsamp = NULL;
static WGPUBuffer g_3d_dsvb = NULL;

// ---- U2 GPU shadow map (round 100) module state ----------------------------
// Created by nh3d_shadow_ensure_core on the first caps probe / shadow render /
// main-pipeline init. ROUND 100 PHASE C COUPLING: nh3d_ensure calls the core
// on its critical path (the main mesh pipeline's fragment stage samples the
// shadow target), so a device rejecting these resources fails core init
// closed for the whole 3D lane - the same failure class as any other creation
// error; the shadow texture carries the SAME format+usage triple as the scene
// depth texture, so devices accepting the pre-round-100 lane accept this one.
// g_3d_sh_failed remembers a creation failure so repeated probes never
// retry-spam wgpuDeviceCreate* calls.
static int g_3d_sh_ready = 0;
static int g_3d_sh_failed = 0;
static WGPUTexture g_3d_shtex = NULL;      // res x res Depth32Float light-POV target
static WGPUTextureView g_3d_shview = NULL;
static WGPURenderPipeline g_3d_shpipe = NULL; // depth-only (fragment-less) pipeline
static WGPUBuffer g_3d_shub = NULL;        // 64B uniform: mat4x4f light view-proj
static WGPUBindGroup g_3d_shbg = NULL;
// Post-round-104 resolution knob: the CURRENT square shadow-map extent in
// texels per side. INITIALIZES to NH3D_SHADOW_RES - consumers that never call
// nh3d_shadow_set_resolution are byte-identical. Every consumer of the extent
// reads THIS state (texture creation, staging sizing, readback geometry, PCFP
// texel upload) - one source of truth. nh3d_shadow_set_resolution is the only
// writer; it resets every dependent lane (see its lifecycle documentation).
static uint32_t g_3d_sh_res = NH3D_SHADOW_RES;
// Post-round-104: the four bind group layouts whose bind groups CAPTURE
// g_3d_shview (main pipeline / binary viz / PCF main / viz-PCF). Each lane's
// ensure stores its layout here at creation (additive one-liner); the resize
// path rebuilds the capturing bind groups from these stored layouts so no
// stale view handle can survive into a draw. The layouts themselves are
// resolution-INDEPENDENT (they describe binding types, not extents), so they
// survive a resize untouched.
static WGPUBindGroupLayout g_3d_main_blay = NULL;
static WGPUBindGroupLayout g_3d_sv_blay = NULL;
static WGPUBindGroupLayout g_3d_pcf_blay = NULL;
static WGPUBindGroupLayout g_3d_svp_blay = NULL;

// Shadow-readback staging (round 100): mirrors the R99 readback state shape,
// sized from the SHADOW texture's own dimensions (never the host's).
static int g_3d_shr_ready = 0;
static WGPUBuffer g_3d_shrb = NULL;   // MAP_READ|COPY_DST staging buffer
static uint32_t g_3d_shr_bpr = 0;     // bytesPerRow used at creation time
static uint64_t g_3d_shr_size = 0;    // staging buffer size in bytes

// ---- Multi-light shadow slots (post-round-108 follow-up) ---------------------
// Slot 1's DEDICATED resource set (the R98/R103 isolation precedent: created
// LAZILY by nh3d_shadow_ensure_slot1 on first indexed use, failing closed
// WITHIN the indexed entry; consumers that never touch slot 1 pay zero memory
// and zero risk). The shadow-render PIPELINE (g_3d_shpipe), the Less comparison
// sampler (g_3d_svsamp) and the render bind-group layout (g_3d_sh_rlay, stored
// by nh3d_shadow_ensure_core since round 108) are SHARED - slot 1 adds no new
// resource/usage/pipeline SHAPE (the cap-bit decision documented in the header).
// g_3d_sh1_failed / g_3d_sh1_cfg_failed mirror the slot-0 sticky flags.
static int g_3d_sh1_ready = 0;
static int g_3d_sh1_failed = 0;
static int g_3d_sh1_cfg_failed = 0;
static WGPUTexture g_3d_shtex1 = NULL;     // res x res Depth32Float light-POV target (slot 1)
static WGPUTextureView g_3d_shview1 = NULL;
static WGPUBuffer g_3d_shub1 = NULL;       // 64B uniform: mat4x4f light view-proj (DEDICATED)
static WGPUBindGroup g_3d_shbg1 = NULL;    // slot-1 shadow-render bind group
// Slot-1 readback staging (DEDICATED buffer - the R103 cross-lane-reuse lesson).
static int g_3d_shr1_ready = 0;
static WGPUBuffer g_3d_shrb1 = NULL;
static uint32_t g_3d_shr1_bpr = 0;
static uint64_t g_3d_shr1_size = 0;
// Slot-1 draw-path bind groups (LAZY per pipeline variant, created on first
// indexed use via the resize rebind helpers with the slot-1 view passed
// explicitly; NULL = not live -> the resize path skips them). They JOIN the
// round-105 resize rebuild list (the exhaustive capture-site audit lives in
// nh3d_shadow_set_resolution's step-2 comment).
static WGPUBindGroup g_3d_bg1 = NULL;      // main binary variant, captures g_3d_shview1
static WGPUBindGroup g_3d_svbg1 = NULL;    // binary viz, captures g_3d_shview1
static WGPUBindGroup g_3d_pcfbg1 = NULL;   // PCF main variant, captures g_3d_shview1
static WGPUBindGroup g_3d_svpbg1 = NULL;   // viz-PCF, captures g_3d_shview1
static WGPUBindGroup g_3d_pbgb1 = NULL;    // PBR main variant, captures g_3d_shview1
// The shadow-render bind-group layout (stored by nh3d_shadow_ensure_core so
// slot 1's ensure can build its render bind group with the SAME layout).
static WGPUBindGroupLayout g_3d_sh_rlay = NULL;

// ---- GPU-lane cascaded shadow maps (post-round-109 follow-up) -----------------
// See render3d_common.h's cascade section for the full sign-off contract (range
// count, split formula, blend rule, routing metric, bias interaction, knob
// semantics, slot applicability, precedence, cap-bit decision, resize
// extension). The knob state INITIALIZES to OFF + NH3D_CASCADE_BLEND_DEF, so
// consumers that never call nh3d_shadow_set_cascade run the byte-identical
// pre-change pipeline selection. The per-slot cascade resources are LAZY and
// ISOLATED (the R98/R103/R108 precedent): created on first indexed use, failing
// closed WITHIN that entry; consumers that never enable cascades pay zero
// memory and zero risk (the cascade draw pipeline's shader module is NEVER
// compiled unless the knob is first enabled - the round-103 variant-isolation
// precedent). Single-threaded-main assumption matches the module.
static int g_3d_shl_casc_on[NH3D_MAX_SHADOW_LIGHTS] = { 0, 0 };
static float g_3d_shl_casc_blend[NH3D_MAX_SHADOW_LIGHTS] = { NH3D_CASCADE_BLEND_DEF, NH3D_CASCADE_BLEND_DEF };
// Per-slot cascade resource sets (atomic all-or-nothing ensure; the sticky
// failure flags mirror the slot-0/slot-1 core flags). Each set: TWO Depth32Float
// textures + views at the CURRENT shared resolution (same format+usage triple -
// the cap-bit decision), creation-time all-lit clears, DEDICATED 64B lvp
// uniforms + render bind groups on the SHARED fragment-less pipeline layout
// (the R103 cross-lane-reuse lesson: nothing shared but the verified-shape
// pipeline/sampler/layout).
static int g_3d_casc_ready[NH3D_MAX_SHADOW_LIGHTS] = { 0, 0 };
static int g_3d_casc_failed[NH3D_MAX_SHADOW_LIGHTS] = { 0, 0 };
static WGPUTexture g_3d_shtexc[NH3D_MAX_SHADOW_LIGHTS][NH3D_CASCADE_RANGES];
static WGPUTextureView g_3d_shviewc[NH3D_MAX_SHADOW_LIGHTS][NH3D_CASCADE_RANGES];
static WGPUBuffer g_3d_shubc[NH3D_MAX_SHADOW_LIGHTS][NH3D_CASCADE_RANGES];
static WGPUBindGroup g_3d_shbgc[NH3D_MAX_SHADOW_LIGHTS][NH3D_CASCADE_RANGES];
// Per-slot cascade readback staging (DEDICATED per slot, reused SEQUENTIALLY
// across ranges - safe because the readback is synchronous within its call;
// sized from the SHARED resolution, reset by the resize path).
static int g_3d_shrc_ready[NH3D_MAX_SHADOW_LIGHTS] = { 0, 0 };
static WGPUBuffer g_3d_shrcb[NH3D_MAX_SHADOW_LIGHTS] = { NULL, NULL };
static uint32_t g_3d_shrc_bpr[NH3D_MAX_SHADOW_LIGHTS] = { 0, 0 };
static uint64_t g_3d_shrc_size[NH3D_MAX_SHADOW_LIGHTS] = { 0, 0 };
// The cascade DRAW pipeline variant (lazy, global - ONE pipeline serves both
// slots; the per-slot bind groups capture each slot's two cascade views).
// g_3d_cbgb captures slot 0's views (created by nh3d_casc_ensure); g_3d_cbgb1
// is slot 1's dedicated group (created lazily on first slot-1 cascade draw via
// nh3d_rebind_casc with the slot-1 views passed explicitly - the R105
// stale-handle discipline). Both JOIN the resize rebuild list (sites 11/12 of
// the twelve-site audit in nh3d_shadow_set_resolution's step-2 comment). The
// ready flag is SCALAR (one pipeline for both slots) - named distinctly from
// the per-slot g_3d_casc_ready[] resource arrays above (the pcf/pbr precedent's
// naming shape).
static int g_3d_cascpipe_ready = 0;
static WGPURenderPipeline g_3d_pipe_casc = NULL;
static WGPUBindGroupLayout g_3d_casc_blay = NULL;
static WGPUBuffer g_3d_cascub = NULL;             // 16B uniform {near, far, mid, band} (CascU)
static WGPUBindGroup g_3d_cbgb = NULL;
static WGPUBindGroup g_3d_cbgb1 = NULL;

// Shadow-viz state (round 100 Phase B): comparison sampler + full-screen-
// quad-style probe pass mirroring nh3d_dsample_ensure's lazy pattern. The
// quad buffer is max-sized once (NH3D_MAX_SHADOW_PROBES probes * 6 verts *
// 5 floats) and rewritten per call via queue-ordered writes - safe under the
// module's single-threaded-main assumption.
static int g_3d_sv_ready = 0;
static WGPURenderPipeline g_3d_svpipe = NULL;
static WGPUBindGroup g_3d_svbg = NULL;
static WGPUSampler g_3d_svsamp = NULL;  // comparison sampler (Less)
static WGPUBuffer g_3d_svqb = NULL;

// ---- U2 PCF soft shadows (round 103) module state ---------------------------
// See render3d_common.h's PCF section for the full sign-off contract (model,
// bias interaction, radius domain, cap-bit decision, delivery design). The
// knob state INITIALIZES to OFF + the default radius, so consumers that never
// call nh3d_shadow_set_pcf run the byte-identical round-100/101/102 binary
// pipeline. The main-pipeline PCF variant and the viz-PCF pass create their
// resources LAZILY (nh3d_pcf_ensure / nh3d_svizp_ensure, defined in the
// round-103 section at the file's end) and fail closed within their own
// entry - the default init path gains zero new failure modes. Single-threaded-
// main assumption matches the module.
static int g_3d_pcf_on = 0;                      // knob state (default OFF = binary)
static float g_3d_pcf_r = NH3D_PCF_RADIUS_DEF;   // effective radius (rounded integer, [0,2])
// Round-104 state knobs (post-round-103 gap-analysis item #2): the comparison
// bias and the light eye distance. BOTH initialize to the round-100 constants
// (0.002 / 24) - consumers that never call nh3d_shadow_set_bias /
// nh3d_shadow_set_eye_dist are byte-identical (the check script's standing
// baseline witnesses assume exactly those values). The bias rides a DEDICATED
// 8-byte BiasU uniform buffer shared by all four shadow-consuming pipelines
// (created lazily by nh3d_biasub_ensure inside each lane's ensure - a buffer
// bound in multiple bind groups is legal WebGPU; every lane creates-or-fails
// closed before referencing it, so the round-103 cross-lane NULL-buffer trap
// class cannot reach it); the eye distance only feeds nh3d_shadow_viewproj.
// ROUND 108 (multi-light slots): both become PER-SLOT arrays (slot 0 = the
// former singleton; every upload site reads the NAMED slot's value - the
// default [0] entries keep existing consumers byte-identical).
static float g_3d_shl_bias[NH3D_MAX_SHADOW_LIGHTS] = { NH3D_SHADOW_BIAS_DEF, NH3D_SHADOW_BIAS_DEF };
static float g_3d_shl_eye[NH3D_MAX_SHADOW_LIGHTS] = { NH3D_SHADOW_EYE_DIST, NH3D_SHADOW_EYE_DIST };
static WGPUBuffer g_3d_biasub = NULL;             // 8B uniform {bias f32, pad f32} (BiasU)
// Main-pipeline PCF variant (lazy; the DEFAULT pipeline g_3d_pipe is untouched):
static int g_3d_pcf_ready = 0;
static WGPURenderPipeline g_3d_pipe_pcf = NULL;
static WGPUBindGroup g_3d_pcfbg = NULL;
static WGPUBuffer g_3d_pcfub = NULL;             // 8B uniform {radius, texel} (PCFP)
// Viz-PCF pass (lazy; DEDICATED quad buffer - the pre-verification probe
// caught that reusing the round-100 viz quad buffer g_3d_svqb would write a
// NULL buffer whenever the binary viz pass had not run first; a dedicated
// buffer keeps this lane fully isolated, the house preference):
static int g_3d_svp_ready = 0;
static WGPURenderPipeline g_3d_svp_pipe = NULL;
static WGPUBindGroup g_3d_svp_bg = NULL;
static WGPUBuffer g_3d_svp_ub = NULL;            // 8B uniform {radius, texel} (PCFP)
static WGPUBuffer g_3d_svpqb = NULL;             // max-sized probe quad buffer

// ---- U2 GPU-lane PBR (round 107) module state -------------------------------
// See render3d_common.h's PBR section for the full sign-off contract (formula
// mapping, view-direction derivation, degenerate table, cap-bit decision,
// delivery design). The knob state INITIALIZES to OFF + the documented default
// material (white fully-rough dielectric), so consumers that never call
// nh3d_set_material / nh3d_set_material_pbr run the byte-identical round-100..
// 104 Lambert+shadow pipeline. The PBR pipeline variant creates its resources
// LAZILY (nh3d_pbr_ensure, defined in the round-107 section at the file's end)
// and fails closed within the draw - the default init path gains zero new
// failure modes. Single-threaded-main assumption matches the module.
static int g_3d_mat_on = 0;                                    // PBR knob (default OFF = Lambert)
static float g_3d_mat_alb[3] = { NH3D_MAT_ALB_DEF_R, NH3D_MAT_ALB_DEF_G, NH3D_MAT_ALB_DEF_B };
static float g_3d_mat_m = NH3D_MAT_METALLIC_DEF;               // metallic (shader-clamped [0,1])
static float g_3d_mat_r = NH3D_MAT_ROUGHNESS_DEF;              // roughness (shader-clamped [0,1])
// R112: the emission triplet (mat_shade_pbr:199's parity term). DEFAULTS ZERO -
// the additive term x 0 is byte-inert until a consumer calls
// nh3d_set_material_emission (the neutrality level-(b) proof lives in section T
// of scripts/host-depth-check.sh). PASS-THROUGH domain like albedo (the CPU
// kernel adds the raw f32 fields verbatim - no clamp exists to mirror); the
// setter refuses non-finite values first (the nh3d_set_material convention).
static float g_3d_mat_em[3] = { 0.0f, 0.0f, 0.0f };
// Round-134: the KHR_materials_unlit flag state. DEFAULT OFF (0) - byte-inert
// until a consumer calls nh3d_set_material_unlit (the neutrality mechanism:
// the default-state degeneration is MEASURED byte-identical, not argued).
// Consumed by BOTH main-pipeline fragment stages now: fs_mesh (the default
// Lambert stage, binding 6) bypasses the lighting term AND the shadow
// modulation when ON; fs_mesh_pbr (the opt-in PBR variant) returns base +
// emission directly (the sw3d lane's fb_draw_mesh_3d_sw_pbr_mat unlit
// semantics mirrored). Stored as int; uploaded to MatU.unlit as 0.0/1.0 f32.
static int g_3d_mat_unlit = 0;
// Round-135: the albedo ALPHA factor state (glTF baseColorFactor[3]; the
// sw3d lane's Sw3DMat.albedo_a counterpart). DEFAULT 1.0 - byte-inert until
// a consumer calls nh3d_set_material_alpha (the neutrality mechanism). TWO
// consumption roles: (1) the SELECTION rule - a draw whose material alpha is
// BELOW 1.0 (and whose precedence chain lands on the binary default stage)
// routes through the lazily created TRANSPARENT pipeline variant below;
// alpha >= 1.0 keeps the opaque path byte-identical (the sw3d lane's
// "a >= 1 takes the opaque path" parity). (2) the COVERAGE term - the
// transparent variant's fragment stage composes the effective coverage
// clamp(albedo_a x texel_alpha, 0, 1) (the sw3d lane's ea composition) and
// emits it as the output alpha for the hardware src-over blend. Stored as
// f32; uploaded to MatU.alpha (the former pad0 slot @12 - NO size change).
static float g_3d_mat_alpha = 1.0f;
// Arc C part 11 (slot textures - the R136 CPU-arm consumption vocabulary
// mirrored GPU-side): the OCCLUSION STRENGTH factor state (glTF
// occlusionTexture.strength; uploaded to MatU.occ_strength - the former pad1
// slot @24, NO size change). DEFAULT 1.0 = the glTF spec default AND the
// byte-neutral value with the white-default OCC texture (ao = 1 + (1-1)*s = 1
// IEEE-exactly for ANY s). DOMAIN (mirrors the sw3d lane's contract EXACTLY):
// ANY FINITE value accepted - PASS-THROUGH with NO clamp (the sw3d lane applies
// strength verbatim in ao = 1 + (texel.r/255 - 1) * strength; out-of-domain
// values extrapolate identically on both lanes). NON-FINITE refuses closed
// (isfinite catches NaN/inf - the house setter convention).
static float g_3d_mat_occ_strength = 1.0f;
// Arc C part 12 (GPU tangent consumption): the NRM SCALE factor state (glTF
// normalTexture.scale; uploaded to MatU.pad2 - the former pad slot @28, NO
// size change). DEFAULT 1.0 = the glTF spec default AND the byte-neutral value
// (the sw3d lane's Sw3DMat.nrm_scale counterpart; R137 wired it from the NRM
// slot record). DOMAIN (mirrors the sw3d lane's contract EXACTLY): ANY FINITE
// value accepted - PASS-THROUGH with NO clamp (the sw3d lane scales the X/Y
// decode components verbatim: t = ((2r-1)*sc, (2g-1)*sc, 2b-1); out-of-domain
// values extrapolate identically on both lanes). NON-FINITE refuses closed
// (isfinite catches NaN/inf - the house setter convention). Consumed ONLY by
// fs_mesh_pbr_tbn (the tan-NRM variant); every other stage declares pad2 and
// never reads it (grep-verified), so the upload-site value change (0.0 -> 1.0
// default) is pixel-neutral for all pre-existing consumers.
static float g_3d_mat_nrm_scale = 1.0f;
// Arc C part 11: the SLOT-TEXTURE handles (MR/OCC/EMI). Each kind carries a
// user-set RGBA8Unorm texture + view (NULL until set) and falls back to the
// module-owned 1x1 WHITE default (g_3d_slot_white_view - created EAGERLY by
// nh3d_ensure because the bind-group entries at bindings 7/8/9 cannot be
// optional, the round-134 matub precedent). The *_view globals are ALWAYS
// non-NULL after ensure succeeds (white or user); the rebind helpers read them
// LIVE (the resolution-stable recapture pattern - slot views are never touched
// by the shadow-resolution path, so the resize rebuild list gains NO new
// capture sites). The NRM kind (part 12) carries its own handle below - the
// deferral lifted now that the tangent plumbing landed (the setter accepts
// kind 1; the tan draw entry's routing rule reads the handle). Single-threaded-
// main assumption matches the lane.
static WGPUTexture g_3d_slot_white_tex = NULL;   // 1x1 white default (never released)
static WGPUTextureView g_3d_slot_white_view = NULL;
static WGPUTexture g_3d_slot_mr_tex = NULL;      // user-set per kind (NULL = white default active)
static WGPUTextureView g_3d_slot_mr_view = NULL;
static WGPUTexture g_3d_slot_occ_tex = NULL;
static WGPUTextureView g_3d_slot_occ_view = NULL;
static WGPUTexture g_3d_slot_emi_tex = NULL;
static WGPUTextureView g_3d_slot_emi_view = NULL;
// Arc C part 12: the NRM slot handle (kind 1 - the deferral LIFTED now that
// the tangent plumbing landed). Same lifecycle shape as MR/OCC/EMI: NULL
// until a setter replaces it; the WHITE default view serves as the "absent"
// sentinel for the tan draw entry's routing rule (NRM consumption active iff
// the view differs from the white default - a user-set texture ALWAYS carries
// a distinct handle). The view is resolution-STABLE like the other kinds (the
// resize rebuild list gains no new SLOT capture site; the tan-NRM variant's
// group joins the list for its g_3d_shview capture only - site 14).
static WGPUTexture g_3d_slot_nrm_tex = NULL;
static WGPUTextureView g_3d_slot_nrm_view = NULL;
// Arc C part 13: the GPU SAMPLER APPLICATION handles (the import arc's top
// remaining item - "GPU sampler application (host follow-up)": the R136 CPU
// arm landed the sampler ENUM consumption vocabulary in sw3d and this arc
// mirrors it GPU-side). One ATLAS override (NULL = the host's shared sampler
// h->sampler - byte-identical by construction, the SAME handle object, not
// merely an equivalent descriptor) plus one override per slot KIND (NULL =
// h->sampler). The rebind helpers and every ensure-time bind-group site read
// these LIVE through nh3d_eff_samp / nh3d_eff_slot_samp - the resolution-
// STABLE recapture pattern the slot views established (samplers are never
// touched by the shadow-resolution path, so the resize rebuild list gains NO
// new capture sites; the P0 rebind probe verified swap+rebuild lands).
// Single-threaded-main assumption matches the lane.
static WGPUSampler g_3d_samp_ovr = NULL;       // atlas sampler override (NULL = h->sampler)
static WGPUSampler g_3d_slot_mr_samp = NULL;   // per-kind slot sampler overrides
static WGPUSampler g_3d_slot_occ_samp = NULL;
static WGPUSampler g_3d_slot_emi_samp = NULL;
static WGPUSampler g_3d_slot_nrm_samp = NULL;
// Arc C part 14: the per-slot-kind UV1 ROUTING flags (the GPU mirror of the
// R139 CPU arm's Sw3DMat occ_uv1/mr_uv1/emi_uv1 routing flags - a slot whose
// glTF record carries texCoord == 1 samples uv1 instead of uv0). MODULE STATE
// uploaded PER-DRAW into the multi-UV variant's UvcU uniform (binding 15):
// the flags are buffer CONTENTS, not captured handles, so the setter needs NO
// bind-group rebuild (the sampler-setter rebuild family does not join them).
// DEFAULT all-zero = no slot routes to uv1 = every draw takes the split-when-
// inert path (plumbing-inert by construction). NRM (kind 1) carried NO flag
// through part 14 (the setter REFUSED kind 1 - the composed tan+uv1 variant
// deferral); Arc C part 15 LIFTS the refusal now that the composed variant
// exists (g_3d_slot_uv1_nrm below - the kind-1 re-entry path the deferral
// pinned). Single-threaded-main assumption matches the lane.
static int g_3d_slot_uv1_mr = 0;
static int g_3d_slot_uv1_occ = 0;
static int g_3d_slot_uv1_emi = 0;
// Arc C part 15: the NRM (kind 1) uv1 routing flag - uploaded PER-DRAW into
// the COMPOSED variant's UvcU uniform (its pad slot @12 renamed nrm_uv1; the
// SAME 16B layout, the C-side upload order unchanged). Consumed ONLY by the
// composed tan+uv1 variant's fs_mesh_pbr_tbn_uv1 (the TBN block's NRM sample
// coordinate); the multi-UV variant's stage declares the pad slot and never
// reads it (the binding-symmetry precedent), so a kind-1 flag can never leak
// into a non-composed draw.
static int g_3d_slot_uv1_nrm = 0;
// Arc C part 16: the BASE-COLOR texCoord routing flag (the glTF
// baseColorTexture.texCoord == 1 mirror - the R140 CPU arm's Sw3DMat
// .base_tex_uv1 semantics realized GPU-side). INDEPENDENT of the four slot
// flags above: glTF's baseColorTexture.texCoord is its OWN field (it may
// differ from occlusionTexture.texCoord etc.), so the signal rides the UvcU
// uniform's FIFTH field (@16, base_uv1 - the struct grows 16B -> 20B, the
// part-16 P0 probe verified the shape on real Metal/v29) rather than reusing
// any slot flag. Consumed ONLY by the two stride-60 variants (fs_mesh_pbr_uv1
// / fs_mesh_pbr_tbn_uv1 - the ONLY stages carrying both a uv1 interpolant and
// the binding-15 UvcU): when set AND the per-draw mesh gate passes, the base
// lane samples the atlas through uv1 (the gated var-btex shape - white literal
// default, IEEE-exact degeneracy at flag 0, probe-measured framediff=0); when
// set but the gate FAILS, the draw proceeds with the field inert (0.0 = no
// sampling = the white implicit texel x albedo factor - the R140 CPU arm's
// INERT-to-factors-only outcome, NEVER a uv0 landing). DEFAULT 0 = byte-neutral
// (the pre-part-16 W3 behavior: the uv1 variants read the albedo from MatU
// factors only). Single-threaded-main assumption matches the lane.
static int g_3d_base_tex_uv1 = 0;
// Arc C deepening part 22 (W3 closure - texCoord-0 base sampling on the uv1
// variants): the THIRD-STATE signal distinguishing「a base texture EXISTS but
// rides texCoord-0」from「NO base texture at all」. The R142-R147 gated
// var-btex shape leaves btex WHITE at base_uv1=0, which mirrors the CPU arm's
// gate-failure INERT outcome BUT DIVERGES from the CPU arm's use_tex &&
// !base_tex_uv1 path (sw3d.blood :1119-1121 / :1499-1501: bu/bv = if
// base_tex_uv1 { su1/sv1 } else { su/sv }; condition use_tex &&
// (!base_tex_uv1 || uv1_tri_ok)) - a uv1 variant entered via a SLOT route
// (occ/mr/emi/nrm tex_coord==1) while the BASE texture is texCoord-0 samples
// base color WHITE on GPU but at UV0 on CPU. This flag closes that gap: when
// set, the uv1 variants' gated sample gains an `else if (uvc.base_tex0 > 0.5)`
// arm sampling the atlas through uv0 (matching the CPU arm), while the genuine
// no-base-texture case (this flag AND base_uv1 both 0) keeps the WHITE
// literal. It rides the UvcU struct's FOURTH field (@12 - the pad slot RENAMED
// base_tex0 in the seven variants whose stage never reads it; the composed
// tan+uv1 variant's pad slot carries nrm_uv1 and is handled by its own
// dedicated-buffer extension). INDEPENDENT module state like base_tex_uv1:
// the caller (import bridge / demo) sets them CONSISTENTLY (a material's base
// texture is EITHER texCoord-0 OR texCoord-1 OR absent; the WGSL precedence
// checks base_uv1 FIRST, so an inconsistent both-set state degrades to the
// uv1 routing - documented, not refused). Consumed ONLY as per-draw UvcU
// upload CONTENTS (no bind-group rebuild). DEFAULT 0 = byte-neutral (the
// pre-part-22 behavior: base_uv1=0 stays WHITE). Single-threaded-main
// assumption matches the lane.
static int g_3d_base_tex0 = 0;

// ---- Arc C part 13: the glTF enum -> WGPU descriptor mapping ----------------
// The P0 probe verdicts (macOS arm64 / vendored wgpu-native v29 / real Metal,
// throwaway probe record): (a) every combination below creates cleanly (140
// combos, zero failures, zero uncaptured errors); (b) the WebGPU C API carries
// NO combined mipmap filter enums - WGPUFilterMode is Nearest|Linear only and
// the between-level selection rides the SEPARATE mipmapFilter field - so the
// glTF minFilter set maps to (minFilter, mipmapFilter) PAIRS: 9984
// NEAREST_MIPMAP_NEAREST -> (Nearest, Nearest), 9986 LINEAR_MIPMAP_NEAREST ->
// (Linear, Nearest), 9987 LINEAR_MIPMAP_LINEAR -> (Linear, Linear); the CPU
// arm's sw_mip_degrade map (9984->9728, 9986/9987->9985) is the WITHIN-LEVEL
// component of exactly this pair, so the GPU mapping MIRRORS the degradation
// map rather than diverging from it; (c) mipmapFilter is INERT on a
// single-level texture (the mip-inert probe: (Linear, Linear) vs (Linear,
// Nearest) and (Nearest, Linear) vs (Nearest, Nearest) rendered BYTE-
// IDENTICAL on a 64x64 single-level texture minified to LOD ~3.5 into an 8x8
// target, zero uncaptured errors) - png_decode uploads no mip chain, so the
// MIPMAP variants resolve to their base filter's behavior EXACTLY as the CPU
// lane's degradation predicts, with NO validation-error class; (d) UNKNOWN
// enums fail safe to the CPU arm's conventions (wrap -> ClampToEdge mirroring
// sw_wrap_c's unknown branch; filters -> Nearest mirroring the AND-rule's
// fail-safe-to-sharp outcome) - the importer validates the exact sets at parse
// (gt_wrapf/gt_minf/gt_magf), so hand-built records are the only source.
// DOCUMENTED DIVERGENCES (hardware-native semantics, the task brief's
// anticipation): the GPU switches mag/min filtering by LOD where the CPU
// AND-rule requires BOTH knobs to agree on LINEAR; the hardware wraps/filters
// natively where the CPU lane folds coordinates in software. The LINEAR blend
// weights additionally carry the backend's half-texel convention (the P0 conv/
// nmap probes measured wgpu-native v29/Metal blending as if sampling at
// (texel_coord - 0.5) per axis while NEAREST selection follows floor(uv*size)
// - oracle placement stays convention-robust exactly like the engine's
// standing witnesses: probes sit deep inside solid texel regions).
static WGPUAddressMode nh3d_gltf_wrap_to_addr(int e) {
    if (e == 10497) return WGPUAddressMode_Repeat;        // glTF REPEAT
    if (e == 33648) return WGPUAddressMode_MirrorRepeat;  // glTF MIRRORED_REPEAT
    return WGPUAddressMode_ClampToEdge;                   // 33071 + unknown fail-safe
}
static WGPUFilterMode nh3d_gltf_mag_to_filter(int e) {
    return e == 9985 ? WGPUFilterMode_Linear : WGPUFilterMode_Nearest; // unknown -> Nearest
}
static WGPUFilterMode nh3d_gltf_min_to_filter(int e) {
    // Within-level component: 9985/9986/9987 -> Linear; 9728 (+ 9984's within-
    // level component) and unknown -> Nearest (the sw_mip_degrade mirror).
    if (e == 9985 || e == 9986 || e == 9987) return WGPUFilterMode_Linear;
    return WGPUFilterMode_Nearest;
}
static WGPUMipmapFilterMode nh3d_gltf_min_to_mipmap(int e) {
    // Between-level component: only 9987 blends between levels; inert on the
    // single-level textures this lane uploads (probe-measured).
    return e == 9987 ? WGPUMipmapFilterMode_Linear : WGPUMipmapFilterMode_Nearest;
}
/// Build one sampler from the raw glTF enums (plain creation-error class:
/// NULL fails closed; the sampler objects themselves carry NO counter-gate -
/// the existing g_3d_dsamp/g_3d_svsamp/g_3d_pfsamp precedent; the BIND-GROUP
/// rebuild windows that consume the result stay counter-gated, the R117
/// contract). The INIT-macro form is load-bearing (the R137 defect lesson:
/// lodMinClamp/lodMaxClamp/maxAnisotropy carry the sentinel defaults).
static WGPUSampler nh3d_sampler_from_enums(const Nh3dHost *h, int wrap_s, int wrap_t,
                                           int min_filter, int mag_filter) {
    WGPUSamplerDescriptor sd = WGPU_SAMPLER_DESCRIPTOR_INIT;
    sd.addressModeU = nh3d_gltf_wrap_to_addr(wrap_s);
    sd.addressModeV = nh3d_gltf_wrap_to_addr(wrap_t);
    sd.magFilter = nh3d_gltf_mag_to_filter(mag_filter);
    sd.minFilter = nh3d_gltf_min_to_filter(min_filter);
    sd.mipmapFilter = nh3d_gltf_min_to_mipmap(min_filter);
    return wgpuDeviceCreateSampler(h->device, &sd);
}
/// The EFFECTIVE atlas sampler for a bind-group entry: the override when set,
/// else the host's shared sampler (the DEFAULT state binds the SAME handle
/// object as the pre-part-13 code - neutrality by construction, not by
/// descriptor equivalence).
static WGPUSampler nh3d_eff_samp(const Nh3dHost *h) {
    return g_3d_samp_ovr != NULL ? g_3d_samp_ovr : h->sampler;
}
/// The EFFECTIVE slot sampler for one kind (same default-by-handle shape).
static WGPUSampler nh3d_eff_slot_samp(const Nh3dHost *h, int kind) {
    WGPUSampler s = (kind == 0) ? g_3d_slot_mr_samp
                  : ((kind == 1) ? g_3d_slot_nrm_samp
                  : ((kind == 2) ? g_3d_slot_occ_samp : g_3d_slot_emi_samp));
    return s != NULL ? s : h->sampler;
}
// Round-135: the TRANSPARENT pipeline variant (lazy; the DEFAULT pipeline
// g_3d_pipe is untouched and its shader module is never recompiled - the
// round-103 variant-isolation precedent). BIND-GROUP SHARING (documented in
// render3d_common.h's round-135 section): the variant wraps the SHARED main
// bind-group layout and binds the BINARY variant's groups (g_3d_bg / g_3d_bg1
// - the prelude's binding table IS the main layout), so the lane adds ZERO
// new capture sites - the resize rebuild list is untouched.
static int g_3d_alpha_ready = 0;              // variant built (set LAST)
static WGPURenderPipeline g_3d_pipe_alpha = NULL;
// Main-pipeline PBR variant (lazy; the DEFAULT pipeline g_3d_pipe is untouched
// and its shader module is never recompiled - the round-103 variant-isolation
// precedent):
static int g_3d_pbr_ready = 0;
static WGPURenderPipeline g_3d_pipe_pbr = NULL;
static WGPUBindGroup g_3d_pbgb = NULL;
static WGPUBuffer g_3d_matub = NULL;             // 64B uniform: sixteen plain f32 fields (MatU; R112 grew it with er/eg/eb)
// Post-round-104 discipline: the PBR bind group CAPTURES g_3d_shview (binding
// 3 - the shadow factor composes with PBR, deviation W2), so its layout is
// stored here and its bind group joins the resize rebuild list (nh3d_rebind_pbr).
static WGPUBindGroupLayout g_3d_pbr_blay = NULL;
// Arc C user-shader variant state (all DEFAULT to the byte-neutral values:
// knob OFF, no source, nothing compiled - consumers that never call the Arc C
// entries are byte-identical by construction; the user module is NEVER
// compiled unless the knob is first enabled with a source registered, the
// round-103 variant-isolation precedent). BIND-GROUP SHARING (documented in
// render3d_common.h): the user variant binds the BINARY variant's groups
// (g_3d_bg / g_3d_bg1 - the prelude's binding table IS the main layout), so
// the lane owns ONLY the pipeline below - zero new capture sites, the
// round-104 twelve-site resize rebuild list is untouched.
static int g_3d_user_on = 0;                    // knob state (default OFF)
static char *g_3d_user_src = NULL;              // registered source (heap copy)
static uint64_t g_3d_user_src_len = 0;          // registered source length
static int g_3d_user_ready = 0;                 // variant built for CURRENT source
static int g_3d_user_failed = 0;                // latch: first compile failed for
                                                // the current registration (no
                                                // per-frame retry churn; reset by
                                                // a successful set_user_shader)
static WGPURenderPipeline g_3d_pipe_user = NULL;// the user pipeline variant
// ---- Arc C MRT deepening: module state (all DEFAULT to the byte-neutral
// values: knob OFF, nothing compiled, no aux texture - consumers that never
// call the MRT entries are byte-identical by construction; the MRT module is
// NEVER compiled unless the knob is first enabled, the round-103
// variant-isolation precedent). BIND-GROUP SHARING (documented in
// render3d_common.h): the MRT variant binds the BINARY variant's groups
// (g_3d_bg / g_3d_bg1 - the prelude's binding table IS the main layout), and
// the aux view is a render-pass ATTACHMENT read fresh per pass (never
// captured), so the lane adds ZERO new capture sites - the round-104
// twelve-site resize rebuild list is untouched.
static int g_3d_mrt_on = 0;                     // knob state (default OFF)
static int g_3d_mrt_ready = 0;                  // variant built (set LAST)
static int g_3d_mrt_failed = 0;                 // latch: first creation failed
                                                // (no per-frame retry churn; an
                                                // OFF->ON knob transition resets)
static WGPURenderPipeline g_3d_pipe_mrt = NULL; // the two-target pipeline variant
static WGPUTexture g_3d_mrt_aux = NULL;         // target-1 auxiliary texture
static WGPUTextureView g_3d_mrt_view = NULL;    // its render-pass attachment view
// MRT readback staging (the nh3d_dreadback pattern; lazily created by
// nh3d_mrb_ensure on the first nh3d_mrt_readback call - a device that rejects
// it fails ONLY the readback entry, never the draw lanes):
static int g_3d_mrb_ready = 0;
static WGPUBuffer g_3d_mrb = NULL;              // MAP_READ|COPY_DST staging buffer
static uint32_t g_3d_mrb_bpr = 0;               // bytesPerRow used at creation time
static uint64_t g_3d_mrb_size = 0;              // staging buffer size in bytes

/// Round-104: lazy one-time setup of the SHARED BiasU uniform buffer (8 bytes:
/// {bias f32, pad f32} - the binding size exceeds the 4-byte WGSL struct on
/// purpose, mirroring the PCFP buffers' plain-f32 shape with no padding trap;
/// the C-side upload order matches exactly). Every shadow-consuming lane's
/// ensure calls this BEFORE creating its bind group and fails closed when it
/// returns 0, so no bind group ever references a NULL buffer (the round-103
/// cross-lane reuse lesson). The SAME buffer object is bound in all four
// lanes' bind groups - legal WebGPU (a buffer may appear in multiple bind
// groups); each lane uploads the CURRENT module state per draw/call (the PCFP
// pattern), so no setter needs to know which lanes are live.
static int nh3d_biasub_ensure(const Nh3dHost *h) {
    if (g_3d_biasub != NULL) return 1;
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = 8;
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_biasub = wgpuDeviceCreateBuffer(h->device, &bd);
    return (g_3d_biasub != NULL) ? 1 : 0;
}

/// Round-134: the SHARED MatU material uniform buffer (64B: sixteen plain f32
/// fields - the FogP no-padding-trap pattern; the C-side upload order matches
/// exactly). Idempotent create-or-reuse, mirroring nh3d_biasub_ensure's shape
/// EXACTLY (a plain creation-error class: NULL fails closed; NO counter-gate -
/// the R117 counter-gate discipline covers LAZY VARIANT creation windows where
/// v29 may return NON-NULL handles on failure, not core-init buffer creation -
/// the round-104 BiasU precedent this mirrors). ROUND-134 LIFECYCLE CHANGE:
/// the buffer is now created EAGERLY by nh3d_ensure (the DEFAULT pipeline's
/// bind group references it at binding 6 - a bind-group entry cannot be
/// optional), and nh3d_pbr_ensure reuses it through this helper instead of
/// creating its own copy. One buffer object serves BOTH the default Lambert
/// stage and the PBR variant (the same module-state family, one source of
/// truth - the R107 setter semantics).
static int nh3d_matub_ensure(const Nh3dHost *h) {
    if (g_3d_matub != NULL) return 1;
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = 64;
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_matub = wgpuDeviceCreateBuffer(h->device, &bd);
    return (g_3d_matub != NULL) ? 1 : 0;
}

/// Arc C part 11: lazy one-time creation of the module-owned 1x1 WHITE default
/// texture for the slot-texture bindings (7/8/9). Idempotent create-or-reuse,
/// mirroring nh3d_matub_ensure's shape EXACTLY (a plain creation-error class:
/// NULL fails closed; NO counter-gate - core-init buffer/texture creation, the
/// round-104 BiasU / round-134 matub precedent; the GATED windows are the
/// setter's bind-group rebuilds below). The three *_view globals point at this
/// view until a setter replaces them per kind.
/// UPLOAD SHAPE (the P0 probe's errrow finding): bytesPerRow is ALWAYS rounded
/// up to NH3D_COPY_BYTES_PER_ROW_ALIGN (256) - an unaligned bytesPerRow is a
/// FATAL Path-B abort class on v29/Metal ("Bytes per row does not respect
/// COPY_BYTES_PER_ROW_ALIGNMENT" panics the process; probe-verified), so the
/// staging buffer carries the aligned stride and the single white pixel sits
/// at offset 0. The white value (255,255,255,255) samples as exactly 1.0 in
/// every channel under UNORM->f32, making every consumption term IEEE-neutral
/// (probe-measured framediff=0 old-vs-new at default state).
static int nh3d_slot_white_ensure(const Nh3dHost *h) {
    if (g_3d_slot_white_view != NULL) return 1;
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    td.size = (WGPUExtent3D){ .width = 1, .height = 1, .depthOrArrayLayers = 1 };
    td.format = WGPUTextureFormat_RGBA8Unorm;
    td.usage = WGPUTextureUsage_CopyDst | WGPUTextureUsage_TextureBinding;
    WGPUTexture tex = wgpuDeviceCreateTexture(h->device, &td);
    if (tex == NULL) return 0;
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = NH3D_COPY_BYTES_PER_ROW_ALIGN;   // bpr = 256 (aligned), 1 row
    bd.usage = WGPUBufferUsage_CopySrc | WGPUBufferUsage_CopyDst;
    WGPUBuffer buf = wgpuDeviceCreateBuffer(h->device, &bd);
    if (buf == NULL) { wgpuTextureRelease(tex); return 0; }
    uint8_t stage[NH3D_COPY_BYTES_PER_ROW_ALIGN];
    memset(stage, 0, sizeof(stage));
    stage[0] = 255u; stage[1] = 255u; stage[2] = 255u; stage[3] = 255u;
    wgpuQueueWriteBuffer(h->queue, buf, 0, stage, sizeof(stage));
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPUTexelCopyBufferInfo src = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
    src.buffer = buf;
    src.layout.bytesPerRow = NH3D_COPY_BYTES_PER_ROW_ALIGN;
    src.layout.rowsPerImage = 1;
    WGPUTexelCopyTextureInfo dst = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
    dst.texture = tex;
    WGPUExtent3D extent = { .width = 1, .height = 1, .depthOrArrayLayers = 1 };
    wgpuCommandEncoderCopyBufferToTexture(enc, &src, &dst, &extent);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    wgpuDevicePoll(h->device, WGPU_TRUE, NULL);
    wgpuBufferRelease(buf);
    WGPUTextureView view = wgpuTextureCreateView(tex, NULL);
    if (view == NULL) { wgpuTextureRelease(tex); return 0; }
    g_3d_slot_white_tex = tex;
    g_3d_slot_white_view = view;
    // All three kinds start on the white default (the views are NEVER NULL
    // again after this point - the rebind helpers' fail-closed checks below
    // are defense, not a live path).
    g_3d_slot_mr_view = view;
    g_3d_slot_occ_view = view;
    g_3d_slot_emi_view = view;
    return 1;
}

// Full-screen quad for the depth-sampling pass: clip-space corner + texel-
// center uv pairs, stride 16. The uv.y flip is baked in (framebuffer row 0 /
// texture v 0 is the TOP row; clip y is up), so pixel centers land exactly on
// texel centers under nearest sampling.
static const float kDepthQuad[6 * 4] = {
    -1.0f, -1.0f, 0.0f, 1.0f,
     1.0f, -1.0f, 1.0f, 1.0f,
     1.0f,  1.0f, 1.0f, 0.0f,
    -1.0f, -1.0f, 0.0f, 1.0f,
     1.0f,  1.0f, 1.0f, 0.0f,
    -1.0f,  1.0f, 0.0f, 0.0f,
};

// U2 sampleable-depth sign-off, round 98: minimal WGSL for the depth-
// sampling pass. A raw (non-comparison) textureSample on texture_depth_2d
// returns the depth texel as f32 (current WGSL spec / naga v29 behavior -
// NOT the legacy vec4f(d,d,d,1)); the dedicated sampler is
// nearest/non-filtering, so the result is the EXACT texel value (no
// interpolation, no filterability questions). Grayscale output lets the
// existing composite/copy-pixels readback path fetch the depth unchanged
// (gi_amb=1 + black light target = pure passthrough through fs_comp).
static const char kDepthSampleWgsl[] =
    "struct VsOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f };\n"
    "@group(0) @binding(0) var depth_tex: texture_depth_2d;\n"
    "@group(0) @binding(1) var samp: sampler;\n"
    "@vertex fn vs_dsample(@location(0) corner: vec2f, @location(1) cuv: vec2f) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.pos = vec4f(corner, 0.0, 1.0);\n"
    "    o.uv = cuv;\n"
    "    return o;\n"
    "}\n"
    "@fragment fn fs_dsample(i: VsOut) -> @location(0) vec4f {\n"
    "    let d = textureSample(depth_tex, samp, i.uv);\n"
    "    return vec4f(d, d, d, 1.0);\n"
    "}\n";

static int nh3d_ensure(const Nh3dHost *h) {
    if (g_3d_ready) return 1;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    td.size = (WGPUExtent3D){ .width = (uint32_t)h->width, .height = (uint32_t)h->height, .depthOrArrayLayers = 1 };
    td.format = WGPUTextureFormat_Depth32Float;
    // Round 98 (U2 sampleable-depth sign-off): TextureBinding added so the
    // depth texture is sampleable by shaders (cap bit1). RENDER_ATTACHMENT
    // stays, so the existing attachment path is unaffected. Round 99 (U2
    // depth-readback sign-off): CopySrc added so the texture can be copied
    // into a staging buffer for exact f32 readback (cap bit2) - the same
    // sanctioned usage-addition class as round 98's TextureBinding; wgpu
    // validates the combined usage at creation (a device rejecting it fails
    // ensure closed, exactly like any other creation error). Verified on
    // macOS arm64 / wgpu-native v29: Depth32Float + RenderAttachment|
    // TextureBinding|CopySrc is accepted (scripts/host-depth-check.sh leg 3).
    td.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_TextureBinding | WGPUTextureUsage_CopySrc;
    g_3d_depth = wgpuDeviceCreateTexture(h->device, &td);
    if (g_3d_depth == NULL) return 0;
    g_3d_dview = wgpuTextureCreateView(g_3d_depth, NULL);
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = MESH3D_MAX_VERTS * 32;
    bd.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
    g_3d_vbuf = wgpuDeviceCreateBuffer(h->device, &bd);
    bd.size = MESH3D_MAX_IDX * 2;
    bd.usage = WGPUBufferUsage_Index | WGPUBufferUsage_CopyDst;
    g_3d_ibuf = wgpuDeviceCreateBuffer(h->device, &bd);
    // Round 100 Phase C uniform layout: {mat4x4f m @0, mat4x4f lvp @64,
    // vec3f light @128, f32 ambient @140} = 144 bytes (WGSL aligns vec3f to
    // 16, so light occupies 128..139 padded and ambient sits at 140).
    bd.size = 144;
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_ubuf = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_vbuf == NULL || g_3d_ibuf == NULL || g_3d_ubuf == NULL) return 0;
    // Round 100 Phase C: five entries - the two new ones bind the light-POV
    // shadow texture + its Less comparison sampler consumed by fs_mesh.
    // Round-104 adds a sixth entry: the shared BiasU uniform (binding 5) whose
    // bias field replaces the baked 0.002 comparison literal in fs_mesh.
    // Round-134 adds a seventh entry: the shared MatU material uniform
    // (binding 6) consumed by fs_mesh's material composition (the default
    // lane honors the R107/R112 module-state family now).
    // Arc C part 11 adds an eighth through tenth entry: the MR/OCC/EMI slot
    // textures (bindings 7/8/9 - Float sampleType, 2D, fragment-only; the
    // white-default views bound until a setter replaces them per kind). The
    // USER/MRT/alpha variants wrap THIS layout object, so they inherit the
    // extended entries automatically (the round-134 binding-6 inheritance
    // precedent, probe-verified for the alpha variant's consumption).
    // Arc C part 13 adds eleventh through thirteenth entries: the MR/OCC/EMI
    // slot SAMPLERS (bindings 11/12/13 - Filtering, fragment-only; the SAME
    // entry shape as binding 2). fs_mesh/fs_mesh_alpha consume occ_samp/emi_samp
    // (mr_samp stays declared-unused exactly like mr_tex - layout symmetry
    // across the shared-layout variants); the default captures bind h->sampler
    // itself (neutrality by construction). User shaders may declare ANY SUBSET
    // of this layout (the subset-binding precedent the shader arc's P0 probe
    // verified), so pre-existing user sources keep validating unchanged.
    WGPUBindGroupLayoutEntry be[13];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[4] = (WGPUBindGroupLayoutEntry){ .binding = 4, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    be[5] = (WGPUBindGroupLayoutEntry){ .binding = 5, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[6] = (WGPUBindGroupLayoutEntry){ .binding = 6, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    // Arc C part 11: bindings 7/8/9 - the MR/OCC/EMI slot textures (Float
    // sampleType, 2D view dimension, fragment-only; the entry shape mirrors
    // binding 1's exactly - the same atlas sampling convention).
    be[7] = (WGPUBindGroupLayoutEntry){ .binding = 7, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[8] = (WGPUBindGroupLayoutEntry){ .binding = 8, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[9] = (WGPUBindGroupLayoutEntry){ .binding = 9, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    // Arc C part 13: bindings 11/12/13 - the slot samplers (Filtering,
    // fragment-only; the binding-2 entry shape verbatim).
    be[10] = (WGPUBindGroupLayoutEntry){ .binding = 11, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[11] = (WGPUBindGroupLayoutEntry){ .binding = 12, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[12] = (WGPUBindGroupLayoutEntry){ .binding = 13, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 13;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    // Post-round-104: store the layout for the resize path's bind-group
    // rebuild (g_3d_bg captures g_3d_shview at binding 3).
    g_3d_main_blay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL) return 0;
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mesh");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    // v29 requires the depth-stencil FORMAT declared in the state itself;
    // leaving it Undefined panics wgpu-native at pipeline creation.
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    // Explicitly disable stencil: the INIT defaults can conflict with
    // depth-only formats (no stencil aspect) -> "invalid texture format".
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    g_3d_pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pipe == NULL) return 0;
    // Round 100 Phase C DOCUMENTED COUPLING: the main pipeline's fragment
    // stage samples the light-POV shadow target, so core init now REQUIRES
    // the shadow resources - a device rejecting them fails the whole 3D lane
    // closed here (the same failure class as any other creation error). The
    // shadow texture carries the SAME format+usage triple as the scene depth
    // texture above, so a device accepting the pre-round-100 lane accepts
    // this one (verified on macOS arm64 / wgpu-native v29). nh3d_shadow_
    // ensure_core never re-enters nh3d_ensure, so there is no recursion.
    if (!nh3d_shadow_ensure_core(h)) return 0;
    // Round-104: the BiasU uniform buffer must exist before the bind group
    // references it (a creation failure fails core init closed here - the same
    // creation-error class as any other resource above).
    if (!nh3d_biasub_ensure(h)) return 0;
    // Round-134: the MatU uniform buffer joins the core-init critical path for
    // the SAME reason (the main bind group references it at binding 6; a
    // creation failure fails core init closed - the BiasU precedent verbatim).
    if (!nh3d_matub_ensure(h)) return 0;
    // Arc C part 11: the white-default slot texture joins the core-init
    // critical path for the SAME reason (the main bind group references it at
    // bindings 7/8/9; a bind-group entry cannot be optional - the round-134
    // matub precedent verbatim).
    if (!nh3d_slot_white_ensure(h)) return 0;
    // Arc C part 13: thirteen entries - binding 2 reads the EFFECTIVE atlas
    // sampler (the override when set, else h->sampler - the default binds the
    // SAME handle object as the pre-part-13 code) and bindings 11/12/13 the
    // EFFECTIVE slot samplers (same default-by-handle shape).
    WGPUBindGroupEntry ge[13];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = g_3d_shview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    // Round-104 binding 5: the shared BiasU uniform (fragment-only; fs_mesh
    // reads biasu.bias for the comparison reference).
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    // Round-134 binding 6: the shared MatU material uniform (fragment-only;
    // fs_mesh reads ar/ag/ab + er/eg/eb + unlit for the material composition).
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    // Arc C part 11 bindings 7/8/9: the MR/OCC/EMI slot textures (white
    // defaults until a setter replaces them per kind; the rebind helpers
    // recapture the CURRENT views live on every resize rebuild).
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .textureView = g_3d_slot_mr_view };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .textureView = g_3d_slot_occ_view };
    ge[9] = (WGPUBindGroupEntry){ .binding = 9, .textureView = g_3d_slot_emi_view };
    // Arc C part 13 bindings 11/12/13: the EFFECTIVE MR/OCC/EMI slot samplers
    // (live reads - a setter before this ensure lands here; the rebind helper
    // recaptures them on every rebuild).
    ge[10] = (WGPUBindGroupEntry){ .binding = 11, .sampler = nh3d_eff_slot_samp(h, 0) };
    ge[11] = (WGPUBindGroupEntry){ .binding = 12, .sampler = nh3d_eff_slot_samp(h, 2) };
    ge[12] = (WGPUBindGroupEntry){ .binding = 13, .sampler = nh3d_eff_slot_samp(h, 3) };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 13;
    g_3d_bg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_bg == NULL) return 0;
    g_3d_ready = 1;
    return 1;
}

/// U2 sampleable-depth sign-off, round 98: lazy one-time setup of the
/// depth-sampling pass resources (quad buffer, nearest sampler, bind group
/// layout/pipeline/bind group). Idempotent; returns 0 only when a resource
/// creation failed (caller fails closed). g_3d_ds_ready is set LAST so a
/// partial failure can never expose a half-built state on a later call.
static int nh3d_dsample_ensure(const Nh3dHost *h) {
    if (g_3d_ds_ready) return 1;
    if (!nh3d_ensure(h)) return 0;
    if (h->scene_view == NULL || g_3d_dview == NULL) return 0;
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = sizeof(kDepthQuad);
    bd.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
    g_3d_dsvb = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_dsvb == NULL) return 0;
    wgpuQueueWriteBuffer(h->queue, g_3d_dsvb, 0, kDepthQuad, sizeof(kDepthQuad));
    // Nearest/nearest: the NonFiltering binding type below requires it, and
    // exact-texel reads are what the sign-off verification wants.
    WGPUSamplerDescriptor sd = WGPU_SAMPLER_DESCRIPTOR_INIT;
    sd.minFilter = WGPUFilterMode_Nearest;
    sd.magFilter = WGPUFilterMode_Nearest;
    g_3d_dsamp = wgpuDeviceCreateSampler(h->device, &sd);
    if (g_3d_dsamp == NULL) return 0;
    WGPUBindGroupLayoutEntry be[2];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_NonFiltering } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 2;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kDepthSampleWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL) return 0;
    WGPUVertexAttribute va[2];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 8, .shaderLocation = 1 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 16; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 2; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_dsample");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    // BGRA8Unorm matches the scene target on all current hosts (same
    // convention as the main pipeline's color target state).
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_dsample");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-depth-sample-pipeline");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    // No depth-stencil state: the pass has NO depth attachment (it only
    // samples the depth texture), and full-screen quads need no culling.
    rpd.primitive.cullMode = WGPUCullMode_None;
    g_3d_dspipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_dspipe == NULL) return 0;
    WGPUBindGroupEntry ge[2];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .textureView = g_3d_dview };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .sampler = g_3d_dsamp };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 2;
    g_3d_dsbg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_dsbg == NULL) return 0;
    g_3d_ds_ready = 1;
    return 1;
}

/// Round 108 (multi-light slots): the slot-aware single-mesh draw (INTERNAL).
/// Identical to the former nh3d_draw_mesh except the shadow-map selection: the
/// NAMED slot's light view-proj rides the VP uniform, the NAMED slot's bias
/// uploads into BiasU, and the draw binds the NAMED slot's view through the
/// selected pipeline variant's bind group (slot 1's per-variant bind groups are
/// created LAZILY on first indexed use via the resize rebind helpers with the
/// slot-1 view passed explicitly - the R105 stale-handle discipline). Slot 0
/// reproduces the former behavior byte-for-byte (the default g_3d_bg and the
/// slot-0 state). Returns 0 on success.
static int nh3d_draw_mesh_slot(const Nh3dHost *h, const float *verts, uint64_t nv,
                               const uint16_t *idx, uint64_t ni, const float *view_proj,
                               const float *light, float ambient, int clear_first,
                               int slot) {
    if (verts == NULL || idx == NULL || view_proj == NULL || light == NULL) return 1;
    if (nv == 0 || ni == 0 || nv > MESH3D_MAX_VERTS || ni > MESH3D_MAX_IDX) return 1;
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    if (!nh3d_ensure(h)) return 1;
    // Round 108: slot 1's resources must exist before its bind groups can be
    // built (lazy, isolated - a failure fails THIS draw closed).
    if (slot == 1 && !nh3d_shadow_ensure_slot1(h)) return 1;
    wgpuQueueWriteBuffer(h->queue, g_3d_vbuf, 0, verts, (size_t)(nv * 32));
    wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx, (size_t)(ni * 2));
    // Round 100 Phase C uniform layout: {mat4x4f m @0, mat4x4f lvp @64,
    // vec3f light @128, f32 ambient @140} = 144 bytes. WGSL aligns vec3f to
    // 16, so light occupies bytes 128..139 (padded) and ambient sits at byte
    // 140 = ub[35] - writing ambient anywhere else makes the shader read the
    // padding (the round-96 lesson, still applies inside the new layout).
    // The light view-proj comes from the documented convention (same builder
    // the shadow pass uploads - one source of truth for both lanes).
    float ub[36];
    memcpy(ub, view_proj, 64u);
    float lvp[16];
    nh3d_shadow_viewproj_at(slot, lvp);
    memcpy(ub + 16, lvp, 64u);
    ub[32] = light[0]; ub[33] = light[1]; ub[34] = light[2];
    ub[35] = ambient;
    wgpuQueueWriteBuffer(h->queue, g_3d_ubuf, 0, ub, 144u);
    // Round 103 PCF opt-in: when the state knob is ON, draw through the
    // lazily created PCF pipeline variant (soft-shadow fragment stage - see
    // render3d_common.h's PCF section); the DEFAULT path (knob OFF) uses
    // g_3d_pipe unchanged, so consumers that never enable PCF are
    // byte-identical by construction. A device rejecting the PCF resources
    // fails THIS draw closed (rc 1 - the same creation-error class as any
    // other; the lazy pipeline never touches the default path). The PCFP
    // uniform upload carries the effective radius + the shadow map's texel
    // size (one source of truth: g_3d_sh_res - post-round-104 module state,
    // NH3D_SHADOW_RES by default, so consumers that never call
    // nh3d_shadow_set_resolution are byte-identical).
    // Round 107 PBR opt-in (PRECEDENCE over PCF - documented deviation W4):
    // when the material knob is ON, draw through the lazily created PBR pipeline
    // variant (fs_mesh_pbr - the pbr_shade port); the DEFAULT path (knob OFF)
    // uses g_3d_pipe unchanged, so consumers that never enable PBR are
    // byte-identical by construction (the default shader module is never
    // recompiled - the round-103 variant-isolation precedent). A device
    // rejecting the PBR resources fails THIS draw closed (rc 1; the lazy
    // pipeline never touches the default path). The MatU uniform upload carries
    // the CURRENT material state plus the per-draw camera position extracted
    // from view_proj (nh3d_vp_cam - the documented null-space solve; a
    // rank-deficient / non-perspective vp fails THIS draw closed). While PBR is
    // ON the PCF knob is ignored (binary shadow sampling inside the PBR
    // variant); the PCF branch below runs only when PBR is OFF.
    WGPURenderPipeline pipe = g_3d_pipe;
    WGPUBindGroup bg = g_3d_bg;
    int mrt_draw = 0;   // MRT branch flag: the pass gains a second attachment
    // Round-134: the camera position for the MatU upload - VALID ONLY on the
    // PBR branch (nh3d_vp_cam fills it there, fail-closed as before); every
    // other variant leaves it zero (the default Lambert stage ignores cam*).
    // The MatU upload itself is UNCONDITIONAL below (the BiasU per-draw upload
    // pattern) so the default lane's binding 6 always carries fresh state.
    float mcam[3] = { 0.0f, 0.0f, 0.0f };
    if (g_3d_mrt_on) {
        // Arc C MRT deepening (TOP PRECEDENCE over USER/PBR/cascade/PCF - the
        // MRT variant replaces the fragment stage AND adds the auxiliary color
        // attachment; the other knobs are IGNORED while MRT is ON, the
        // established knob-exclusion pattern; documented in
        // render3d_common.h's MRT section). The lazy creation is GATED on the
        // engine-wide error counter (the R117 Phase-0 contract: v29 may return
        // NON-NULL handles even on failure - any Path-A error inside a
        // creation window fails THIS draw closed, rc 1, and the failed handles
        // are released + never used); the default lanes are untouched by the
        // opt-in. BIND-GROUP SHARING: the MRT variant binds the BINARY
        // variant's groups (g_3d_bg / g_3d_bg1 - zero new capture sites; the
        // aux view is an attachment read fresh per pass, never captured). Slot
        // 1 mirrors the binary variant's dedicated slot-1 group (lazy via the
        // standing rebind helper).
        if (!nh3d_mrt_ensure(h)) return 1;
        pipe = g_3d_pipe_mrt;
        mrt_draw = 1;
        if (slot == 1) {
            if (g_3d_bg1 == NULL) g_3d_bg1 = nh3d_rebind_main(h, g_3d_shview1);
            bg = g_3d_bg1;
            if (bg == NULL) return 1;
        } else {
            bg = g_3d_bg;
        }
    } else if (g_3d_user_on) {
        // Arc C user-shader opt-in (PRECEDENCE over PBR/cascade/PCF - the
        // user fragment REPLACES the stage entirely; documented in
        // render3d_common.h's Arc C section). The lazy compile is GATED on
        // the engine-wide error counter (the Phase-0 contract: v29 may return
        // NON-NULL handles even on failure - any Path-A error inside a
        // creation window fails THIS draw closed, rc 1, and the failed
        // handles are released + never used); the default lanes are untouched
        // by the opt-in. BIND-GROUP SHARING: the user variant binds the
        // BINARY variant's groups (the prelude's binding table IS the main
        // layout - g_3d_bg / g_3d_bg1 serve it directly, so the round-104
        // twelve-site resize rebuild list covers the user lane with ZERO new
        // capture sites). Slot 1 mirrors the binary variant's dedicated
        // slot-1 group (lazy via the standing rebind helper).
        if (!nh3d_user_ensure(h)) return 1;
        pipe = g_3d_pipe_user;
        if (slot == 1) {
            if (g_3d_bg1 == NULL) g_3d_bg1 = nh3d_rebind_main(h, g_3d_shview1);
            bg = g_3d_bg1;
            if (bg == NULL) return 1;
        } else {
            bg = g_3d_bg;
        }
    } else if (g_3d_mat_on) {
        if (!nh3d_pbr_ensure(h)) return 1;
        pipe = g_3d_pipe_pbr;
        // Round 108: slot 1 selects the PBR variant's DEDICATED bind group
        // (lazy creation via the rebind helper with the slot-1 view passed
        // explicitly - never the stale global).
        if (slot == 1) {
            if (g_3d_pbgb1 == NULL) g_3d_pbgb1 = nh3d_rebind_pbr(h, g_3d_shview1);
            bg = g_3d_pbgb1;
            if (bg == NULL) return 1;
        } else {
            bg = g_3d_pbgb;
        }
        // Round-134: the camera extraction stays HERE (a rank-deficient /
        // non-perspective vp fails THIS draw closed - the PBR variant's
        // documented precondition) but writes the shared mcam local; the
        // MatU UPLOAD moved to the unconditional site below (one upload per
        // draw for every variant - the BiasU pattern). The PBR path receives
        // BYTE-IDENTICAL uniform contents (same values, same order, same
        // buffer) - only the code location changed.
        if (!nh3d_vp_cam(view_proj, mcam)) return 1;
    } else if (g_3d_shl_casc_on[slot]) {
        // Round 109 cascade opt-in (PRECEDENCE over PCF - documented in
        // render3d_common.h): when the NAMED slot's cascade knob is ON, draw
        // through the lazily created cascade pipeline variant (fs_mesh_cascade -
        // per-fragment range selection + boundary crossfade over the slot's two
        // cascade maps); the DEFAULT path (knob OFF) uses g_3d_pipe unchanged,
        // so consumers that never enable cascades are byte-identical by
        // construction (the cascade shader module is never compiled unless the
        // knob is first enabled - the round-103 variant-isolation precedent). A
        // device rejecting the cascade resources fails THIS draw closed (rc 1).
        // The VP uniform's lvp stays the slot's FULL-RANGE view-proj (uploaded
        // above, UNCHANGED) - the fragment's vd linearization rides it
        // affine-exactly; only the fragment stage changes. The CascU upload
        // carries the split DERIVED from the slot's CURRENT near/far + blend at
        // call time (one source of truth - a later volume set retunes it
        // automatically).
        if (!nh3d_casc_ensure(h)) return 1;
        if (!nh3d_shadow_ensure_cascade(h, slot)) return 1;
        pipe = g_3d_pipe_casc;
        // Round 108 pattern: slot 1 selects the cascade variant's DEDICATED
        // bind group (lazy creation via the rebind helper with the slot-1 views
        // passed explicitly - never the stale global).
        if (slot == 1) {
            if (g_3d_cbgb1 == NULL) {
                g_3d_cbgb1 = nh3d_rebind_casc(h, g_3d_shviewc[1][0], g_3d_shviewc[1][1]);
            }
            bg = g_3d_cbgb1;
            if (bg == NULL) return 1;
        } else {
            bg = g_3d_cbgb;
        }
        // The CascU upload carries the split DERIVED from the slot's CURRENT
        // near/far + blend at call time (one source of truth - a later volume
        // set retunes it automatically). The helper is defined in the round-109
        // section (it reads the late-declared volume state) and reached through
        // the forward declaration - the house pattern for the draw path's
        // access to slot state (nh3d_shadow_viewproj_at's shape).
        float cu[4];
        nh3d_cascade_params_at(slot, cu);
        wgpuQueueWriteBuffer(h->queue, g_3d_cascub, 0, cu, 16u);
    } else if (g_3d_pcf_on) {
        if (!nh3d_pcf_ensure(h)) return 1;
        pipe = g_3d_pipe_pcf;
        // Round 108: slot 1 selects the PCF variant's DEDICATED bind group.
        if (slot == 1) {
            if (g_3d_pcfbg1 == NULL) g_3d_pcfbg1 = nh3d_rebind_pcf(h, g_3d_shview1);
            bg = g_3d_pcfbg1;
            if (bg == NULL) return 1;
        } else {
            bg = g_3d_pcfbg;
        }
        float pub[2];
        pub[0] = g_3d_pcf_r;
        pub[1] = 1.0f / (float)g_3d_sh_res;
        wgpuQueueWriteBuffer(h->queue, g_3d_pcfub, 0, pub, 8u);
    } else if (slot == 1) {
        // Round 108: the BINARY variant's slot-1 dedicated bind group (lazy).
        if (g_3d_bg1 == NULL) g_3d_bg1 = nh3d_rebind_main(h, g_3d_shview1);
        bg = g_3d_bg1;
        if (bg == NULL) return 1;
    }
    // Round-135: TRANSPARENCY opt-in - the BOTTOM of the precedence chain.
    // When NO higher-priority knob selected a variant (pipe is still the
    // binary default - the MRT/USER/PBR/cascade/PCF branches above all
    // replaced it) AND the material alpha is BELOW 1.0, the draw routes
    // through the lazily created TRANSPARENT pipeline variant (blend state
    // SrcAlpha/OneMinusSrcAlpha/Add + depth WRITE disabled, test retained -
    // the sw3d lane's transparent-does-not-write-depth convention). The bind
    // group stays the binary variant's (g_3d_bg / g_3d_bg1 - the variant
    // wraps the SHARED main layout, zero new capture sites). alpha >= 1.0
    // (the DEFAULT) keeps this draw on the opaque pipeline byte-identically
    // (the sw3d "a >= 1 takes the opaque path" parity). DOCUMENTED DEFERRALS:
    // while a higher-priority knob runs, its stage emits alpha 1.0 and the
    // alpha state is inert (the knob-exclusion pattern; composed PBR+alpha
    // variants are additive future work - the W4 deferral class); the
    // skinning lane consumes no materials yet (separate pipeline outside the
    // chain). A device rejecting the variant fails THIS draw closed (rc 1;
    // the lazy pipeline never touches the default path - the round-103
    // variant-isolation precedent).
    if (pipe == g_3d_pipe && g_3d_mat_alpha < 1.0f) {
        if (!nh3d_alpha_ensure(h)) return 1;
        pipe = g_3d_pipe_alpha;
    }
    // Round-104: upload the CURRENT comparison bias into the shared BiasU
    // buffer (the PCFP per-draw upload pattern). ALL THREE main-pipeline
    // variants carry the BiasU binding (binary: binding 5; PCF: binding 6;
    // round-107 PBR: binding 6), so the upload is unconditional; g_3d_biasub
    // is guaranteed non-NULL here because nh3d_ensure / nh3d_pcf_ensure /
    // nh3d_pbr_ensure each create-or-fail-closed before returning success. The
    // default module state IS the round-100 baked 0.002, so this is
    // byte-neutral for consumers that never call nh3d_shadow_set_bias.
    // ROUND 108: the uploaded value is the NAMED slot's bias (slot 0 = the
    // former singleton default - byte-neutral for existing consumers).
    float bu[2];
    bu[0] = g_3d_shl_bias[slot];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    // Round-134: upload the CURRENT material state into the shared MatU
    // buffer UNCONDITIONALLY (the BiasU per-draw upload pattern above) - the
    // DEFAULT Lambert stage consumes ar/ag/ab + er/eg/eb + unlit at binding
    // 6, the PBR variant additionally reads metallic/roughness/cam*. Upload
    // order matches the WGSL struct EXACTLY (sixteen plain f32 fields - the
    // FogP no-padding-trap pattern): ar@0 ag@4 ab@8 alpha@12, metallic@16
    // roughness@20 occ_strength@24 pad@28, camx@32 camy@36 camz@40 pad@44, er@48
    // eg@52 eb@56 unlit@60 (64 bytes total - the R112 layout; the R134 change
    // RENAMED pad4 to unlit, NO size change). Arc C part 11: field 3 (@12) is
    // the albedo ALPHA factor (R135) and field 6 (@24, the former pad1) now
    // carries the OCCLUSION STRENGTH factor (DEFAULT 1.0 = byte-inert with the
    // white-default OCC texture - ao reduces to 1.0 IEEE-exactly; consumed by
    // fs_mesh/fs_mesh_alpha/fs_mesh_pbr). g_3d_matub is guaranteed non-NULL
    // here because nh3d_ensure creates it on its critical path
    // (nh3d_matub_ensure, fail-closed - the BiasU precedent). The DEFAULT
    // module state (white albedo / zero emission / unlit off) makes this
    // upload byte-inert for consumers that never call the material setters
    // (the measured old-vs-new framediff=0 probe result). Round-135: field 3
    // (@12, the former pad0) now carries the albedo ALPHA factor (DEFAULT
    // 1.0 - inert for fs_mesh/fs_mesh_pbr, which ignore the field; consumed
    // by the transparent variant's fs_mesh_alpha - probe-measured rename
    // neutrality framediff=0 with a dirty field).
    float mu[16];
    mu[0] = g_3d_mat_alb[0]; mu[1] = g_3d_mat_alb[1]; mu[2] = g_3d_mat_alb[2]; mu[3] = g_3d_mat_alpha;
    // Arc C part 12: mu[7] (@28, the former pad2) now carries the NRM SCALE
    // factor (DEFAULT 1.0 - every stage EXCEPT fs_mesh_pbr_tbn declares pad2
    // and never reads it, so the upload-site value change is pixel-neutral for
    // all pre-existing consumers; the tan-NRM variant consumes it).
    mu[4] = g_3d_mat_m;      mu[5] = g_3d_mat_r;      mu[6] = g_3d_mat_occ_strength; mu[7] = g_3d_mat_nrm_scale;
    mu[8] = mcam[0];          mu[9] = mcam[1];          mu[10] = mcam[2];         mu[11] = 0.0f;
    mu[12] = g_3d_mat_em[0]; mu[13] = g_3d_mat_em[1]; mu[14] = g_3d_mat_em[2];   mu[15] = (float)g_3d_mat_unlit;
    wgpuQueueWriteBuffer(h->queue, g_3d_matub, 0, mu, 64u);
    if (clear_first) {
        // fs_comp computes scene*(gi_amb+light_intensity) + light_rgb, so a
        // 3D-only flow must start from a BLACK light target (stale content
        // would tint/dim the scene) and pair it with gi_amb=1 for a pure
        // passthrough. Clear ltex to black here.
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = g_3d_dview;
    dsa.depthLoadOp = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    if (mrt_draw) {
        // Arc C MRT: TWO color attachments - the scene target (cad above,
        // UNCHANGED) + the auxiliary target (g_3d_mrt_view; clears to black
        // opaque on clear_first, loads otherwise - the documented convention).
        // The knob-OFF path below is structurally IDENTICAL to the pre-MRT
        // descriptor (colorAttachmentCount=1, &cad) - byte-neutral by
        // construction (section V pins it empirically).
        WGPURenderPassColorAttachment cad1 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad1.view = g_3d_mrt_view;
        cad1.loadOp = lop;
        cad1.storeOp = WGPUStoreOp_Store;
        cad1.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassColorAttachment cams[2] = { cad, cad1 };
        rpd.colorAttachmentCount = 2;
        rpd.colorAttachments = cams;
    } else {
        rpd.colorAttachmentCount = 1;
        rpd.colorAttachments = &cad;
    }
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    // Round 103/107: `pipe` is g_3d_pipe unless the PBR or PCF knob selected a
    // lazy variant above (default path byte-identical by construction). The
    // bind group switches WITH the pipeline - each variant's layout adds its
    // own uniforms (PCF: binding 5 PCFP + binding 6 BiasU; PBR: binding 5 MatU
    // + binding 6 BiasU), so each carries its own bind group (bindings 0-4
    // bind the SAME core resources as g_3d_bg). Arc C MRT: the MRT variant
    // wraps the SHARED main layout (the prelude's table IS the main layout),
    // so it binds the BINARY variant's groups directly (g_3d_bg / g_3d_bg1 -
    // zero new capture sites); `mrt_draw` additionally gave the pass above a
    // second color attachment.
    wgpuRenderPassEncoderSetPipeline(rp, pipe);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, bg, 0, NULL);
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(ni * 2));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_vbuf, 0, (size_t)(nv * 32));
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

/// Draw one indexed mesh with perspective + depth + Lambert into the scene
/// target. `clear_first` = 1 clears color+depth (start of a frame's 3D pass);
/// 0 preserves them so multiple meshes compose in one frame. view_proj is a
/// column-major 16-float matrix; light a normalized 3-float direction;
/// ambient the Lambert floor. Returns 0 on success.
/// ROUND 108: this entry is the SLOT-0 wrapper over nh3d_draw_mesh_slot (the
/// former singleton behavior - byte-neutral for every existing consumer).
int nh3d_draw_mesh(const Nh3dHost *h, const float *verts, uint64_t nv,
                   const uint16_t *idx, uint64_t ni, const float *view_proj,
                   const float *light, float ambient, int clear_first) {
    return nh3d_draw_mesh_slot(h, verts, nv, idx, ni, view_proj, light, ambient,
                               clear_first, 0);
}

// ---- U2 depth-readback sign-off (round 99): the readback entry ------------
// See render3d_common.h for the sign-off contract (copy geometry, waiting,
// error handling, return form). Additive: reuses the module's depth texture
// (now CopySrc) and adds one lazily created staging buffer; no existing code
// path changes behavior. Single-threaded-main assumption matches the rest of
// the module.

/// U2 bit2 readback, round 99: lazy one-time setup of the staging buffer
/// (MAP_READ|COPY_DST, sized from the depth texture's own dimensions with
/// bytesPerRow rounded up to NH3D_COPY_BYTES_PER_ROW_ALIGN). Idempotent;
/// returns 0 only when a resource creation failed (caller fails closed).
/// g_3d_dr_ready is set LAST so a partial failure can never expose a
/// half-built state on a later call. PRECONDITION: same host dimensions as
/// the core init (module-internal statics, one renderer per process).
static int nh3d_dreadback_ensure(const Nh3dHost *h) {
    if (g_3d_dr_ready) return 1;
    if (!nh3d_ensure(h)) return 0;
    if (g_3d_depth == NULL || h->width == 0 || h->height == 0) return 0;
    uint32_t bpr = ((h->width * 4u + NH3D_COPY_BYTES_PER_ROW_ALIGN - 1u) / NH3D_COPY_BYTES_PER_ROW_ALIGN) * NH3D_COPY_BYTES_PER_ROW_ALIGN;
    uint64_t size = (uint64_t)bpr * (uint64_t)h->height;
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = size;
    bd.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_MapRead;
    g_3d_drb = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_drb == NULL) return 0;
    g_3d_dr_bpr = bpr;
    g_3d_dr_size = size;
    g_3d_dr_ready = 1;
    return 1;
}

/// U2 bit2 readback, round 99: no-op map callback. The staging buffer is
/// mapped with WGPUCallbackMode_AllowSpontaneous, so this fires spontaneously
/// inside the wgpuDevicePoll(wait=true) below (probed on macOS arm64 /
/// wgpu-native v29); the entry does NOT depend on it - the poll is what
/// fences the map. Kept non-NULL because wgpuBufferMapAsync expects a
/// callback slot.
static void nh3d_dmap_cb(WGPUMapAsyncStatus status, WGPUStringView message,
                         void *userdata1, void *userdata2) {
    (void)status; (void)message; (void)userdata1; (void)userdata2;
}

int nh3d_depth_readback(const Nh3dHost *h, float *out, uint64_t max_samples) {
    // Fail-closed refusals BEFORE any GPU work (documented return form: 0 =
    // failure/refusal, positive = samples written).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 0;
    if (out == NULL || max_samples == 0) return 0;
    if (h->width == 0 || h->height == 0) return 0;
    uint64_t total = (uint64_t)h->width * (uint64_t)h->height;
    // The i32 return form cannot represent counts above INT32_MAX; refuse
    // rather than truncate (fail closed).
    if (total > 0x7FFFFFFFu) return 0;
    if (!nh3d_dreadback_ensure(h)) return 0;
    uint64_t n = max_samples < total ? max_samples : total;
    // COPY GEOMETRY (documented in the header): always the FULL texture -
    // mip 0, origin 0, default aspect (All -> DepthOnly for this depth-only
    // texture), full extent - row-major into the staging buffer with the
    // 256-aligned bytesPerRow computed at ensure time; rowsPerImage = height.
    // Buffer offset 0 (spec-aligned trivially). max_samples only truncates
    // what is exposed to the caller below.
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 0;
    WGPUTexelCopyTextureInfo src = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
    src.texture = g_3d_depth;
    src.mipLevel = 0;
    src.origin = (WGPUOrigin3D){ 0, 0, 0 };
    WGPUTexelCopyBufferInfo dst = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
    dst.buffer = g_3d_drb;
    dst.layout.offset = 0;
    dst.layout.bytesPerRow = g_3d_dr_bpr;
    dst.layout.rowsPerImage = h->height;
    WGPUExtent3D extent = { .width = h->width, .height = h->height, .depthOrArrayLayers = 1 };
    wgpuCommandEncoderCopyTextureToBuffer(enc, &src, &dst, &extent);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    if (cmd == NULL) return 0;
    wgpuQueueSubmit(h->queue, 1, &cmd);
    // MAP AFTER SUBMIT (the host.m nh_draw_offscreen ordering), NOT before:
    // wgpu-native v29 PANICS AND ABORTS the process when a command touches a
    // buffer that is STILL MAPPED ("Buffer with '' label is still mapped" at
    // submit - probed during the round, the second abort-trap class found).
    // The map request below parks on the submitted copy; the blocking
    // DevicePoll immediately after resolves BOTH the copy and the map
    // (probed: the AllowSpontaneous no-op callback fires spontaneously
    // inside the poll), so GetMappedRange never sees an unmapped buffer
    // either (first trap class: "Buffer is not mapped" -> abort).
    WGPUBufferMapCallbackInfo mi = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
    mi.mode = WGPUCallbackMode_AllowSpontaneous;
    mi.callback = nh3d_dmap_cb;
    wgpuBufferMapAsync(g_3d_drb, WGPUMapMode_Read, 0, (size_t)g_3d_dr_size, mi);
    // FENCE: block until the device's queues drain so the mapped range holds
    // the copied depths AND the pending map resolves (no instance handle is
    // available here to pump callbacks; DevicePoll(wait=true) is the direct
    // route - the same call host.m's atlas-upload path already uses, and
    // probed to resolve a pending mapAsync spontaneously).
    wgpuDevicePoll(h->device, WGPU_TRUE, NULL);
    // CPU copy -> unmap (the host.m nh_draw_offscreen pattern). The buffer
    // is mapped by construction above, so GetMappedRange cannot hit the
    // unmapped-buffer abort trap; a NULL range would be a capturable
    // failure (uncaptured handler logs, no abort - no shaders involved).
    const float *mapped = (const float *)wgpuBufferGetMappedRange(g_3d_drb, 0, (size_t)g_3d_dr_size);
    if (mapped == NULL) { wgpuBufferUnmap(g_3d_drb); return 0; }
    memcpy(out, mapped, (size_t)n * sizeof(float));
    wgpuBufferUnmap(g_3d_drb);
    return (int)n;
}

// ---- U2 GPU shadow map (round 100): light convention + entries -------------
// See render3d_common.h for the documented light-POV convention and the
// sign-off contracts. Additive: a SECOND independent depth target plus its own
// depth-only pipeline; the shared scene depth texture and every existing entry
// are untouched. Single-threaded-main assumption matches the rest of the
// module. The WGSL below was pre-verified on macOS arm64 / wgpu-native v29
// BEFORE shipping (the house abort trap: wgpu-native panics the process on
// WGSL parse errors - a standalone probe confirmed this vertex-only source,
// the fragment-less pipeline, the colorAttachmentCount=0 depth-only pass, and
// the compare=Less comparison sampler all validate on real Metal).

// ---- Shadow light/volume configurability (post-round-100 follow-up) --------
// Module state backing nh3d_shadow_set_light / nh3d_shadow_set_volume (see
// render3d_common.h for the sign-off contracts + INVALIDATION POLICY). The
// light array INITIALIZES to the round-100 documented default - L =
// normalize(0.25, 0.25, 1.0) pointing FROM the scene TOWARD the light; the
// raw rational form stays visible in the source (normalized at use by
// nh3d_shadow_viewproj) - so consumers that never call the setters get the
// byte-identical round-100 convention. nh3d_shadow_set_light replaces it
// (normalized C-side); every consumer of the builder (the main-pipeline
// uniform in nh3d_draw_mesh, nh3d_shadow_render, nh3d_shadow_viz) reads this
// one source of truth. g_3d_sh_cfg_failed remembers a capturable clear-pass
// failure so later sets do not retry-spam (setters still apply their state
// update and report rc 1 - documented caveat). Single-threaded-main
// assumption matches the module.
// ROUND 108 (multi-light slots): the singleton state becomes PER-SLOT arrays
// indexed by slot; SLOT 0 IS THE FORMER SINGLETON (every un-indexed entry
// operates on slot 0 -> byte-neutral for existing consumers). Slot 1's state
// initializes to the SAME defaults (a valid, unused configuration until the
// first indexed setter/render asks for it - the lazy-resource discipline means
// no slot-1 GPU resource exists unless an indexed entry creates it).
static float g_3d_shl_light[NH3D_MAX_SHADOW_LIGHTS][3] = {
    { 0.25f, 0.25f, 1.0f },   // slot 0: the round-100 documented default (raw; normalized at use)
    { 0.25f, 0.25f, 1.0f },   // slot 1: same defaults until configured (unused until first indexed use)
};
static float g_3d_shl_half[NH3D_MAX_SHADOW_LIGHTS] = { NH3D_SHADOW_ORTHO_HALF, NH3D_SHADOW_ORTHO_HALF };
static float g_3d_shl_near[NH3D_MAX_SHADOW_LIGHTS] = { NH3D_SHADOW_NEAR, NH3D_SHADOW_NEAR };
static float g_3d_shl_far[NH3D_MAX_SHADOW_LIGHTS] = { NH3D_SHADOW_FAR, NH3D_SHADOW_FAR };
static int g_3d_sh_cfg_failed = 0;                       // sticky clear-pass failure flag (slot 0)

// Minimal vec3/mat4 helpers for the light-convention builder (column-major
// mat4 matching the module's existing uniform layout; vec3 math mirroring
// runtime/math3d.blood's conventions).
static void nh3d_v3norm(const float *v, float *out) {
    float n = sqrtf(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
    if (n == 0.0f) { out[0] = 0.0f; out[1] = 0.0f; out[2] = 0.0f; return; }
    out[0] = v[0] / n; out[1] = v[1] / n; out[2] = v[2] / n;
}

static float nh3d_v3dot(const float *a, const float *b) {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

static void nh3d_v3cross(const float *a, const float *b, float *out) {
    out[0] = a[1] * b[2] - a[2] * b[1];
    out[1] = a[2] * b[0] - a[0] * b[2];
    out[2] = a[0] * b[1] - a[1] * b[0];
}

/// Column-major 4x4 multiply: out = a * b (b applied first, then a).
static void nh3d_m4mul(const float *a, const float *b, float *out) {
    for (int c = 0; c < 4; c++) {
        for (int r = 0; r < 4; r++) {
            float s = 0.0f;
            for (int k = 0; k < 4; k++) s += a[k * 4 + r] * b[c * 4 + k];
            out[c * 4 + r] = s;
        }
    }
}

/// Builds the light view-proj into out[16] (column-major):
/// look_at(eye = L*D, origin, +Y up) * WebGPU-style ortho projection. The
/// ortho maps eye-z in [-far, -near] to NDC-z in [0, 1] (m[10] = -1/(far-near),
/// m[14] = -near/(far-near)), matching the Depth32Float stored range - NOT the
/// GL-style [-1,1] mapping of runtime/math3d.blood mat4_ortho (that would put
/// half the covered volume at negative NDC-z, which the depth buffer clips).
/// Post-round-100 configurability: L and the volume come from the module
/// state (g_3d_shl_light / g_3d_shl_half / g_3d_shl_near / g_3d_shl_far), which
/// INITIALIZES to the round-100 constants - consumers that never call
/// nh3d_shadow_set_light / nh3d_shadow_set_volume get the byte-identical
/// matrix they had before (g_3d_shl_light[0] initializes to the documented
/// default direction).
/// Round-104: the eye distance comes from g_3d_shl_eye (DEFAULT =
/// NH3D_SHADOW_EYE_DIST, byte-neutral for consumers that never call
/// nh3d_shadow_set_eye_dist) - the same single-source-of-truth pattern.
/// ROUND 108 (multi-light slots): the builder is SLOT-PARAMETERIZED - it reads
/// the NAMED slot's state (one source of truth per light). nh3d_shadow_viewproj
/// remains the slot-0 wrapper (byte-neutral for every pre-existing consumer).
static void nh3d_shadow_viewproj_at(int slot, float *out) {
    float L[3], f[3], s[3], u[3], eye[3], V[16], P[16];
    nh3d_v3norm(g_3d_shl_light[slot], L);
    eye[0] = L[0] * g_3d_shl_eye[slot];
    eye[1] = L[1] * g_3d_shl_eye[slot];
    eye[2] = L[2] * g_3d_shl_eye[slot];
    // View basis mirroring runtime/math3d.blood mat4_look_at: f points from
    // eye toward the target (origin), so f = -L; s = normalize(cross(f, up));
    // u = cross(s, f) (unit by construction: s and f are orthonormal).
    f[0] = -L[0]; f[1] = -L[1]; f[2] = -L[2];
    float up[3] = { 0.0f, 1.0f, 0.0f };
    nh3d_v3cross(f, up, s);
    nh3d_v3norm(s, s);
    nh3d_v3cross(s, f, u);
    V[0] = s[0]; V[1] = u[0]; V[2] = -f[0]; V[3] = 0.0f;
    V[4] = s[1]; V[5] = u[1]; V[6] = -f[1]; V[7] = 0.0f;
    V[8] = s[2]; V[9] = u[2]; V[10] = -f[2]; V[11] = 0.0f;
    V[12] = -nh3d_v3dot(s, eye); V[13] = -nh3d_v3dot(u, eye); V[14] = nh3d_v3dot(f, eye); V[15] = 1.0f;
    // Ortho projection (WebGPU-style z): symmetric about the light axis.
    // Volume from the NAMED slot's configured state (defaults = the round-100 macros).
    memset(P, 0, 16 * sizeof(float));
    P[0] = 1.0f / g_3d_shl_half[slot];                       // 2/(r-l) with l=-R, r=R
    P[5] = 1.0f / g_3d_shl_half[slot];                       // 2/(t-b)
    P[10] = -1.0f / (g_3d_shl_far[slot] - g_3d_shl_near[slot]);
    P[14] = -g_3d_shl_near[slot] / (g_3d_shl_far[slot] - g_3d_shl_near[slot]);
    P[15] = 1.0f;
    nh3d_m4mul(P, V, out);
}



// Round-100 shadow-render vertex shader: transforms world positions by the
// light view-proj. VERTEX-ONLY (no fragment stage) - the pass is depth-only.
// Pre-verified on real Metal (see the section note above).
static const char kShadowWgsl[] =
    "struct VsIn { @location(0) pos: vec3f };\n"
    "struct LVP { m: mat4x4f };\n"
    "@group(0) @binding(0) var<uniform> lvp: LVP;\n"
    "@vertex fn vs_shadow(i: VsIn) -> @builtin(position) vec4f {\n"
    "    return lvp.m * vec4f(i.pos, 1.0);\n"
    "}\n";

/// Round 100: lazy one-time setup of the light-POV shadow resources (texture,
/// view, Less comparison sampler, uniform buffer, bind group layout/pipeline/
/// bind group). CORE variant: assumes the nh3d_ensure preconditions hold and
/// NEVER re-enters nh3d_ensure (nh3d_ensure calls this on its critical path
/// for the Phase-C coupling - no recursion). Idempotent; returns 0 only when
/// a resource creation failed (g_3d_sh_failed then remembers it so repeated
/// probes never retry-spam wgpuDeviceCreate* calls). g_3d_sh_ready is set
/// LAST so a partial failure can never expose a half-built state.
/// PRECONDITION: nh3d_ensure(h) succeeded (same host dimensions/conventions
/// as the core init; one renderer per process). The shadow lane does NOT
/// depend on the scene color target's CONTENT - only on the host being
/// initialized.
static int nh3d_shadow_ensure_core(const Nh3dHost *h) {
    if (g_3d_sh_ready) return 1;
    if (g_3d_sh_failed) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    // Post-round-104: the extent comes from g_3d_sh_res (module state;
    // NH3D_SHADOW_RES by default - byte-neutral for consumers that never call
    // nh3d_shadow_set_resolution). A pre-creation set_resolution records the
    // desired extent here; a live resize recreates the texture instead.
    td.size = (WGPUExtent3D){ .width = g_3d_sh_res, .height = g_3d_sh_res, .depthOrArrayLayers = 1 };
    td.format = WGPUTextureFormat_Depth32Float;
    // Same usage triple as the scene depth texture (R98/R99 sanctioned bits):
    // RenderAttachment for the depth-only pass, TextureBinding for the
    // round-100 Phase-B comparison sampling, CopySrc for nh3d_shadow_readback.
    td.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_TextureBinding | WGPUTextureUsage_CopySrc;
    g_3d_shtex = wgpuDeviceCreateTexture(h->device, &td);
    if (g_3d_shtex == NULL) { g_3d_sh_failed = 1; return 0; }
    g_3d_shview = wgpuTextureCreateView(g_3d_shtex, NULL);
    // CREATION-TIME CLEAR TO 1.0 (all-lit): a shadow map that has never been
    // rendered reads fully LIT, so consumers that draw meshes WITHOUT
    // rendering a shadow map first see factor 1.0 everywhere (ref <= 0.998 <
    // stored 1.0 under Less) and byte-identical pre-round-100 output - the
    // Phase-C modulation is behavior-neutral until a shadow map is rendered.
    WGPUCommandEncoderDescriptor cedc = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder encc = wgpuDeviceCreateCommandEncoder(h->device, &cedc);
    WGPURenderPassDepthStencilAttachment dsac = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsac.view = g_3d_shview;
    dsac.depthLoadOp = WGPULoadOp_Clear;
    dsac.depthStoreOp = WGPUStoreOp_Store;
    dsac.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpdc = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpdc.colorAttachmentCount = 0;
    rpdc.depthStencilAttachment = &dsac;
    WGPURenderPassEncoder rpc = wgpuCommandEncoderBeginRenderPass(encc, &rpdc);
    wgpuRenderPassEncoderEnd(rpc);
    WGPUCommandBufferDescriptor cbdc = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmdc = wgpuCommandEncoderFinish(encc, &cbdc);
    wgpuQueueSubmit(h->queue, 1, &cmdc);
    // Less comparison sampler (shared by the Phase-B viz pass AND the Phase-C
    // main pipeline's bind group). NOTE: the vendored v29 WGPUSamplerDescriptor
    // carries NO `comparison` bool field - the comparison-ness derives from
    // compare != Undefined (probed on real Metal: this creates a working
    // sampler_comparison binding).
    WGPUSamplerDescriptor sdp = WGPU_SAMPLER_DESCRIPTOR_INIT;
    sdp.minFilter = WGPUFilterMode_Nearest;
    sdp.magFilter = WGPUFilterMode_Nearest;
    sdp.compare = WGPUCompareFunction_Less;
    g_3d_svsamp = wgpuDeviceCreateSampler(h->device, &sdp);
    if (g_3d_svsamp == NULL) { g_3d_sh_failed = 1; return 0; }
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = 64;   // mat4x4f only (no light/ambient fields - shadows are unlit)
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_shub = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_shub == NULL) { g_3d_sh_failed = 1; return 0; }
    WGPUBindGroupLayoutEntry be = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = &be; bld.entryCount = 1;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    // Round 108: store the layout so slot 1's ensure can build its render bind
    // group with the SAME layout (the additive one-liner pattern of the
    // round-104 layout stores).
    g_3d_sh_rlay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kShadowWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL) { g_3d_sh_failed = 1; return 0; }
    // Vertex layout: position only (location 0) from the 32-byte mesh stride -
    // the SAME vertex streams the main pipeline consumes (nrm/uv slots simply
    // go unread by this shader).
    WGPUVertexAttribute va = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 1; vbl.attributes = &va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_shadow");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    // Stencil explicitly disabled (same pattern as the main pipeline: the
    // INIT defaults can conflict with depth-only formats).
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-shadow-pipeline");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = NULL;   // depth-only pipeline (fragment-less; verified on real Metal)
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    // Cull/facing match the main pass so shadow casters keep their facing
    // convention (front faces visible from the light are the casters).
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    rpd.depthStencil = &dss;
    g_3d_shpipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_shpipe == NULL) { g_3d_sh_failed = 1; return 0; }
    WGPUBindGroupEntry ge = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_shub, .offset = 0, .size = 64 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = &ge; bgd.entryCount = 1;
    g_3d_shbg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_shbg == NULL) { g_3d_sh_failed = 1; return 0; }
    g_3d_sh_ready = 1;
    return 1;
}

/// Round 100: external-entry wrapper around nh3d_shadow_ensure_core (the caps
/// probe / shadow render / readback / viz paths). Ensures the core first,
/// then builds the shadow resources; the core itself never re-enters this
/// function (no recursion with nh3d_ensure).
static int nh3d_shadow_ensure(const Nh3dHost *h) {
    if (g_3d_sh_ready) return 1;
    if (g_3d_sh_failed) return 0;
    if (!nh3d_ensure(h)) return 0;
    return nh3d_shadow_ensure_core(h);
}

/// Round 108 (multi-light slots): lazy one-time setup of SLOT 1's dedicated
/// shadow resources (texture + view at the CURRENT shared resolution,
/// creation-time all-lit clear, DEDICATED 64B lvp uniform, render bind group
/// on the SHARED layout). ISOLATION (the R98/R103 precedent): called ONLY from
/// the indexed entries (render_at / readback_at / viz_at / viz_pcf_at /
/// draw_mesh_list_at with slot 1); a creation failure is remembered in
/// g_3d_sh1_failed so repeated calls never retry-spam, and it fails closed
/// WITHIN the calling indexed entry - the slot-0 lane and every un-indexed
/// entry are untouched. PRECONDITION: the slot-0 core is live (g_3d_sh_ready -
/// nh3d_ensure ran first in every caller), so the shared pipeline/sampler/
/// layout exist; the core never re-enters this function (no recursion).
static int nh3d_shadow_ensure_slot1(const Nh3dHost *h) {
    if (g_3d_sh1_ready) return 1;
    if (g_3d_sh1_failed) return 0;
    if (!g_3d_sh_ready || g_3d_shpipe == NULL || g_3d_svsamp == NULL || g_3d_sh_rlay == NULL) return 0;
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    // Same extent source as slot 0 (the SHARED resolution state) and the SAME
    // format+usage triple (the cap-bit decision: no new SHAPE).
    td.size = (WGPUExtent3D){ .width = g_3d_sh_res, .height = g_3d_sh_res, .depthOrArrayLayers = 1 };
    td.format = WGPUTextureFormat_Depth32Float;
    td.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_TextureBinding | WGPUTextureUsage_CopySrc;
    g_3d_shtex1 = wgpuDeviceCreateTexture(h->device, &td);
    if (g_3d_shtex1 == NULL) { g_3d_sh1_failed = 1; return 0; }
    g_3d_shview1 = wgpuTextureCreateView(g_3d_shtex1, NULL);
    if (g_3d_shview1 == NULL) { g_3d_sh1_failed = 1; return 0; }
    // Creation-time all-lit clear (mirrors slot 0's policy exactly).
    WGPUCommandEncoderDescriptor cedc = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder encc = wgpuDeviceCreateCommandEncoder(h->device, &cedc);
    if (encc == NULL) { g_3d_sh1_failed = 1; return 0; }
    WGPURenderPassDepthStencilAttachment dsac = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsac.view = g_3d_shview1;
    dsac.depthLoadOp = WGPULoadOp_Clear;
    dsac.depthStoreOp = WGPUStoreOp_Store;
    dsac.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpdc = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpdc.colorAttachmentCount = 0;
    rpdc.depthStencilAttachment = &dsac;
    WGPURenderPassEncoder rpc = wgpuCommandEncoderBeginRenderPass(encc, &rpdc);
    wgpuRenderPassEncoderEnd(rpc);
    WGPUCommandBufferDescriptor cbdc = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmdc = wgpuCommandEncoderFinish(encc, &cbdc);
    if (cmdc == NULL) { g_3d_sh1_failed = 1; return 0; }
    wgpuQueueSubmit(h->queue, 1, &cmdc);
    // DEDICATED uniform + render bind group (the R103 cross-lane-reuse lesson:
    // slot 1 never shares slot 0's buffers).
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = 64;
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_shub1 = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_shub1 == NULL) { g_3d_sh1_failed = 1; return 0; }
    WGPUBindGroupEntry ge = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_shub1, .offset = 0, .size = 64 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_sh_rlay; bgd.entries = &ge; bgd.entryCount = 1;
    g_3d_shbg1 = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_shbg1 == NULL) { g_3d_sh1_failed = 1; return 0; }
    g_3d_sh1_ready = 1;
    return 1;
}

int nh3d_shadow_render(const Nh3dHost *h, const float *verts, uint64_t nv,
                       const uint16_t *idx, uint64_t ni,
                       const uint64_t *vert_off, const uint64_t *vert_n,
                       const uint64_t *idx_off, const uint64_t *idx_n,
                       uint64_t nmesh, int clear_first) {
    // Round 108: the slot-0 wrapper over nh3d_shadow_render_at (the former
    // singleton behavior - byte-neutral for every existing consumer).
    return nh3d_shadow_render_at(h, verts, nv, idx, ni, vert_off, vert_n,
                                 idx_off, idx_n, nmesh, clear_first, 0);
}

/// Round 108 (multi-light slots): render the mesh-list streams into ONE slot's
/// shadow target from THAT slot's light POV. Identical contract to
/// nh3d_shadow_render except the slot parameter (out-of-range slot refused
/// closed BEFORE any GPU work; slot 1's resources are created lazily here on
/// first use, failing closed within this entry). The per-mesh sub-range copies
/// land in the SAME core vertex/index buffers (queue-ordered reuse, documented
/// on nh3d_shadow_render).
int nh3d_shadow_render_at(const Nh3dHost *h, const float *verts, uint64_t nv,
                          const uint16_t *idx, uint64_t ni,
                          const uint64_t *vert_off, const uint64_t *vert_n,
                          const uint64_t *idx_off, const uint64_t *idx_n,
                          uint64_t nmesh, int clear_first, int slot) {
    // Fail-closed descriptor validation BEFORE any GPU work (identical checks
    // to nh3d_draw_mesh_list; subtraction guards run only after offset <=
    // length checks, so no underflow).
    if (h == NULL || verts == NULL || idx == NULL) return 1;
    if (vert_off == NULL || vert_n == NULL || idx_off == NULL || idx_n == NULL) return 1;
    if (nmesh == 0 || nmesh > NH3D_MAX_LIST_MESHES) return 1;
    // Round 108: slot validation BEFORE any GPU work (fail closed).
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    uint64_t i = 0;
    while (i < nmesh) {
        if (vert_n[i] == 0 || vert_n[i] > MESH3D_MAX_VERTS) return 1;
        if (vert_off[i] > nv || vert_n[i] > nv - vert_off[i]) return 1;
        if (idx_n[i] == 0 || idx_n[i] > MESH3D_MAX_IDX) return 1;
        if (idx_off[i] > ni || idx_n[i] > ni - idx_off[i]) return 1;
        i = i + 1;
    }
    if (!nh3d_ensure(h)) return 1;
    if (slot == 0) {
        if (!nh3d_shadow_ensure(h)) return 1;
    } else {
        if (!nh3d_shadow_ensure_slot1(h)) return 1;
    }
    // Light view-proj from the NAMED slot's state (callers never supply it).
    // Written once per call; identical for every mesh. Round 108: the DEDICATED
    // per-slot uniform buffer (the R103 cross-lane-reuse lesson).
    float vp[16];
    nh3d_shadow_viewproj_at(slot, vp);
    WGPUBuffer sub = (slot == 0) ? g_3d_shub : g_3d_shub1;
    WGPUBindGroup sbg = (slot == 0) ? g_3d_shbg : g_3d_shbg1;
    WGPUTextureView sview = (slot == 0) ? g_3d_shview : g_3d_shview1;
    wgpuQueueWriteBuffer(h->queue, sub, 0, vp, 64u);
    // One submit per mesh through the depth-only pass (queue-ordered, same
    // shape as nh3d_draw_mesh_list). The per-mesh sub-range copies land in
    // the SHARED core vertex/index buffers - safe under queue ordering for
    // any interleave with main-pipeline draws (documented in the header).
    i = 0;
    while (i < nmesh) {
        wgpuQueueWriteBuffer(h->queue, g_3d_vbuf, 0, verts + vert_off[i] * 8, (size_t)(vert_n[i] * 32));
        wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx + idx_off[i], (size_t)(idx_n[i] * 2));
        WGPULoadOp dlop = (i == 0 && clear_first) ? WGPULoadOp_Clear : WGPULoadOp_Load;
        WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
        WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
        dsa.view = sview;
        dsa.depthLoadOp = dlop;
        dsa.depthStoreOp = WGPUStoreOp_Store;
        dsa.depthClearValue = 1.0f;
        WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd.colorAttachmentCount = 0;      // depth-only pass (verified on real Metal)
        rpd.colorAttachments = NULL;
        rpd.depthStencilAttachment = &dsa;
        WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
        wgpuRenderPassEncoderSetPipeline(rp, g_3d_shpipe);
        wgpuRenderPassEncoderSetBindGroup(rp, 0, sbg, 0, NULL);
        wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(idx_n[i] * 2));
        wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_vbuf, 0, (size_t)(vert_n[i] * 32));
        wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)idx_n[i], 1, 0, 0, 0);
        wgpuRenderPassEncoderEnd(rp);
        WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
        wgpuQueueSubmit(h->queue, 1, &cmd);
        i = i + 1;
    }
    return 0;
}

/// Round 100: lazy one-time setup of a slot's shadow-readback staging buffer
/// (MAP_READ|COPY_DST, sized from the SHADOW texture's dimensions with
/// bytesPerRow rounded up to NH3D_COPY_BYTES_PER_ROW_ALIGN). Mirrors
/// nh3d_dreadback_ensure exactly; idempotent; the ready flag set LAST.
/// ROUND 108 (multi-light slots): SLOT-AWARE - each slot gets a DEDICATED
/// staging buffer (the R103 cross-lane-reuse lesson); the resolution is SHARED
/// (g_3d_sh_res), so both lanes size identically, and the resize path resets
/// BOTH lanes.
static int nh3d_shr_ensure_at(const Nh3dHost *h, int slot) {
    if (slot == 0) {
        if (g_3d_shr_ready) return 1;
        if (!nh3d_ensure(h)) return 0;
        if (g_3d_shtex == NULL) return 0;
    } else {
        if (g_3d_shr1_ready) return 1;
        if (!nh3d_shadow_ensure_slot1(h)) return 0;
        if (g_3d_shtex1 == NULL) return 0;
    }
    // Post-round-104: sized from g_3d_sh_res (the CURRENT SHARED resolution);
    // the resize setter RESETS this lane so a later ensure always matches the
    // live texture's extent.
    uint32_t bpr = ((g_3d_sh_res * 4u + NH3D_COPY_BYTES_PER_ROW_ALIGN - 1u) / NH3D_COPY_BYTES_PER_ROW_ALIGN) * NH3D_COPY_BYTES_PER_ROW_ALIGN;
    uint64_t size = (uint64_t)bpr * (uint64_t)g_3d_sh_res;
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = size;
    bd.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_MapRead;
    if (slot == 0) {
        g_3d_shrb = wgpuDeviceCreateBuffer(h->device, &bd);
        if (g_3d_shrb == NULL) return 0;
        g_3d_shr_bpr = bpr;
        g_3d_shr_size = size;
        g_3d_shr_ready = 1;
    } else {
        g_3d_shrb1 = wgpuDeviceCreateBuffer(h->device, &bd);
        if (g_3d_shrb1 == NULL) return 0;
        g_3d_shr1_bpr = bpr;
        g_3d_shr1_size = size;
        g_3d_shr1_ready = 1;
    }
    return 1;
}

int nh3d_shadow_readback(const Nh3dHost *h, float *out, uint64_t max_samples) {
    // Round 108: the slot-0 wrapper over nh3d_shadow_readback_at (the former
    // singleton behavior - byte-neutral for every existing consumer).
    return nh3d_shadow_readback_at(h, out, max_samples, 0);
}

/// Round 108 (multi-light slots): copy ONE slot's shadow texture into ITS OWN
/// staging buffer. Identical contract to nh3d_shadow_readback except the slot
/// parameter (out-of-range slot refused closed with the readback form's failure
/// code 0 - no mutation). Each slot's staging buffer is DEDICATED and sized
/// from the SHARED resolution; the resize path resets BOTH lanes.
int nh3d_shadow_readback_at(const Nh3dHost *h, float *out, uint64_t max_samples,
                            int slot) {
    // Fail-closed refusals BEFORE any GPU work (same forms as
    // nh3d_depth_readback; return form: 0 = failure/refusal, positive =
    // samples written).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 0;
    if (out == NULL || max_samples == 0) return 0;
    // Round 108: slot validation BEFORE any GPU work (fail closed).
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 0;
    // Post-round-104: the sample count derives from g_3d_sh_res (the CURRENT
    // SHARED resolution), matching the staging buffer's ensure-time sizing.
    uint64_t total = (uint64_t)g_3d_sh_res * (uint64_t)g_3d_sh_res;
    if (total > 0x7FFFFFFFu) return 0;
    if (slot == 0) {
        if (!nh3d_shadow_ensure(h)) return 0;
    } else {
        if (!nh3d_ensure(h)) return 0;
        if (!nh3d_shadow_ensure_slot1(h)) return 0;
    }
    if (!nh3d_shr_ensure_at(h, slot)) return 0;
    WGPUTexture stex = (slot == 0) ? g_3d_shtex : g_3d_shtex1;
    WGPUBuffer srb = (slot == 0) ? g_3d_shrb : g_3d_shrb1;
    uint32_t sbpr = (slot == 0) ? g_3d_shr_bpr : g_3d_shr1_bpr;
    uint64_t ssize = (slot == 0) ? g_3d_shr_size : g_3d_shr1_size;
    uint64_t n = max_samples < total ? max_samples : total;
    // COPY GEOMETRY: always the FULL shadow texture (mip 0, origin 0, default
    // aspect, full extent), row-major into the staging buffer with the
    // 256-aligned bytesPerRow computed at ensure time. max_samples only
    // truncates what is exposed below.
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 0;
    WGPUTexelCopyTextureInfo src = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
    src.texture = stex;
    src.mipLevel = 0;
    src.origin = (WGPUOrigin3D){ 0, 0, 0 };
    WGPUTexelCopyBufferInfo dst = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
    dst.buffer = srb;
    dst.layout.offset = 0;
    dst.layout.bytesPerRow = sbpr;
    dst.layout.rowsPerImage = g_3d_sh_res;
    WGPUExtent3D extent = { .width = g_3d_sh_res, .height = g_3d_sh_res, .depthOrArrayLayers = 1 };
    wgpuCommandEncoderCopyTextureToBuffer(enc, &src, &dst, &extent);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    if (cmd == NULL) return 0;
    wgpuQueueSubmit(h->queue, 1, &cmd);
    // MAP AFTER SUBMIT + one blocking DevicePoll resolving copy AND map (the
    // R99 ordering; both abort-trap classes - unmapped-buffer reads and
    // submit-over-mapped - are avoided by construction, documented there).
    WGPUBufferMapCallbackInfo mi = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
    mi.mode = WGPUCallbackMode_AllowSpontaneous;
    mi.callback = nh3d_dmap_cb;
    wgpuBufferMapAsync(srb, WGPUMapMode_Read, 0, (size_t)ssize, mi);
    wgpuDevicePoll(h->device, WGPU_TRUE, NULL);
    const float *mapped = (const float *)wgpuBufferGetMappedRange(srb, 0, (size_t)ssize);
    if (mapped == NULL) { wgpuBufferUnmap(srb); return 0; }
    memcpy(out, mapped, (size_t)n * sizeof(float));
    wgpuBufferUnmap(srb);
    return (int)n;
}

// ---- U2 GPU shadow map (round 100 Phase B): comparison-sampling viz --------
// See render3d_common.h nh3d_shadow_viz for the sign-off contract. The WGSL
// was pre-verified on macOS arm64 / wgpu-native v29 BEFORE shipping (the
// house abort trap): textureSampleCompare on texture_depth_2d returns f32
// under naga v29 - NOT the legacy vec4f(d,d,d,1) (a vec4-form variant fails
// to compile with "invalid field accessor 'x'", probed directly) - and the
// light-ward bias form below compiles and behaves identically to the unbiased
// form on real Metal. Additive: samples the shadow texture read-only and
// writes scene COLOR only.

static const char kShadowVizWgsl[] =
    "struct VsIn { @location(0) sp: vec2f, @location(1) uv: vec2f, @location(2) rz: f32 };\n"
    "struct VsOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) rz: f32 };\n"
    // Round-104: the comparison bias reads from the shared BiasU uniform
    // (binding 2) instead of the baked 0.002 literal - DEFAULT module state
    // IS 0.002, byte-neutral for consumers that never call nh3d_shadow_set_bias.
    "struct BiasU { bias: f32 };\n"
    "@group(0) @binding(0) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(1) var csamp: sampler_comparison;\n"
    "@group(0) @binding(2) var<uniform> biasu: BiasU;\n"
    "@vertex fn vs_sviz(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.pos = vec4f(i.sp, 0.0, 1.0);\n"
    "    o.uv = i.uv;\n"
    "    o.rz = i.rz;\n"
    "    return o;\n"
    "}\n"
    // Light-ward constant bias (documented calibration in the header): a
    // surface comparing against its OWN recorded depth reads LIT (no
    // self-shadow acne) while real shadows stay shadowed. f32 semantics
    // verified on real Metal (naga v29).
    "@fragment fn fs_sviz(i: VsOut) -> @location(0) vec4f {\n"
    "    let f = textureSampleCompare(shadow_tex, csamp, i.uv, i.rz - biasu.bias);\n"
    "    return vec4f(f, f, f, 1.0);\n"
    "}\n";

/// Round 100 Phase B: lazy one-time setup of the viz resources (max-sized
/// quad buffer, Less comparison sampler, bind group layout/pipeline/bind
/// group). Idempotent; g_3d_sv_ready set LAST so a partial failure can never
/// expose a half-built state. PRECONDITION: nh3d_ensure + nh3d_shadow_ensure
/// succeeded (the bind group binds the shadow texture view).
static int nh3d_sviz_ensure(const Nh3dHost *h) {
    if (g_3d_sv_ready) return 1;
    if (!nh3d_ensure(h)) return 0;
    if (!nh3d_shadow_ensure(h)) return 0;
    if (h->scene_view == NULL || g_3d_shview == NULL) return 0;
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = (uint64_t)NH3D_MAX_SHADOW_PROBES * 6u * 5u * sizeof(float);
    bd.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
    g_3d_svqb = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_svqb == NULL) return 0;
    // Round-104: the shared BiasU buffer must exist before the bind group
    // references it (fail closed on creation failure - same class as above).
    if (!nh3d_biasub_ensure(h)) return 0;
    // The Less comparison sampler (g_3d_svsamp) is created by
    // nh3d_shadow_ensure_core and shared with the Phase-C main pipeline.
    WGPUBindGroupLayoutEntry be[3];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    // Round-104 binding 2: the shared BiasU uniform (fragment-only).
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 3;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    // Post-round-104: store the layout for the resize path's bind-group
    // rebuild (g_3d_svbg captures g_3d_shview at binding 0).
    g_3d_sv_blay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kShadowVizWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL) return 0;
    // Vertex layout: sp vec2f @0, uv vec2f @8, rz f32 @16 - stride 20.
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 8, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32, .offset = 16, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 20; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_sviz");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    // BGRA8Unorm matches the scene target on all current hosts (same
    // convention as the R98 depth-sample pipeline).
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_sviz");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-shadow-viz-pipeline");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    // No depth-stencil state (samples only) and no culling (screen-space quads).
    rpd.primitive.cullMode = WGPUCullMode_None;
    g_3d_svpipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_svpipe == NULL) return 0;
    WGPUBindGroupEntry ge[3];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .textureView = g_3d_shview };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .sampler = g_3d_svsamp };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 3;
    g_3d_svbg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_svbg == NULL) return 0;
    g_3d_sv_ready = 1;
    return 1;
}

int nh3d_shadow_viz(const Nh3dHost *h, const float *probes, uint64_t nprobes,
                    const float *view_proj) {
    // Round 108: the slot-0 wrapper over nh3d_shadow_viz_at (the former
    // singleton behavior - byte-neutral for every existing consumer).
    return nh3d_shadow_viz_at(h, probes, nprobes, view_proj, 0);
}

/// Round 108 (multi-light slots): comparison-sampling visualization of ONE
/// slot's shadow map. Identical contract to nh3d_shadow_viz except the slot
/// parameter (out-of-range slot refused closed BEFORE any GPU work; scene
/// target untouched): probe transforms use the NAMED slot's view-proj, the
/// comparison reference uses the NAMED slot's bias, and the pass draws through
/// a DEDICATED per-slot bind group capturing the NAMED slot's view (lazily
/// created on first indexed use via the resize rebind helper).
int nh3d_shadow_viz_at(const Nh3dHost *h, const float *probes, uint64_t nprobes,
                       const float *view_proj, int slot) {
    // Fail-closed refusals BEFORE any GPU work.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (h->scene_view == NULL) return 1;
    if (probes == NULL || view_proj == NULL) return 1;
    if (nprobes == 0 || nprobes > NH3D_MAX_SHADOW_PROBES) return 1;
    // Round 108: slot validation BEFORE any GPU work (fail closed).
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    if (!nh3d_sviz_ensure(h)) return 1;
    // Round 108: slot 1's resources + dedicated viz bind group (lazy).
    WGPUBindGroup sbg = g_3d_svbg;
    if (slot == 1) {
        if (!nh3d_shadow_ensure_slot1(h)) return 1;
        if (g_3d_svbg1 == NULL) g_3d_svbg1 = nh3d_rebind_sviz(h, g_3d_shview1);
        sbg = g_3d_svbg1;
        if (sbg == NULL) return 1;
    }
    // Round-104: upload the CURRENT comparison bias (the PCFP per-call pattern;
    // nh3d_sviz_ensure guarantees g_3d_biasub exists). Default = the round-100
    // baked 0.002 - byte-neutral for consumers that never call the setter.
    // ROUND 108: the NAMED slot's bias (slot 0 = the former default).
    float bu[2];
    bu[0] = g_3d_shl_bias[slot];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    // Light view-proj (single source of truth: the SAME matrix the shadow
    // pass uploaded - uv/rz derive from it through the identical transform
    // path the rasterizer uses, so CPU-side expectations and GPU-side
    // sampling agree up to float noise). ROUND 108: the NAMED slot's matrix.
    float lvp[16];
    nh3d_shadow_viewproj_at(slot, lvp);
    // Per-probe vertex data: screen-space quad corners (clip coords, w=1) +
    // light-space uv + comparison reference. Probes projecting outside the
    // main-view clip volume or the viewport are SKIPPED (documented).
    static float qv[NH3D_MAX_SHADOW_PROBES * 6 * 5];
    uint64_t drawn = 0;
    float Wf = (float)h->width;
    float Hf = (float)h->height;
    for (uint64_t i = 0; i < nprobes; i++) {
        float p[3] = { probes[i * 3u], probes[i * 3u + 1u], probes[i * 3u + 2u] };
        // Light-space sample data via the convention VP (ortho: w = 1).
        float lc[4];
        lc[0] = lvp[0] * p[0] + lvp[4] * p[1] + lvp[8] * p[2] + lvp[12];
        lc[1] = lvp[1] * p[0] + lvp[5] * p[1] + lvp[9] * p[2] + lvp[13];
        lc[2] = lvp[2] * p[0] + lvp[6] * p[1] + lvp[10] * p[2] + lvp[14];
        float u = lc[0] * 0.5f + 0.5f;
        float v = 0.5f - lc[1] * 0.5f;   // framebuffer row 0 / texture v 0 = TOP row
        float rz = lc[2];
        // Main-view screen position via the caller's view_proj.
        float sc[4];
        sc[0] = view_proj[0] * p[0] + view_proj[4] * p[1] + view_proj[8] * p[2] + view_proj[12];
        sc[1] = view_proj[1] * p[0] + view_proj[5] * p[1] + view_proj[9] * p[2] + view_proj[13];
        sc[2] = view_proj[2] * p[0] + view_proj[6] * p[1] + view_proj[10] * p[2] + view_proj[14];
        sc[3] = view_proj[3] * p[0] + view_proj[7] * p[1] + view_proj[11] * p[2] + view_proj[15];
        if (sc[3] <= 0.0f) continue;   // behind the camera / degenerate w
        float nx = sc[0] / sc[3];
        float ny = sc[1] / sc[3];
        if (nx < -1.0f || nx > 1.0f || ny < -1.0f || ny > 1.0f) continue;   // outside the frustum
        float pxf = (nx * 0.5f + 0.5f) * Wf;
        float pyf = (0.5f - ny * 0.5f) * Hf;
        if (pxf < 0.0f || pxf >= Wf || pyf < 0.0f || pyf >= Hf) continue;   // outside the viewport
        // 5x5-pixel quad centered on the probe's pixel (corners at pixel
        // boundaries floor-2 .. floor+3), converted to clip coords.
        int fx = (int)pxf;
        int fy = (int)pyf;
        float x0 = ((float)(fx - 2) / Wf) * 2.0f - 1.0f;
        float x1 = ((float)(fx + 3) / Wf) * 2.0f - 1.0f;
        float y0 = 1.0f - ((float)(fy - 2) / Hf) * 2.0f;
        float y1 = 1.0f - ((float)(fy + 3) / Hf) * 2.0f;
        float *q = qv + drawn * 30u;
        // Two CCW triangles covering [x0,x1] x [y1,y0] (y0 > y1: top edge).
        float verts6[6][5] = {
            { x0, y1, u, v, rz }, { x1, y1, u, v, rz }, { x1, y0, u, v, rz },
            { x0, y1, u, v, rz }, { x1, y0, u, v, rz }, { x0, y0, u, v, rz },
        };
        for (int k = 0; k < 6; k++) {
            for (int c = 0; c < 5; c++) q[k * 5u + (uint64_t)c] = verts6[k][c];
        }
        drawn = drawn + 1u;
    }
    // Skip the write entirely when every probe was skipped (a zero-byte
    // queue write is not worth risking on a validation edge); the draw below
    // then issues 0 vertices (a valid no-op).
    if (drawn > 0) {
        wgpuQueueWriteBuffer(h->queue, g_3d_svqb, 0, qv, (size_t)(drawn * 30u * sizeof(float)));
    }
    // Render pass: clear the scene target to black, draw the probe quads
    // (grayscale factor). No depth attachment - samples only.
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = WGPULoadOp_Clear;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_svpipe);
    // Round 108: the NAMED slot's dedicated bind group (slot 0 = g_3d_svbg).
    wgpuRenderPassEncoderSetBindGroup(rp, 0, sbg, 0, NULL);
    if (drawn > 0) {
        // Bind + draw only when at least one probe survived (the pipeline
        // requires its vertex buffer; a zero-vertex draw with no buffer set
        // would sit on a validation edge - the clear above already did the
        // pass's job for the all-skipped case).
        wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_svqb, 0, (size_t)(drawn * 30u * sizeof(float)));
        wgpuRenderPassEncoderDraw(rp, (uint32_t)(drawn * 6u), 1, 0, 0);
    }
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

// ---- Shadow light/volume configurability (post-round-100 follow-up) --------
// See render3d_common.h for the sign-off contracts (entries + INVALIDATION
// POLICY). Additive: the setters only change the CPU-side matrix inputs the
// view-proj builder already reads (state initialized to the round-100
// constants) plus an optional re-clear of the EXISTING shadow target - no new
// resource, usage, pipeline or shader shape (so no new capability bit and no
// new abort-trap exposure; the clear pass below is the same depth-only shape
// nh3d_shadow_ensure_core already runs at creation, verified on real Metal).

/// Round 109: clear ONE depth view to 1.0 (all-lit) - the invalidation pass
/// shape nh3d_shadow_clear_slot already runs, extracted as a helper for the
/// CASCADE extension below (the existing inline pass stays untouched -
/// additive-only discipline; the shape is the verified depth-only pass).
static int nh3d_clear_depth_view(const Nh3dHost *h, WGPUTextureView view) {
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = view;
    dsa.depthLoadOp = WGPULoadOp_Clear;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 0;      // depth-only pass (verified shape)
    rpd.colorAttachments = NULL;
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    if (cmd == NULL) return 1;
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

/// Post-round-100: clears a slot's LIVE shadow target to 1.0 (all-lit) - the
/// INVALIDATION step the setters share (documented policy: stale shadows
/// under a new light/volume are worse than all-lit, and all-lit is exactly
/// the documented pre-shadow-render state the round-100 creation-time clear
/// establishes). NO-OP (rc 0) when THAT slot's resources are not live yet -
/// the later creation-time clear covers that case. Kept separate from
/// nh3d_shadow_ensure_core so the creation path stays untouched
/// (additive-only discipline). The sticky failure flags are PER SLOT
/// (g_3d_sh_cfg_failed / g_3d_sh1_cfg_failed): a capturable clear failure
/// makes that slot's later clears report rc 1 without retry-spam; the setters
/// still apply their state update and report rc 1 (documented caveat).
/// ROUND 108 (multi-light slots): SLOT-PARAMETERIZED - clearing one slot's
/// target leaves every other slot's map bytes untouched (the per-slot
/// independence the check script verifies element-wise).
/// ROUND 109 (cascades): the slot's LIVE CASCADE textures clear too (same
/// policy extended to the new resources - stale cascades under a new
/// light/volume are worse than all-lit); the no-op gate above still applies
/// (cascade textures exist only when the slot core is live), and a cascade
/// clear failure reuses the slot's sticky flag.
static int nh3d_shadow_clear_slot(const Nh3dHost *h, int slot) {
    WGPUTextureView tview;
    int *failed_flag;
    if (slot == 0) {
        if (!g_3d_sh_ready || g_3d_shview == NULL) return 0;
        failed_flag = &g_3d_sh_cfg_failed;
        tview = g_3d_shview;
    } else {
        if (!g_3d_sh1_ready || g_3d_shview1 == NULL) return 0;
        failed_flag = &g_3d_sh1_cfg_failed;
        tview = g_3d_shview1;
    }
    if (*failed_flag) return 1;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) { *failed_flag = 1; return 1; }
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = tview;
    dsa.depthLoadOp = WGPULoadOp_Clear;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 0;      // depth-only pass (verified shape)
    rpd.colorAttachments = NULL;
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    if (cmd == NULL) { *failed_flag = 1; return 1; }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    // ROUND 109: the slot's live cascade textures clear with the same policy
    // (the main-texture clear above already landed; a cascade clear failure
    // reports through the SAME per-slot sticky flag).
    if (g_3d_casc_ready[slot]) {
        for (int r = 0; r < NH3D_CASCADE_RANGES; r++) {
            if (g_3d_shviewc[slot][r] == NULL) continue;
            if (nh3d_clear_depth_view(h, g_3d_shviewc[slot][r]) != 0) {
                *failed_flag = 1;
                return 1;
            }
        }
    }
    return 0;
}

int nh3d_shadow_set_light(const Nh3dHost *h, const float *dir) {
    // Round 108: the slot-0 wrapper over nh3d_shadow_set_light_at (the former
    // singleton behavior - byte-neutral for every existing consumer).
    return nh3d_shadow_set_light_at(h, dir, 0);
}

/// Round 108 (multi-light slots): configure the SHADOW LIGHT direction of ONE
/// slot. Identical contract to nh3d_shadow_set_light except the slot parameter:
/// an out-of-range slot is refused closed BEFORE any state mutation or GPU work
/// (rc 1, NO slot's state touched, no clear). On success the NAMED slot's
/// target clears to all-lit when ITS resources are live (per-slot invalidation
/// policy); every other slot's map is untouched.
int nh3d_shadow_set_light_at(const Nh3dHost *h, const float *dir, int slot) {
    // Fail-closed validation BEFORE any state mutation or GPU work: a refusal
    // leaves the module state byte-identical (verified element-wise in
    // scripts/host-depth-check.sh) and touches no resource.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (dir == NULL) return 1;
    // Round 108: slot validation BEFORE any mutation (fail closed).
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    // Non-finite components would poison the normalization (inf/inf -> NaN;
    // huge finite components can overflow the sum-of-squares to inf); reject
    // them closed before dividing.
    if (!isfinite(dir[0]) || !isfinite(dir[1]) || !isfinite(dir[2])) return 1;
    float n = sqrtf(dir[0] * dir[0] + dir[1] * dir[1] + dir[2] * dir[2]);
    // Zero-length refuses closed; !(n > 0) also catches a NaN norm
    // defensively, and the isfinite guard catches sum-of-squares overflow.
    if (!(n > 0.0f) || !isfinite(n)) return 1;
    g_3d_shl_light[slot][0] = dir[0] / n;
    g_3d_shl_light[slot][1] = dir[1] / n;
    g_3d_shl_light[slot][2] = dir[2] / n;
    // INVALIDATION POLICY (documented): a successful set clears the NAMED
    // slot's target to all-lit when ITS resources are live; a pre-creation set
    // needs no work (the creation-time clear covers it). Any successful set
    // clears even when the value equals the current one (predictable full
    // reset). ROUND 108: per-slot - other slots' maps are untouched.
    if (nh3d_shadow_clear_slot(h, slot) != 0) return 1;
    return 0;
}

int nh3d_shadow_set_volume(const Nh3dHost *h, float half_extent,
                           float z_near, float z_far) {
    // Round 108: the slot-0 wrapper over nh3d_shadow_set_volume_at (the former
    // singleton behavior - byte-neutral for every existing consumer).
    return nh3d_shadow_set_volume_at(h, half_extent, z_near, z_far, 0);
}

/// Round 108 (multi-light slots): configure the ORTHOGRAPHIC light volume of
/// ONE slot. Identical contract to nh3d_shadow_set_volume except the slot
/// parameter (out-of-range slot refused closed BEFORE any mutation). Per-slot
/// invalidation: only the NAMED slot's target clears on success.
int nh3d_shadow_set_volume_at(const Nh3dHost *h, float half_extent,
                              float z_near, float z_far, int slot) {
    // Fail-closed validation BEFORE any state mutation or GPU work (same
    // no-mutation guarantee as nh3d_shadow_set_light). Ordering: half > 0,
    // near >= 0, far > near (a zero near is mathematically valid - the ortho
    // maps eye-z [-far, 0] to NDC-z [0, 1] - so it is accepted).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    // Round 108: slot validation BEFORE any mutation (fail closed).
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    if (!isfinite(half_extent) || !(half_extent > 0.0f)) return 1;
    if (!isfinite(z_near) || !(z_near >= 0.0f)) return 1;
    if (!isfinite(z_far) || !(z_far > z_near)) return 1;
    g_3d_shl_half[slot] = half_extent;
    g_3d_shl_near[slot] = z_near;
    g_3d_shl_far[slot] = z_far;
    // Same invalidation policy as nh3d_shadow_set_light: a volume change
    // invalidates recorded depths exactly like a light change. ROUND 108:
    // per-slot - only the NAMED slot's target clears.
    if (nh3d_shadow_clear_slot(h, slot) != 0) return 1;
    return 0;
}

/// Post-round-103 state knob: configure the SHADOW COMPARISON BIAS (module
/// state; every textureSampleCompare reference in all four shadow-consuming
/// shaders subtracts it - cref = rz - bias). See render3d_common.h for the
/// full contract (semantics, validation domain, refusal forms). Fail-closed
/// validation BEFORE any state mutation or GPU work: a refusal leaves the
/// module state byte-identical and touches no resource (verified in
/// scripts/host-depth-check.sh section O). NO invalidation clear (documented,
/// mirroring the round-103 PCF-knob rationale): the bias changes how the
/// shadow map is CONSUMED, not its contents - there is nothing stale to clear.
int nh3d_shadow_set_bias(const Nh3dHost *h, float bias) {
    // Round 108: the slot-0 wrapper over nh3d_shadow_set_bias_at (the former
    // singleton behavior - byte-neutral for every existing consumer).
    return nh3d_shadow_set_bias_at(h, bias, 0);
}

/// Round 108 (multi-light slots): configure the SHADOW COMPARISON BIAS of ONE
/// slot. Identical contract to nh3d_shadow_set_bias except the slot parameter
/// (out-of-range slot refused closed BEFORE any mutation). NO invalidation
/// clear (consumption, not contents - per slot).
int nh3d_shadow_set_bias_at(const Nh3dHost *h, float bias, int slot) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    // Round 108: slot validation BEFORE any mutation (fail closed).
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    // Non-finite refused closed (the isfinite guard catches NaN/inf; the
    // domain comparisons then refuse outside [MIN, MAX] - NOT clamped, so a
    // bad caller value surfaces as rc 1 instead of a silently shifted
    // reference; house convention: predictability over cleverness).
    if (!isfinite(bias)) return 1;
    if (bias < NH3D_SHADOW_BIAS_MIN || bias > NH3D_SHADOW_BIAS_MAX) return 1;
    g_3d_shl_bias[slot] = bias;
    return 0;
}

/// Post-round-103 state knob: configure the SHADOW LIGHT EYE DISTANCE (module
/// state; the view-proj builder places the eye at L * dist). See
/// render3d_common.h for the full contract (volume-coverage interaction,
/// setter-composition answer, refusal forms). Fail-closed validation BEFORE
/// any state mutation or GPU work: a refusal leaves the module state
/// byte-identical and touches no resource. Domain: finite, > 0, AND strictly
/// between the CURRENT configured near/far planes - the origin-survives-clip
/// check (an eye at or beyond either plane puts even the world origin outside
/// the ortho volume; full scene coverage is the caller's contract documented
/// on the entry). INVALIDATION POLICY: same as nh3d_shadow_set_light /
/// nh3d_shadow_set_volume - moving the eye changes the projection, so a
/// successful set clears the live shadow target to all-lit (stale shadows
/// under a moved eye are worse than all-lit).
int nh3d_shadow_set_eye_dist(const Nh3dHost *h, float dist) {
    // Round 108: the slot-0 wrapper over nh3d_shadow_set_eye_dist_at (the
    // former singleton behavior - byte-neutral for every existing consumer).
    return nh3d_shadow_set_eye_dist_at(h, dist, 0);
}

/// Round 108 (multi-light slots): configure the SHADOW LIGHT EYE DISTANCE of
/// ONE slot. Identical contract to nh3d_shadow_set_eye_dist except the slot
/// parameter (out-of-range slot refused closed BEFORE any mutation). The
/// origin-survives-clip check validates against the NAMED slot's CURRENT
/// near/far (per-slot joint validity). Per-slot invalidation: only the NAMED
/// slot's target clears on success.
int nh3d_shadow_set_eye_dist_at(const Nh3dHost *h, float dist, int slot) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    // Round 108: slot validation BEFORE any mutation (fail closed).
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    if (!isfinite(dist) || !(dist > 0.0f)) return 1;
    // Strictly inside the NAMED slot's current volume: !(dist > near) also
    // catches a NaN near defensively (the volume setter guarantees a finite
    // near itself), and !(dist < far) refuses an eye beyond the far plane
    // (origin clipped).
    if (!(dist > g_3d_shl_near[slot]) || !(dist < g_3d_shl_far[slot])) return 1;
    g_3d_shl_eye[slot] = dist;
    if (nh3d_shadow_clear_slot(h, slot) != 0) return 1;
    return 0;
}

// ---- Shadow-map RESOLUTION configurability (post-round-104 follow-up) -------
// See render3d_common.h for the full contract (domain, pre-creation vs live
// semantics, rollback discipline, invalidation policy). The FIVE rebind
// helpers below (round 107 added the PBR main variant) mirror their lanes'
// ensure-time bind group entries EXACTLY
// (same bindings/resources/sizes) but read the CURRENT g_3d_shview - the
// duplication is the house additive-only pattern (the round-103 viz/viz-PCF
// probe-processing duplication precedent): the ensure functions stay untouched
// apart from the one-line layout store each gained. Each helper returns the
// new bind group or NULL (lane not live is checked by the CALLER via the ready
// flag, so a NULL from a called helper means creation failure - the caller
// fails closed and rolls back).

/// Post-round-104: rebuild the MAIN pipeline's bind group (g_3d_bg) capturing
/// `nview` - the NEW shadow view passed EXPLICITLY (NOT the g_3d_shview global:
/// the caller swaps the globals only AFTER every rebuild succeeds, so reading
/// the global here would capture the OLD view - the stale-handle trap family
/// this design exists to avoid; the first wiring had exactly that bug and the
/// check script's post-resize draw witness caught it as a real-Metal
/// "Texture has been destroyed" submit abort). Mirrors nh3d_ensure's ge[10]
/// exactly (round-134: binding 6 = the shared MatU uniform; Arc C part 11:
/// bindings 7/8/9 = the MR/OCC/EMI slot views read LIVE from the module state
/// - they are resolution-STABLE (never touched by the shadow-resolution path),
/// so the resize rebuild recaptures the CURRENT handles with NO new capture
/// sites joining the rebuild list).
// Arc C part 13: binding 2 reads the EFFECTIVE atlas sampler and bindings
// 11/12/13 the EFFECTIVE slot samplers (live reads - the same resolution-
// STABLE recapture shape as the slot views; a sampler setter's rebuild window
// lands through THIS helper unchanged).
static WGPUBindGroup nh3d_rebind_main(const Nh3dHost *h, WGPUTextureView nview) {
    if (!g_3d_ready || g_3d_main_blay == NULL) return NULL;
    if (g_3d_ubuf == NULL || h->atlas_view == NULL || h->sampler == NULL) return NULL;
    if (nview == NULL || g_3d_svsamp == NULL || g_3d_biasub == NULL || g_3d_matub == NULL) return NULL;
    // Arc C part 11: the slot views are NEVER NULL after nh3d_ensure's white
    // ensure (defense-in-depth check - a NULL here means core init was bypassed).
    if (g_3d_slot_mr_view == NULL || g_3d_slot_occ_view == NULL || g_3d_slot_emi_view == NULL) return NULL;
    WGPUBindGroupEntry ge[13];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = nview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    // Round-134 binding 6: the shared MatU material uniform (the resize path
    // rebuilds this group through the SAME helper - slot 1's dedicated main
    // group and every resize rebuild inherit the entry automatically).
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    // Arc C part 11 bindings 7/8/9: the CURRENT slot views (live read - the
    // setter swaps the globals BEFORE any rebuild, so a resize after a setter
    // recaptures the user textures; a resize before any setter recaptures the
    // white defaults).
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .textureView = g_3d_slot_mr_view };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .textureView = g_3d_slot_occ_view };
    ge[9] = (WGPUBindGroupEntry){ .binding = 9, .textureView = g_3d_slot_emi_view };
    // Arc C part 13: the EFFECTIVE slot samplers (live reads).
    ge[10] = (WGPUBindGroupEntry){ .binding = 11, .sampler = nh3d_eff_slot_samp(h, 0) };
    ge[11] = (WGPUBindGroupEntry){ .binding = 12, .sampler = nh3d_eff_slot_samp(h, 2) };
    ge[12] = (WGPUBindGroupEntry){ .binding = 13, .sampler = nh3d_eff_slot_samp(h, 3) };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_main_blay; bgd.entries = ge; bgd.entryCount = 13;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Post-round-104: rebuild the binary VIZ bind group (g_3d_svbg) capturing
/// `nview` (explicit - see nh3d_rebind_main's note). Mirrors nh3d_sviz_ensure's
/// ge[3] exactly.
static WGPUBindGroup nh3d_rebind_sviz(const Nh3dHost *h, WGPUTextureView nview) {
    if (!g_3d_sv_ready || g_3d_sv_blay == NULL) return NULL;
    if (nview == NULL || g_3d_svsamp == NULL || g_3d_biasub == NULL) return NULL;
    WGPUBindGroupEntry ge[3];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .textureView = nview };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .sampler = g_3d_svsamp };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_sv_blay; bgd.entries = ge; bgd.entryCount = 3;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Post-round-104: rebuild the PCF main pipeline's bind group (g_3d_pcfbg)
/// capturing `nview` (explicit - see nh3d_rebind_main's note). Mirrors
/// nh3d_pcf_ensure's ge[7] exactly.
static WGPUBindGroup nh3d_rebind_pcf(const Nh3dHost *h, WGPUTextureView nview) {
    if (!g_3d_pcf_ready || g_3d_pcf_blay == NULL) return NULL;
    if (g_3d_ubuf == NULL || h->atlas_view == NULL || h->sampler == NULL) return NULL;
    if (nview == NULL || g_3d_svsamp == NULL || g_3d_pcfub == NULL || g_3d_biasub == NULL) return NULL;
    WGPUBindGroupEntry ge[7];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };  // part 13: effective atlas sampler
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = nview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_pcfub, .offset = 0, .size = 8 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_pcf_blay; bgd.entries = ge; bgd.entryCount = 7;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Post-round-104: rebuild the viz-PCF bind group (g_3d_svp_bg) capturing
/// `nview` (explicit - see nh3d_rebind_main's note). Mirrors nh3d_svizp_ensure's
/// ge[4] exactly.
static WGPUBindGroup nh3d_rebind_svizp(const Nh3dHost *h, WGPUTextureView nview) {
    if (!g_3d_svp_ready || g_3d_svp_blay == NULL) return NULL;
    if (nview == NULL || g_3d_svsamp == NULL || g_3d_svp_ub == NULL || g_3d_biasub == NULL) return NULL;
    WGPUBindGroupEntry ge[4];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .textureView = nview };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .sampler = g_3d_svsamp };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .buffer = g_3d_svp_ub, .offset = 0, .size = 8 };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_svp_blay; bgd.entries = ge; bgd.entryCount = 4;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Round 107: rebuild the PBR main pipeline's bind group (g_3d_pbgb) capturing
/// `nview` (explicit - see nh3d_rebind_main's note). Mirrors nh3d_pbr_ensure's
/// ge[10] exactly (Arc C part 11 extended it from ge[7]: bindings 7/8/9 = the
/// MR/OCC/EMI slot views read LIVE from the module state - resolution-stable,
/// NO new capture sites). The PBR bind group captures the shadow view (binding
/// 3 - the shadow factor composes with PBR, deviation W2), so it JOINS the
/// resize rebuild list (the round-104 stale-handle trap family covers it).
static WGPUBindGroup nh3d_rebind_pbr(const Nh3dHost *h, WGPUTextureView nview) {
    if (!g_3d_pbr_ready || g_3d_pbr_blay == NULL) return NULL;
    if (g_3d_ubuf == NULL || h->atlas_view == NULL || h->sampler == NULL) return NULL;
    if (nview == NULL || g_3d_svsamp == NULL || g_3d_matub == NULL || g_3d_biasub == NULL) return NULL;
    // Arc C part 11: defense-in-depth (never NULL after nh3d_ensure).
    if (g_3d_slot_mr_view == NULL || g_3d_slot_occ_view == NULL || g_3d_slot_emi_view == NULL) return NULL;
    WGPUBindGroupEntry ge[13];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = nview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    // Arc C part 11 bindings 7/8/9: the CURRENT slot views (live read - the
    // setter swaps the globals BEFORE any rebuild).
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .textureView = g_3d_slot_mr_view };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .textureView = g_3d_slot_occ_view };
    ge[9] = (WGPUBindGroupEntry){ .binding = 9, .textureView = g_3d_slot_emi_view };
    // Arc C part 13: the EFFECTIVE slot samplers (live reads).
    ge[10] = (WGPUBindGroupEntry){ .binding = 11, .sampler = nh3d_eff_slot_samp(h, 0) };
    ge[11] = (WGPUBindGroupEntry){ .binding = 12, .sampler = nh3d_eff_slot_samp(h, 2) };
    ge[12] = (WGPUBindGroupEntry){ .binding = 13, .sampler = nh3d_eff_slot_samp(h, 3) };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_pbr_blay; bgd.entries = ge; bgd.entryCount = 13;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Arc C part 8 (skinning shadow-slot variant): rebuild the SKINNING render
/// lane's bind group (g_3d_skinr_bg) capturing `nview` - the NEW shadow view
/// passed EXPLICITLY (NOT the g_3d_shview global: the caller swaps the globals
/// only AFTER every rebuild succeeds, so reading the global here would capture
/// the OLD view - the stale-handle trap family this design exists to avoid).
/// Mirrors nh3d_skinr_ensure's rge[7] exactly (PART 10: the skinning lane's
/// bind group captures g_3d_shview at binding 1, so it JOINS the resize
/// rebuild list as site 13; the part-10 material/atlas/sampler handles at
/// bindings 4/5/6 are resolution-STABLE and recaptured live from h / the
/// globals). The lane-not-live check is the CALLER's (via g_3d_skinr_ready), so
/// a NULL from a called helper means creation failure - the caller fails closed
/// and rolls back.
static WGPUBindGroup nh3d_rebind_skin(const Nh3dHost *h, WGPUTextureView nview) {
    if (!g_3d_skinr_ready || g_3d_skinr_bgl == NULL) return NULL;
    if (g_3d_skin_vpub == NULL) return NULL;
    if (nview == NULL || g_3d_svsamp == NULL || g_3d_biasub == NULL) return NULL;
    WGPUBindGroupEntry ge[7];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_skin_vpub, .offset = 0, .size = 176 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = nview };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = g_3d_svsamp };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    // PART 10: the shared material/atlas/sampler handles join the rebuild -
    // they are STABLE across resolutions (the atlas view + sampler are created
    // once at host init and never recreated by the shadow-resolution path;
    // g_3d_matub is create-once), so the rebuild recaptures the CURRENT
    // handles (read live from h / the globals - never a stale capture).
    if (h->atlas_view == NULL || h->sampler == NULL || g_3d_matub == NULL) return NULL;
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .textureView = h->atlas_view };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .sampler = nh3d_eff_samp(h) };  // part 13: effective atlas sampler
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_skinr_bgl; bgd.entries = ge; bgd.entryCount = 7;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Arc C deepening part 28 (skinned CASCADE consumption): rebuild the skinning
/// lane's DEDICATED cascade bind group (g_3d_skinr_bg_casc) capturing `v0` and
/// `v1` - the NEW slot-0 cascade range views passed EXPLICITLY (the R105
/// stale-handle discipline: the caller swaps the globals only AFTER every
/// rebuild succeeds, so reading the un-swapped globals here would capture the
/// OLD views). Mirrors nh3d_skinr_casc_ensure's cge[9] exactly (the entry order
/// MIRRORS THE LAYOUT - the R143 silent-wrong class). The material/atlas/
/// sampler handles are recaptured LIVE from h / the globals (resolution- and
/// sampler-stable, the nh3d_rebind_skin precedent). The lane-not-live check is
/// the CALLER's (via g_3d_skinr_casc_ready), so a NULL from a called helper
/// means creation failure - the caller fails closed and rolls back.
static WGPUBindGroup nh3d_rebind_skin_casc(const Nh3dHost *h, WGPUTextureView v0, WGPUTextureView v1) {
    if (!g_3d_skinr_casc_ready || g_3d_skinr_casc_blay == NULL) return NULL;
    if (g_3d_skin_vpub == NULL) return NULL;
    if (v0 == NULL || v1 == NULL || g_3d_svsamp == NULL || g_3d_biasub == NULL || g_3d_matub == NULL) return NULL;
    if (h->atlas_view == NULL || h->sampler == NULL || g_3d_skinr_cascub == NULL) return NULL;
    WGPUBindGroupEntry ge[9];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_skin_vpub, .offset = 0, .size = 176 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = v0 };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .textureView = v1 };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .sampler = g_3d_svsamp };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .textureView = h->atlas_view };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .sampler = nh3d_eff_samp(h) };  // part 13: effective atlas sampler
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .buffer = g_3d_skinr_cascub, .offset = 0, .size = 16 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_skinr_casc_blay; bgd.entries = ge; bgd.entryCount = 9;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Post-round-104: configure the SHADOW MAP RESOLUTION (module state; square
/// extent in texels per side). See render3d_common.h for the full contract.
/// Fail-closed validation BEFORE any state mutation or GPU work: a refusal
/// leaves the module state byte-identical and touches no resource (verified
/// element-wise in scripts/host-depth-check.sh section P). The LIVE path is
/// rollback-safe: the new texture/view are built and every capturing bind
/// group rebuilt BEFORE the globals swap, so any failure releases the new
/// objects, restores the recorded resolution, and leaves the old texture /
/// view / bind groups untouched - a stale view handle can never survive into
/// a draw (the abort-trap family this design exists to avoid). The lifecycle
/// was pre-verified on real Metal via a standalone probe before wiring
/// (scripts/host-depth-check.sh header record).
/// Round 109: release the cascade texture+view pairs created by
/// nh3d_resize_cascade_set during a FAILED resize (NULL-guarded and
/// self-NULLing, so calling it on an already-cleaned set is safe).
static void nh3d_resize_cascade_undo(WGPUTexture *tex, WGPUTextureView *view, int count) {
    for (int j = 0; j < count; j++) {
        if (view[j] != NULL) { wgpuTextureViewRelease(view[j]); view[j] = NULL; }
        if (tex[j] != NULL) { wgpuTextureDestroy(tex[j]); wgpuTextureRelease(tex[j]); tex[j] = NULL; }
    }
}

/// Round 109: create `count` replacement cascade texture+view pairs at the
/// descriptor's extent (the resize path's cascade recreation step). On ANY
/// failure every pair created during THIS call is destroyed+released (and the
/// out entries NULLed) and 0 is returned - the caller rolls back its own
/// earlier objects. Mirrors the creation path's format+usage triple exactly.
static int nh3d_resize_cascade_set(const Nh3dHost *h, const WGPUTextureDescriptor *td,
                                   WGPUTexture *out_tex, WGPUTextureView *out_view, int count) {
    for (int k = 0; k < count; k++) {
        out_tex[k] = wgpuDeviceCreateTexture(h->device, td);
        if (out_tex[k] == NULL) {
            nh3d_resize_cascade_undo(out_tex, out_view, k);
            return 0;
        }
        out_view[k] = wgpuTextureCreateView(out_tex[k], NULL);
        if (out_view[k] == NULL) {
            wgpuTextureDestroy(out_tex[k]);
            wgpuTextureRelease(out_tex[k]);
            out_tex[k] = NULL;
            nh3d_resize_cascade_undo(out_tex, out_view, k);
            return 0;
        }
    }
    return 1;
}

int nh3d_shadow_set_resolution(const Nh3dHost *h, int res) {
    // Fail-closed refusals BEFORE any mutation: NULL host/device/queue, or a
    // resolution outside [NH3D_SHADOW_RES_MIN, NH3D_SHADOW_RES_MAX]. The int
    // parameter makes negative values representable; they refuse closed (no
    // wraparound into the u32 domain).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (res < (int)NH3D_SHADOW_RES_MIN || res > (int)NH3D_SHADOW_RES_MAX) return 1;
    uint32_t new_res = (uint32_t)res;
    uint32_t old_res = g_3d_sh_res;
    // PRE-CREATION path: the shadow resources are not live yet - record the
    // desired resolution only (no GPU work); the later creation builds at it
    // and its creation-time clear covers invalidation. This is the init-time
    // configuration route (no runtime surgery needed).
    if (!g_3d_sh_ready) {
        g_3d_sh_res = new_res;
        return 0;
    }
    // --- LIVE resize path -------------------------------------------------
    // ROUND 108 (multi-light slots): the lifecycle extends to BOTH slots -
    // the resolution is SHARED, so a resize recreates every live slot texture
    // and rebuilds every capturing bind group of every live slot. The
    // EXHAUSTIVE capture-site audit (the R105 discipline, extended): exactly
    // TWELVE bind groups can capture a shadow view -
    //   slot 0: g_3d_bg (main binary), g_3d_svbg (binary viz), g_3d_pcfbg
    //            (PCF main), g_3d_svp_bg (viz-PCF), g_3d_pbgb (PBR main),
    //            g_3d_cbgb (cascade main - round 109);
    //   slot 1: g_3d_bg1, g_3d_svbg1, g_3d_pcfbg1, g_3d_svpbg1, g_3d_pbgb1,
    //            g_3d_cbgb1 (the same six lanes, dedicated per-slot groups
    //            created lazily by the indexed draw/viz entries).
    // Transient depth attachments (the shadow-render pass, the all-lit clears)
    // read the view FRESH per call - no rebuild needed for them. Pipelines
    // capture only resolution-INDEPENDENT layouts. A lane/slot that is not
    // live is skipped (its bind group is NULL), so single-light consumers run
    // the pre-round-108 five-site path byte-for-byte and cascade-free consumers
    // run the pre-round-109 ten-site path byte-for-byte.
    // Step 1: build the new texture + view(s) at the new extent (the old ones
    // stay live and valid until every rebuild succeeds).
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    td.size = (WGPUExtent3D){ .width = new_res, .height = new_res, .depthOrArrayLayers = 1 };
    td.format = WGPUTextureFormat_Depth32Float;
    // Same format+usage triple as the creation path (and the scene depth
    // texture): RenderAttachment | TextureBinding | CopySrc.
    td.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_TextureBinding | WGPUTextureUsage_CopySrc;
    WGPUTexture ntex = wgpuDeviceCreateTexture(h->device, &td);
    if (ntex == NULL) { g_3d_sh_res = old_res; return 1; }
    WGPUTextureView nview = wgpuTextureCreateView(ntex, NULL);
    if (nview == NULL) {
        wgpuTextureDestroy(ntex);
        wgpuTextureRelease(ntex);
        g_3d_sh_res = old_res;
        return 1;
    }
    // Round 108: slot 1's replacement texture (only when slot 1 is live).
    WGPUTexture ntex1 = NULL;
    WGPUTextureView nview1 = NULL;
    if (g_3d_sh1_ready) {
        ntex1 = wgpuDeviceCreateTexture(h->device, &td);
        if (ntex1 == NULL) {
            wgpuTextureViewRelease(nview);
            wgpuTextureDestroy(ntex);
            wgpuTextureRelease(ntex);
            g_3d_sh_res = old_res;
            return 1;
        }
        nview1 = wgpuTextureCreateView(ntex1, NULL);
        if (nview1 == NULL) {
            wgpuTextureDestroy(ntex1);
            wgpuTextureRelease(ntex1);
            wgpuTextureViewRelease(nview);
            wgpuTextureDestroy(ntex);
            wgpuTextureRelease(ntex);
            g_3d_sh_res = old_res;
            return 1;
        }
    }
    // Round 109: replacement cascade textures for LIVE cascade slots (the
    // capture-site audit extends to TWELVE - see the step-2 comment). Only
    // slots whose cascade resource set exists recreate; a non-live slot's
    // entries stay NULL and its bind-group site skips below.
    WGPUTexture nctex[2][NH3D_CASCADE_RANGES];
    WGPUTextureView ncview[2][NH3D_CASCADE_RANGES];
    memset(nctex, 0, sizeof(nctex));
    memset(ncview, 0, sizeof(ncview));
    int casc_ok = 1;
    if (g_3d_casc_ready[0]) {
        casc_ok = nh3d_resize_cascade_set(h, &td, nctex[0], ncview[0], NH3D_CASCADE_RANGES);
    }
    if (casc_ok && g_3d_casc_ready[1]) {
        casc_ok = nh3d_resize_cascade_set(h, &td, nctex[1], ncview[1], NH3D_CASCADE_RANGES);
    }
    if (!casc_ok) {
        // Rollback: the failed slot's partial set is already undone inside the
        // helper; release the OTHER slot's completed set (if any), then this
        // call's main textures - the old state was never touched.
        nh3d_resize_cascade_undo(nctex[0], ncview[0], NH3D_CASCADE_RANGES);
        nh3d_resize_cascade_undo(nctex[1], ncview[1], NH3D_CASCADE_RANGES);
        if (nview1 != NULL) wgpuTextureViewRelease(nview1);
        if (ntex1 != NULL) { wgpuTextureDestroy(ntex1); wgpuTextureRelease(ntex1); }
        wgpuTextureViewRelease(nview);
        wgpuTextureDestroy(ntex);
        wgpuTextureRelease(ntex);
        g_3d_sh_res = old_res;
        return 1;
    }
    // Step 2: rebuild EVERY live bind group that captures a shadow view with
    // the NEW view passed EXPLICITLY (stored layouts; mirrored entries; the
    // R105 stale-handle discipline - never read the un-swapped global). Any
    // failure rolls back completely (old state untouched). Round 107: the PBR
    // main variant joined the list (deviation W2). Round 108: the five slot-1
    // groups join alongside their slot-0 siblings (NULL = not live = skip).
    // Round 109: the two cascade draw bind groups join (sites 11/12 - each
    // captures BOTH of its slot's cascade views).
    // Arc C part 8: the SKINNING render lane's bind group joins as site 13 (it
    // captures g_3d_shview at binding 1; rebuilt only when the skin render lane
    // is live - g_3d_skinr_ready - else skipped like any non-live lane).
    // Arc C part 12: the TAN-NRM variant's bind group joins as site 14 (it
    // captures g_3d_shview at binding 3 - the PBR family composes the shadow
    // factor; rebuilt only when that variant is live - g_3d_tannrm_ready -
    // else skipped like any non-live lane).
    // Arc C part 14: the multi-UV variant's bind group joins as site 15.
    // Arc C part 15: the COMPOSED tan+uv1 variant's bind group joins as site
    // 16 (it captures g_3d_shview at binding 3 exactly like both parents;
    // rebuilt only when that variant is live - g_3d_tbnuv1_ready - else
    // skipped like any non-live lane).
    // Arc C part 19: the PCF-uv1 variant's DEDICATED bind group joins as site
    // 17 (it captures the atlas view at binding 1 + g_3d_shview at binding 3
    // - the NEW capture site the R144 deferral was blocked on; rebuilt only
    // when that variant is live - g_3d_pcf_uv1_ready - else skipped like any
    // non-live lane).
    // Arc C part 20: the CASCADE-uv1 variant's DEDICATED bind group joins as
    // site 18 (it captures BOTH slot-0 cascade views at bindings 3/4 - the
    // cascade rebind shape of sites 11/12, each view passed EXPLICITLY from
    // the freshly recreated set; rebuilt only when that variant is live -
    // g_3d_casc_uv1_ready - else skipped like any non-live lane).
    // Arc C part 21: the USER+uv1 variant's DEDICATED bind group joins as
    // site 19 (it captures the atlas view at binding 1 + g_3d_shview at
    // binding 3 + the slot views at 7/8/9 exactly like the main layout - the
    // nh3d_rebind_main entry shape + UvcU@15; rebuilt only when that variant
    // is live - g_3d_user_uv1_ready - else skipped like any non-live lane).
    // Arc C deepening part 28: the SKINNING lane's DEDICATED cascade bind group
    // joins as site 19 (it captures BOTH slot-0 cascade views at bindings 1/2 -
    // the sites 11/12 cascade rebind shape, each view passed EXPLICITLY from
    // the freshly recreated set; rebuilt only when that lane is live -
    // g_3d_skinr_casc_ready - else skipped like any non-live lane).
    WGPUBindGroup nb[20] = { NULL };
    int ok = 1;
    if (g_3d_ready)          { nb[0] = nh3d_rebind_main(h, nview);   ok = ok && (nb[0] != NULL); }
    if (ok && g_3d_sv_ready) { nb[1] = nh3d_rebind_sviz(h, nview);   ok = ok && (nb[1] != NULL); }
    if (ok && g_3d_pcf_ready){ nb[2] = nh3d_rebind_pcf(h, nview);    ok = ok && (nb[2] != NULL); }
    if (ok && g_3d_svp_ready){ nb[3] = nh3d_rebind_svizp(h, nview);  ok = ok && (nb[3] != NULL); }
    if (ok && g_3d_pbr_ready){ nb[4] = nh3d_rebind_pbr(h, nview);    ok = ok && (nb[4] != NULL); }
    // Round 108: slot-1 groups (each rebuilt only when the slot-1 lane created
    // it - a NULL slot-1 group means that lane never ran for slot 1).
    if (ok && g_3d_bg1 != NULL)    { nb[5] = nh3d_rebind_main(h, nview1);  ok = ok && (nb[5] != NULL); }
    if (ok && g_3d_svbg1 != NULL)  { nb[6] = nh3d_rebind_sviz(h, nview1);  ok = ok && (nb[6] != NULL); }
    if (ok && g_3d_pcfbg1 != NULL) { nb[7] = nh3d_rebind_pcf(h, nview1);   ok = ok && (nb[7] != NULL); }
    if (ok && g_3d_svpbg1 != NULL) { nb[8] = nh3d_rebind_svizp(h, nview1); ok = ok && (nb[8] != NULL); }
    if (ok && g_3d_pbgb1 != NULL)  { nb[9] = nh3d_rebind_pbr(h, nview1);   ok = ok && (nb[9] != NULL); }
    // Round 109: cascade draw bind groups (each rebuilt only when that lane
    // created it - g_3d_cbgb exists once the cascade draw pipeline ensured,
    // g_3d_cbgb1 once a slot-1 cascade draw ran).
    if (ok && g_3d_cbgb != NULL)  { nb[10] = nh3d_rebind_casc(h, ncview[0][0], ncview[0][1]); ok = ok && (nb[10] != NULL); }
    if (ok && g_3d_cbgb1 != NULL) { nb[11] = nh3d_rebind_casc(h, ncview[1][0], ncview[1][1]); ok = ok && (nb[11] != NULL); }
    // Arc C part 8: the skinning render lane's bind group (slot-0 view only -
    // the skin lane consumes slot 0; rebuilt only when that lane is live).
    if (ok && g_3d_skinr_ready) { nb[12] = nh3d_rebind_skin(h, nview); ok = ok && (nb[12] != NULL); }
    // Arc C part 12: the tan-NRM variant's bind group (slot-0 view - the tan
    // entry has no indexed-slot form; rebuilt only when that variant is live).
    if (ok && g_3d_tannrm_ready) { nb[13] = nh3d_rebind_tannrm(h, nview); ok = ok && (nb[13] != NULL); }
    // Arc C part 14: the multi-UV variant's bind group (slot-0 view - the uv1
    // entry has no indexed-slot form; rebuilt only when that variant is live).
    if (ok && g_3d_uv1_ready) { nb[14] = nh3d_rebind_uv1(h, nview); ok = ok && (nb[14] != NULL); }
    // Arc C part 15: the COMPOSED variant's bind group (slot-0 view - the
    // composed entry has no indexed-slot form; rebuilt only when that variant
    // is live).
    if (ok && g_3d_tbnuv1_ready) { nb[15] = nh3d_rebind_tbnuv1(h, nview); ok = ok && (nb[15] != NULL); }
    // Arc C part 19: the PCF-uv1 variant's DEDICATED bind group (slot-0 view -
    // the pcf-uv1 entry has no indexed-slot form; rebuilt only when that
    // variant is live).
    if (ok && g_3d_pcf_uv1_ready) { nb[16] = nh3d_rebind_pcf_uv1(h, nview); ok = ok && (nb[16] != NULL); }
    if (ok && g_3d_casc_uv1_ready) { nb[17] = nh3d_rebind_casc_uv1(h, ncview[0][0], ncview[0][1]); ok = ok && (nb[17] != NULL); }
    // Arc C part 20: the CASCADE-uv1 variant's DEDICATED bind group (BOTH
    // slot-0 cascade views from the freshly recreated set - the sites 11/12
    // rebind shape; rebuilt only when that variant is live).
    // Arc C part 21: the USER+uv1 variant's DEDICATED bind group (slot-0 view -
    // the user-uv1 entry has no indexed-slot form; rebuilt only when that
    // variant is live).
    if (ok && g_3d_user_uv1_ready) { nb[18] = nh3d_rebind_useruv1(h, nview); ok = ok && (nb[18] != NULL); }
    // Arc C deepening part 28: the skinning lane's DEDICATED cascade bind group
    // (BOTH slot-0 cascade views from the freshly recreated set - the sites
    // 11/12 rebind shape; rebuilt only when that lane is live).
    if (ok && g_3d_skinr_casc_ready) { nb[19] = nh3d_rebind_skin_casc(h, ncview[0][0], ncview[0][1]); ok = ok && (nb[19] != NULL); }
    if (!ok) {
        // Rollback: release everything built during this call; the old
        // texture / view / bind groups were never touched; restore the
        // recorded resolution (fail closed: NO mutation on failure).
        for (int k = 0; k < 20; k++) {
            if (nb[k] != NULL) wgpuBindGroupRelease(nb[k]);
        }
        nh3d_resize_cascade_undo(nctex[0], ncview[0], NH3D_CASCADE_RANGES);
        nh3d_resize_cascade_undo(nctex[1], ncview[1], NH3D_CASCADE_RANGES);
        if (nview1 != NULL) wgpuTextureViewRelease(nview1);
        if (ntex1 != NULL) { wgpuTextureDestroy(ntex1); wgpuTextureRelease(ntex1); }
        wgpuTextureViewRelease(nview);
        wgpuTextureDestroy(ntex);
        wgpuTextureRelease(ntex);
        g_3d_sh_res = old_res;
        return 1;
    }
    // Step 3: swap the globals (textures, views, resolution) and install the
    // rebuilt bind groups. From here on every consumer reads the new state.
    WGPUBindGroup olds[20] = { g_3d_bg, g_3d_svbg, g_3d_pcfbg, g_3d_svp_bg, g_3d_pbgb,
                               g_3d_bg1, g_3d_svbg1, g_3d_pcfbg1, g_3d_svpbg1, g_3d_pbgb1,
                               g_3d_cbgb, g_3d_cbgb1, g_3d_skinr_bg, g_3d_tnbgb, g_3d_uvbg,
                               g_3d_tbn_uvbg, g_3d_pcfuv1_bg, g_3d_cascuv1_bg, g_3d_useruv1_bg,
                               g_3d_skinr_bg_casc };
    WGPUTexture otex = g_3d_shtex;
    WGPUTextureView oview = g_3d_shview;
    WGPUTexture otex1 = g_3d_shtex1;
    WGPUTextureView oview1 = g_3d_shview1;
    // Round 109: the old cascade textures/views (saved for step 4's release).
    WGPUTexture octex[2][NH3D_CASCADE_RANGES];
    WGPUTextureView oviewc[2][NH3D_CASCADE_RANGES];
    memcpy(octex, g_3d_shtexc, sizeof(octex));
    memcpy(oviewc, g_3d_shviewc, sizeof(oviewc));
    g_3d_shtex = ntex;
    g_3d_shview = nview;
    g_3d_sh_res = new_res;
    if (g_3d_ready)    g_3d_bg = nb[0];
    if (g_3d_sv_ready) g_3d_svbg = nb[1];
    if (g_3d_pcf_ready) g_3d_pcfbg = nb[2];
    if (g_3d_svp_ready) g_3d_svp_bg = nb[3];
    if (g_3d_pbr_ready) g_3d_pbgb = nb[4];
    // Round 108: slot-1 groups swap in ONLY where they were live (the checks
    // read the OLD globals - still un-swapped at this point - so the install
    // mirrors step 2's skip conditions exactly; a NULL old group stays NULL).
    if (g_3d_bg1 != NULL)    g_3d_bg1 = nb[5];
    if (g_3d_svbg1 != NULL)  g_3d_svbg1 = nb[6];
    if (g_3d_pcfbg1 != NULL) g_3d_pcfbg1 = nb[7];
    if (g_3d_svpbg1 != NULL) g_3d_svpbg1 = nb[8];
    if (g_3d_pbgb1 != NULL)  g_3d_pbgb1 = nb[9];
    if (g_3d_sh1_ready) {
        g_3d_shtex1 = ntex1;
        g_3d_shview1 = nview1;
    }
    // Round 109: cascade groups + textures swap in ONLY where they were live
    // (the same mirror-the-skip-conditions discipline as step 2).
    if (g_3d_cbgb != NULL)  g_3d_cbgb = nb[10];
    if (g_3d_cbgb1 != NULL) g_3d_cbgb1 = nb[11];
    // Arc C part 8: the skinning render lane's bind group swaps in ONLY where
    // it was live (the ready-flag check mirrors step 2's site-13 skip
    // condition exactly; a non-live lane keeps its NULL group).
    if (g_3d_skinr_ready)   g_3d_skinr_bg = nb[12];
    // Arc C part 12: the tan-NRM variant's bind group swaps in ONLY where it
    // was live (the ready-flag check mirrors step 2's site-14 skip condition
    // exactly; a non-live lane keeps its NULL group).
    if (g_3d_tannrm_ready)  g_3d_tnbgb = nb[13];
    // Arc C part 14: the multi-UV variant's bind group swaps in ONLY where it
    // was live (the ready-flag check mirrors step 2's site-15 skip condition
    // exactly; a non-live lane keeps its NULL group).
    if (g_3d_uv1_ready)     g_3d_uvbg = nb[14];
    // Arc C part 15: the COMPOSED variant's bind group swaps in ONLY where it
    // was live (the ready-flag check mirrors step 2's site-16 skip condition
    // exactly; a non-live lane keeps its NULL group).
    if (g_3d_tbnuv1_ready)  g_3d_tbn_uvbg = nb[15];
    // Arc C part 19: the PCF-uv1 variant's DEDICATED bind group swaps in ONLY
    // where it was live (the ready-flag check mirrors step 2's site-17 skip
    // condition exactly; a non-live lane keeps its NULL group).
    if (g_3d_pcf_uv1_ready) g_3d_pcfuv1_bg = nb[16];
    // Arc C part 20: the CASCADE-uv1 variant's DEDICATED bind group swaps in
    // ONLY where it was live (the ready-flag check mirrors step 2's site-18
    // skip condition exactly; a non-live lane keeps its NULL group).
    if (g_3d_casc_uv1_ready) g_3d_cascuv1_bg = nb[17];
    // Arc C part 21: the USER+uv1 variant's DEDICATED bind group swaps in ONLY
    // where it was live (the ready-flag check mirrors step 2's site-19 skip
    // condition exactly; a non-live lane keeps its NULL group).
    if (g_3d_user_uv1_ready) g_3d_useruv1_bg = nb[18];
    // Arc C deepening part 28: the skinning lane's DEDICATED cascade bind group
    // swaps in ONLY where it was live (the ready-flag check mirrors step 2's
    // site-19 skip condition exactly; a non-live lane keeps its NULL group).
    if (g_3d_skinr_casc_ready) g_3d_skinr_bg_casc = nb[19];
    for (int s = 0; s < 2; s++) {
        if (!g_3d_casc_ready[s]) continue;
        for (int r = 0; r < NH3D_CASCADE_RANGES; r++) {
            g_3d_shtexc[s][r] = nctex[s][r];
            g_3d_shviewc[s][r] = ncview[s][r];
        }
    }
    // Step 4: release the replaced objects - bind groups FIRST (they reference
    // the old views), then the old views, then destroy+release the old
    // textures. wgpu refcounts keep any in-flight submitted work safe (command
    // buffers hold their own references until execution completes);
    // single-threaded-main guarantees no encoder is mid-build here.
    for (int k = 0; k < 20; k++) {
        if (olds[k] != NULL) wgpuBindGroupRelease(olds[k]);
    }
    // Round 109: the old cascade views/textures (same dependency order;
    // non-live slots' entries are NULL and skip).
    for (int s = 0; s < 2; s++) {
        for (int r = 0; r < NH3D_CASCADE_RANGES; r++) {
            if (oviewc[s][r] != NULL) wgpuTextureViewRelease(oviewc[s][r]);
            if (octex[s][r] != NULL) { wgpuTextureDestroy(octex[s][r]); wgpuTextureRelease(octex[s][r]); }
        }
    }
    if (oview1 != NULL) wgpuTextureViewRelease(oview1);
    if (otex1 != NULL) { wgpuTextureDestroy(otex1); wgpuTextureRelease(otex1); }
    if (oview != NULL) wgpuTextureViewRelease(oview);
    if (otex != NULL) { wgpuTextureDestroy(otex); wgpuTextureRelease(otex); }
    // Step 5: reset BOTH readback staging lanes (their buffers were sized from
    // the OLD resolution): destroy+release them and clear the ready flags so
    // the next readback recreates them from g_3d_sh_res (matching the live
    // textures). No readback can be in flight (single-threaded-main; the
    // readback entry maps/unmaps synchronously within its own call).
    if (g_3d_shr_ready && g_3d_shrb != NULL) {
        wgpuBufferDestroy(g_3d_shrb);
        wgpuBufferRelease(g_3d_shrb);
    }
    g_3d_shrb = NULL;
    g_3d_shr_ready = 0;
    g_3d_shr_bpr = 0;
    g_3d_shr_size = 0;
    if (g_3d_shr1_ready && g_3d_shrb1 != NULL) {
        wgpuBufferDestroy(g_3d_shrb1);
        wgpuBufferRelease(g_3d_shrb1);
    }
    g_3d_shrb1 = NULL;
    g_3d_shr1_ready = 0;
    g_3d_shr1_bpr = 0;
    g_3d_shr1_size = 0;
    // Round 109: reset BOTH cascade staging lanes (same sizing/reset logic).
    for (int s = 0; s < 2; s++) {
        if (g_3d_shrc_ready[s] && g_3d_shrcb[s] != NULL) {
            wgpuBufferDestroy(g_3d_shrcb[s]);
            wgpuBufferRelease(g_3d_shrcb[s]);
        }
        g_3d_shrcb[s] = NULL;
        g_3d_shrc_ready[s] = 0;
        g_3d_shrc_bpr[s] = 0;
        g_3d_shrc_size[s] = 0;
    }
    // Step 6: INVALIDATION POLICY - clear the NEW target(s) to all-lit (same
    // policy as the light/volume/eye-distance setters: stale shadows at a
    // different texel density are worse than all-lit). Round 108: BOTH live
    // slots clear (clear_slot no-ops for a slot whose resources are not live).
    // Round 109: clear_slot ALSO clears each live slot's cascade textures (the
    // extended invalidation policy), so the new cascade targets land all-lit
    // here too. The new texture's content is undefined until this clear lands;
    // on failure the new resolution stays configured (state + resources
    // consistently new) and the map content stays undefined until the next
    // shadow render with clear_first=1 - mirrors the setters' post-update
    // clear-failure caveat (the sticky flags make the failure sticky, no
    // retry-spam).
    if (nh3d_shadow_clear_slot(h, 0) != 0) return 1;
    if (nh3d_shadow_clear_slot(h, 1) != 0) return 1;
    return 0;
}

// ---- U2 route B signed-off depth API (round 96) ---------------------------
// See render3d_common.h for the sign-off contract. Both entries are purely
// additive: they reuse the module's existing static state (depth texture,
// buffers, bind group, depth-stencil pipeline) and never alter an existing
// code path. Single-threaded-main assumption matches the rest of the host
// lane (module-internal statics, one renderer per process).

int nh3d_depth_caps(const Nh3dHost *h) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 0;
    if (!nh3d_ensure(h)) return 0;
    // bit0: the depth-stencil attachment is live (texture + view + pipeline
    // all created), so depth-tested draws through nh3d_draw_mesh /
    // nh3d_draw_mesh_list work on this device. bit1 (round 98): the depth
    // texture is created with TextureBinding usage alongside
    // RenderAttachment, so shaders can sample it - nh3d_depth_sample
    // consumes it (the sampling pipeline itself is created lazily there and
    // fails closed if a device rejects it).
    // bit2 (round 99): the depth texture carries CopySrc usage alongside
    // RenderAttachment|TextureBinding, so nh3d_depth_readback can copy it
    // into its lazily created staging buffer (that buffer's own creation
    // fails closed inside the readback entry, not here - caps reports the
    // texture-side capability only, mirroring how bit1 reports the
    // sampleable texture regardless of the lazy sampling pipeline).
    // bit3 (round 100): the light-POV shadow target is live. Round 100 Phase
    // C made the shadow resources CORE: nh3d_ensure creates them on its
    // critical path (the main mesh pipeline samples the shadow map), so this
    // call is an idempotent no-op after a successful ensure - kept for
    // robustness. The separate-call form remains for hosts/paths that reach
    // the probe without a prior draw.
    nh3d_shadow_ensure(h);
    if (g_3d_depth != NULL && g_3d_dview != NULL && g_3d_pipe != NULL) {
        return (g_3d_sh_ready) ? 15 : 7;
    }
    return 0;
}

int nh3d_draw_mesh_list(const Nh3dHost *h, const float *verts, uint64_t nv,
                        const uint16_t *idx, uint64_t ni,
                        const uint64_t *vert_off, const uint64_t *vert_n,
                        const uint64_t *idx_off, const uint64_t *idx_n,
                        uint64_t nmesh, const float *view_proj,
                        const float *light, float ambient, int clear_first) {
    // Round 108: the slot-0 wrapper over nh3d_draw_mesh_list_at (the former
    // singleton behavior - byte-neutral for every existing consumer).
    return nh3d_draw_mesh_list_at(h, verts, nv, idx, ni, vert_off, vert_n,
                                  idx_off, idx_n, nmesh, view_proj, light,
                                  ambient, clear_first, 0);
}

/// Round 108 (multi-light slots): batched depth-tested draw whose fragment
/// stage samples ONE slot's shadow map (`light_slot`). Identical contract to
/// nh3d_draw_mesh_list except the slot parameter: an out-of-range slot is
/// refused closed BEFORE any GPU work (rc 1, frame untouched); slot 1's
/// per-variant bind groups are created lazily within the draws (failing closed
/// per draw). See render3d_common.h's multi-light section for the consumption-
/// model decision.
int nh3d_draw_mesh_list_at(const Nh3dHost *h, const float *verts, uint64_t nv,
                           const uint16_t *idx, uint64_t ni,
                           const uint64_t *vert_off, const uint64_t *vert_n,
                           const uint64_t *idx_off, const uint64_t *idx_n,
                           uint64_t nmesh, const float *view_proj,
                           const float *light, float ambient, int clear_first,
                           int light_slot) {
    if (h == NULL || verts == NULL || idx == NULL) return 1;
    if (vert_off == NULL || vert_n == NULL || idx_off == NULL || idx_n == NULL) return 1;
    if (view_proj == NULL || light == NULL) return 1;
    if (nmesh == 0 || nmesh > NH3D_MAX_LIST_MESHES) return 1;
    // Round 108: slot validation BEFORE any GPU work (fail closed: a bad slot
    // leaves the frame untouched, like a bad descriptor).
    if (light_slot < 0 || light_slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    // Validate every descriptor before drawing anything: fail closed means a
    // bad range must not leave a half-drawn frame on screen. The subtraction
    // guards run only after the offset <= length checks, so no underflow.
    uint64_t i = 0;
    while (i < nmesh) {
        if (vert_n[i] == 0 || vert_n[i] > MESH3D_MAX_VERTS) return 1;
        if (vert_off[i] > nv || vert_n[i] > nv - vert_off[i]) return 1;
        if (idx_n[i] == 0 || idx_n[i] > MESH3D_MAX_IDX) return 1;
        if (idx_off[i] > ni || idx_n[i] > ni - idx_off[i]) return 1;
        i = i + 1;
    }
    if (!nh3d_ensure(h)) return 1;
    // One submit per mesh via the existing depth-stencil path (queue-ordered:
    // mesh k+1's buffer write executes only after mesh k's submit completes).
    // clear_first applies to the first mesh only; the rest compose in depth
    // order over it.
    i = 0;
    while (i < nmesh) {
        int rc = nh3d_draw_mesh_slot(h, verts + vert_off[i] * 8, vert_n[i],
                                     idx + idx_off[i], idx_n[i],
                                     view_proj, light, ambient,
                                     (i == 0) ? clear_first : 0,
                                     light_slot);
        if (rc != 0) return 1;
        i = i + 1;
    }
    return 0;
}

// ---- U2 sampleable-depth sign-off (round 98): the sample entry ----------
// See render3d_common.h for the sign-off contract. Additive: reuses the
// module's depth texture (now sampleable) and writes into the host-provided
// scene target; no existing code path changes behavior. Single-threaded-main
// assumption matches the rest of the module.

int nh3d_depth_sample(const Nh3dHost *h) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (h->scene_view == NULL) return 1;
    if (!nh3d_dsample_ensure(h)) return 1;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = WGPULoadOp_Clear;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    // No depth-stencil attachment: this pass only SAMPLES the depth texture
    // (read-only); its content - the sign-off channel - is untouched.
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_dspipe);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_dsbg, 0, NULL);
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_dsvb, 0, sizeof(kDepthQuad));
    wgpuRenderPassEncoderDraw(rp, 6, 1, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

// ---- U2 core-mediated depth-consuming post-FX (round 102): depth fog -------
// See render3d_common.h for the sign-off contract (fog model, linearization
// derivation, cap-bit decision, pass shape, refusal forms). Additive: the fog
// pass SAMPLES the scene depth texture read-only and composites into the scene
// color target; no existing code path or resource usage changes. Single-threaded-
// main assumption matches the rest of the module. The WGSL below was PRE-VERIFIED
// on macOS arm64 / wgpu-native v29 BEFORE shipping via a standalone probe (the
// house abort trap: wgpu-native panics the process on WGSL parse errors and on
// native-layer validation errors - a fresh full-screen-quad + premultiplied-
// blend + Load-blend-destination + texture_depth_2d sample shape must validate
// on real Metal first; the probe confirmed module parse, the blend-state
// pipeline, the bind group, loadOp=Load reading the attachment as the blend
// destination, f32 depth-sample semantics, and closed-form byte agreement at
// four gradient probes, all green).
static int g_3d_pf_ready = 0;
static WGPURenderPipeline g_3d_pfpipe = NULL;
static WGPUBindGroup g_3d_pfbg = NULL;
static WGPUSampler g_3d_pfsamp = NULL;   // nearest/non-filtering (exact texel depth)
static WGPUBuffer g_3d_pfqb = NULL;      // full-screen quad (kDepthQuad shape)
static WGPUBuffer g_3d_pfub = NULL;      // 32B uniform: eight f32 fields (FogP)

// Round-102 fog WGSL. Samples the scene depth texture (raw textureSample -> f32
// under naga v29 - the R98/R100-verified semantics), linearizes the stored depth
// to view distance (nh3d_linearize; derivation + valid range in the header),
// computes the documented linear-ramp fog factor, and writes PREMULTIPLIED fog
// output (fog*factor, factor) for the One/OneMinusSrcAlpha blend state - the
// hardware then computes scene*(1-factor) + fog*factor against the LOADED scene
// content. The FogP struct is eight plain f32 fields (offsets 0..28, no vec3f
// padding trap - the round-96 lesson); the C-side upload order matches exactly.
static const char kPostFogWgsl[] =
    "struct VsOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f };\n"
    "struct FogP {\n"
    "  density: f32, fog_z_near: f32, fog_z_far: f32,\n"
    "  proj_z_near: f32, proj_z_far: f32,\n"
    "  fog_r: f32, fog_g: f32, fog_b: f32,\n"
    "};\n"
    "@group(0) @binding(0) var depth_tex: texture_depth_2d;\n"
    "@group(0) @binding(1) var samp: sampler;\n"
    "@group(0) @binding(2) var<uniform> fp: FogP;\n"
    // Linearization helper (documented in the header): invert the engine's
    // perspective projection (stored NDC-z [0,1], round-99 convention) to view
    // distance. Valid for z in [0,1]; denominator >= 2*proj_z_near > 0 there.
    "fn nh3d_linearize(z: f32, zn: f32, zf: f32) -> f32 {\n"
    "    return 2.0 * zn * zf / ((zn + zf) - z * (zf - zn));\n"
    "}\n"
    "@vertex fn vs_fog(@location(0) corner: vec2f, @location(1) cuv: vec2f) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.pos = vec4f(corner, 0.0, 1.0);\n"
    "    o.uv = cuv;\n"
    "    return o;\n"
    "}\n"
    "@fragment fn fs_fog(i: VsOut) -> @location(0) vec4f {\n"
    "    let z = textureSample(depth_tex, samp, i.uv);\n"
    "    let dist = nh3d_linearize(z, fp.proj_z_near, fp.proj_z_far);\n"
    "    let ramp = clamp((dist - fp.fog_z_near) / (fp.fog_z_far - fp.fog_z_near), 0.0, 1.0);\n"
    "    let f = clamp(fp.density * ramp, 0.0, 1.0);\n"
    "    return vec4f(fp.fog_r * f, fp.fog_g * f, fp.fog_b * f, f);\n"
    "}\n";

/// Round 102: lazy one-time setup of the fog post-FX resources (full-screen
/// quad buffer, nearest sampler, fog uniform buffer, bind group layout/pipeline/
/// bind group). Mirrors nh3d_dsample_ensure's shape; idempotent; returns 0 only
/// when a resource creation failed (caller fails closed). g_3d_pf_ready is set
/// LAST so a partial failure can never expose a half-built state on a later
/// call. PRECONDITION: nh3d_ensure(h) succeeded (the bind group binds the scene
/// depth texture view g_3d_dview).
static int nh3d_pfog_ensure(const Nh3dHost *h) {
    if (g_3d_pf_ready) return 1;
    if (!nh3d_ensure(h)) return 0;
    if (h->scene_view == NULL || g_3d_dview == NULL) return 0;
    // Quad buffer (kDepthQuad shape: clip corner + texel-center uv, stride 16 -
    // the same vertex layout the R98 depth-sample pass consumes).
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = sizeof(kDepthQuad);
    bd.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
    g_3d_pfqb = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_pfqb == NULL) return 0;
    wgpuQueueWriteBuffer(h->queue, g_3d_pfqb, 0, kDepthQuad, sizeof(kDepthQuad));
    // Nearest/non-filtering: exact-texel depth reads (the R98 rationale).
    WGPUSamplerDescriptor sd = WGPU_SAMPLER_DESCRIPTOR_INIT;
    sd.minFilter = WGPUFilterMode_Nearest;
    sd.magFilter = WGPUFilterMode_Nearest;
    g_3d_pfsamp = wgpuDeviceCreateSampler(h->device, &sd);
    if (g_3d_pfsamp == NULL) return 0;
    // Fog uniform buffer (32B: eight f32 fields, no padding - see FogP above).
    WGPUBufferDescriptor ubd = WGPU_BUFFER_DESCRIPTOR_INIT;
    ubd.size = 32;
    ubd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_pfub = wgpuDeviceCreateBuffer(h->device, &ubd);
    if (g_3d_pfub == NULL) return 0;
    // Bind group layout: depth texture + non-filtering sampler + uniform.
    WGPUBindGroupLayoutEntry be[3];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_NonFiltering } };
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 3;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kPostFogWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL) return 0;
    // Vertex layout: corner vec2f @0, uv vec2f @8 - stride 16 (R98 shape).
    WGPUVertexAttribute va[2];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 8, .shaderLocation = 1 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 16; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 2; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_fog");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    // Premultiplied fog composite: src=One, dst=OneMinusSrcAlpha, Add for BOTH
    // color and alpha. The fragment writes (fog*factor, factor), so the blend
    // unit computes fog*factor + scene*(1-factor) per RGB channel and keeps the
    // opaque scene's alpha at 1. The same factor pair the standalone probe
    // verified on real Metal (and the house light-glow pass already uses blend
    // state, so the shape is proven on this device family).
    WGPUBlendComponent bc = WGPU_BLEND_COMPONENT_INIT;
    bc.srcFactor = WGPUBlendFactor_One;
    bc.dstFactor = WGPUBlendFactor_OneMinusSrcAlpha;
    bc.operation = WGPUBlendOperation_Add;
    WGPUBlendState bs = WGPU_BLEND_STATE_INIT;
    bs.color = bc;
    bs.alpha = bc;
    // BGRA8Unorm matches the scene target on all current hosts (same convention
    // as the R98 depth-sample pipeline). NO color-target format change.
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    cts.blend = &bs;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_fog");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-postfx-fog-pipeline");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    // No depth-stencil state: the pass has NO depth attachment (it only SAMPLES
    // the depth texture), and full-screen quads need no culling.
    rpd.primitive.cullMode = WGPUCullMode_None;
    g_3d_pfpipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pfpipe == NULL) return 0;
    WGPUBindGroupEntry ge[3];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .textureView = g_3d_dview };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .sampler = g_3d_pfsamp };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .buffer = g_3d_pfub, .offset = 0, .size = 32 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 3;
    g_3d_pfbg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_pfbg == NULL) return 0;
    g_3d_pf_ready = 1;
    return 1;
}

int nh3d_postfx_depth_fog(const Nh3dHost *h, float density,
                          float fog_z_near, float fog_z_far,
                          float proj_z_near, float proj_z_far,
                          const float *fog_rgb) {
    // Fail-closed validation BEFORE any GPU work (documented rc form: 0 =
    // success, 1 = refusal/failure; a refusal mutates nothing and touches no
    // resource - the scene target stays byte-identical). Numeric validation is
    // the single source of truth HERE (the hd_ wrapper only gates capability +
    // shape + trivial cases before FFI). Ordering note: !(x > y) also refuses
    // NaN operands closed (a NaN comparison is false), and isfinite catches the
    // rest defensively.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (h->scene_view == NULL) return 1;
    if (fog_rgb == NULL) return 1;
    if (!isfinite(density) || density < 0.0f) return 1;
    if (!isfinite(fog_z_near) || fog_z_near < 0.0f) return 1;
    if (!isfinite(fog_z_far) || !(fog_z_far > fog_z_near)) return 1;
    if (!isfinite(proj_z_near) || !(proj_z_near > 0.0f)) return 1;
    if (!isfinite(proj_z_far) || !(proj_z_far > proj_z_near)) return 1;
    if (!isfinite(fog_rgb[0]) || !isfinite(fog_rgb[1]) || !isfinite(fog_rgb[2])) return 1;
    if (!nh3d_pfog_ensure(h)) return 1;
    // Upload the fog params (layout documented: eight f32 fields, offsets
    // 0..28, no padding - matches the FogP struct field order exactly).
    float ub[8];
    ub[0] = density;
    ub[1] = fog_z_near;
    ub[2] = fog_z_far;
    ub[3] = proj_z_near;
    ub[4] = proj_z_far;
    ub[5] = fog_rgb[0];
    ub[6] = fog_rgb[1];
    ub[7] = fog_rgb[2];
    wgpuQueueWriteBuffer(h->queue, g_3d_pfub, 0, ub, 32u);
    // Render pass: LOAD the scene target (the rendered scene = the blend
    // destination), NO depth attachment (the depth texture is read-only via the
    // binding), draw the full-screen quad. The premultiplied blend state mixes
    // each fragment's fog output into the loaded scene content (documented
    // model: out = scene*(1-factor) + fog*factor).
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = WGPULoadOp_Load;
    cad.storeOp = WGPUStoreOp_Store;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pfpipe);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_pfbg, 0, NULL);
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_pfqb, 0, sizeof(kDepthQuad));
    wgpuRenderPassEncoderDraw(rp, 6, 1, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

// ---- U2 PCF soft shadows (round 103): percentage-closer filtering ----------
// See render3d_common.h's PCF section for the full sign-off contract (model,
// bias interaction, radius domain + rounding, cap-bit decision, delivery
// design, WGSL pre-verification note). Additive: the knob selects between two
// pipeline variants at draw time (the default variant untouched), and the viz
// entry adds its own lazy pass; no existing code path or resource usage
// changes. Single-threaded-main assumption matches the rest of the module.

// Round-103 main-pipeline PCF WGSL: the round-100 mesh module VERBATIM (same
// VsIn/VsOut/VP structs, same bindings 0-4, same vs_mesh) PLUS binding 5 (the
// PCFP uniform) and the fs_mesh_pcf fragment variant. Kept as a SEPARATE
// source string (not an edit of kMesh3dWgsl) so the DEFAULT pipeline's shader
// module stays byte-identical in source AND creation timing - the PCF module
// compiles lazily only when the knob is first enabled (abort-trap isolation:
// a parse failure here can never take down the default lane). Pre-verified on
// macOS arm64 / wgpu-native v29 via a standalone probe BEFORE shipping (module
// parse, the bounded nested tap loops, textureSampleCompare inside the guarded
// loop body, the 6-binding layout/pipeline/bind group, penumbra semantics).
static const char kMesh3dPcfWgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    "struct PCFP { radius: f32, texel: f32 };\n"
    // Round-104: the comparison bias reads from the shared BiasU uniform
    // (binding 6) instead of the baked 0.002 literal - DEFAULT module state
    // IS 0.002, byte-neutral for consumers that never call nh3d_shadow_set_bias.
    "struct BiasU { bias: f32 };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    "@group(0) @binding(5) var<uniform> pcf: PCFP;\n"
    "@group(0) @binding(6) var<uniform> biasu: BiasU;\n"
    "@vertex fn vs_mesh(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    return o;\n"
    "}\n"
    // PCF fragment: the round-100 Phase-C body with the single binary
    // textureSampleCompare replaced by the box average over the clamped
    // (2*round(radius)+1)^2 texel neighborhood (documented model in the
    // header). Bounded nested loops (constant 0..4 bounds, integer counters -
    // no dynamic-bound codegen), runtime radius guards, the SAME biased
    // reference (lsp.z - biasu.bias; the round-104 configurable knob, DEFAULT
    // 0.002 = the former baked literal) for EVERY tap (the bias shifts the
    // comparison reference uniformly, never the tap positions). cnt >= 1
    // always (the center tap passes every guard for radius >= 0), so acc/cnt
    // is safe.
    "@fragment fn fs_mesh_pcf(i: VsOut) -> @location(0) vec4f {\n"
    "    let albedo = textureSample(tex, samp, i.uv);\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vp.light), 0.0);\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let cref = i.lsp.z - biasu.bias;\n"
    "    var acc = 0.0;\n"
    "    var cnt = 0.0;\n"
    "    for (var j = 0i; j < 5i; j = j + 1i) {\n"
    "        let dy = j - 2i;\n"
    "        for (var k = 0i; k < 5i; k = k + 1i) {\n"
    "            let dx = k - 2i;\n"
    "            if (abs(f32(dx)) <= pcf.radius && abs(f32(dy)) <= pcf.radius) {\n"
    "                let su2 = su + vec2f(f32(dx), f32(dy)) * pcf.texel;\n"
    "                acc = acc + textureSampleCompare(shadow_tex, csamp, su2, cref);\n"
    "                cnt = cnt + 1.0;\n"
    "            }\n"
    "        }\n"
    "    }\n"
    "    let sh = acc / cnt;\n"
    "    let c = albedo.rgb * (vp.ambient + (1.0 - vp.ambient) * lam) * sh;\n"
    "    return vec4f(c, 1.0);\n"
    "}\n";

// Round-103 viz-PCF WGSL: the round-100 Phase-B viz module VERBATIM (same
// VsIn/VsOut, same vs_sviz vertex entry, same bindings 0-1) PLUS binding 2
// (the PCFP uniform), round-104 binding 3 (the shared BiasU uniform) and the
// fs_sviz_pcf fragment variant. Separate source
// string for the same isolation reason as kMesh3dPcfWgsl. Pre-verified on
// real Metal via the standalone probe (module parse, tap loops, the 3-binding
// layout/pipeline/bind group reusing the round-100 viz vertex layout).
static const char kShadowVizPcfWgsl[] =
    "struct VsIn { @location(0) sp: vec2f, @location(1) uv: vec2f, @location(2) rz: f32 };\n"
    "struct VsOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) rz: f32 };\n"
    "struct PCFP { radius: f32, texel: f32 };\n"
    // Round-104: the comparison bias reads from the shared BiasU uniform
    // (binding 3) instead of the baked 0.002 literal - DEFAULT module state
    // IS 0.002, byte-neutral for consumers that never call nh3d_shadow_set_bias.
    "struct BiasU { bias: f32 };\n"
    "@group(0) @binding(0) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(1) var csamp: sampler_comparison;\n"
    "@group(0) @binding(2) var<uniform> pcf: PCFP;\n"
    "@group(0) @binding(3) var<uniform> biasu: BiasU;\n"
    "@vertex fn vs_sviz(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.pos = vec4f(i.sp, 0.0, 1.0);\n"
    "    o.uv = i.uv;\n"
    "    o.rz = i.rz;\n"
    "    return o;\n"
    "}\n"
    // PCF fragment: identical tap model to fs_mesh_pcf (same biased reference
    // per tap, same clamped box average); writes the soft factor as grayscale.
    "@fragment fn fs_sviz_pcf(i: VsOut) -> @location(0) vec4f {\n"
    "    let cref = i.rz - biasu.bias;\n"
    "    var acc = 0.0;\n"
    "    var cnt = 0.0;\n"
    "    for (var j = 0i; j < 5i; j = j + 1i) {\n"
    "        let dy = j - 2i;\n"
    "        for (var k = 0i; k < 5i; k = k + 1i) {\n"
    "            let dx = k - 2i;\n"
    "            if (abs(f32(dx)) <= pcf.radius && abs(f32(dy)) <= pcf.radius) {\n"
    "                let su2 = i.uv + vec2f(f32(dx), f32(dy)) * pcf.texel;\n"
    "                acc = acc + textureSampleCompare(shadow_tex, csamp, su2, cref);\n"
    "                cnt = cnt + 1.0;\n"
    "            }\n"
    "        }\n"
    "    }\n"
    "    let f = acc / cnt;\n"
    "    return vec4f(f, f, f, 1.0);\n"
    "}\n";

/// Round 103: lazy one-time setup of the MAIN-pipeline PCF variant (8-byte
/// PCFP uniform buffer, bind group layout - bindings 0-4 MIRROR the
/// main pipeline's, binding 5 adds the PCFP uniform, round-104 binding 6 adds
/// the shared BiasU uniform - plus pipeline layout,
/// shader module from kMesh3dPcfWgsl, render pipeline with the fs_mesh_pcf
/// fragment entry, and a bind group reusing the core uniform/atlas/sampler/
/// shadow-view/comparison-sampler resources). Mirrors nh3d_dsample_ensure's
/// shape; idempotent; g_3d_pcf_ready set LAST so a partial failure can never
/// expose a half-built state. PRECONDITION: nh3d_ensure(h) succeeded (the bind
/// group binds the core resources nh3d_ensure created). Called ONLY from
/// nh3d_draw_mesh when the PCF knob is ON - the default path never reaches it.
static int nh3d_pcf_ensure(const Nh3dHost *h) {
    if (g_3d_pcf_ready) return 1;
    if (!nh3d_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_ubuf == NULL || g_3d_shview == NULL || g_3d_svsamp == NULL) return 0;
    // Round-104: the shared BiasU buffer must exist before the bind group
    // references it (fail closed on creation failure - same class as above).
    if (!nh3d_biasub_ensure(h)) return 0;
    // PCFP uniform buffer (8B: radius + texel, two plain f32 fields - no
    // padding trap; the C-side upload order matches exactly).
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = 8;
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_pcfub = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_pcfub == NULL) return 0;
    // Bind group layout: bindings 0-4 mirror the main pipeline's entries
    // (same types/visibility - binding 0 keeps Vertex|Fragment because vs_mesh
    // AND fs_mesh_pcf both read the VP uniform), binding 5 adds the PCFP
    // uniform (fragment-only), and round-104 binding 6 adds the shared BiasU
    // uniform (fragment-only; fs_mesh_pcf reads biasu.bias for the reference).
    WGPUBindGroupLayoutEntry be[7];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[4] = (WGPUBindGroupLayoutEntry){ .binding = 4, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    be[5] = (WGPUBindGroupLayoutEntry){ .binding = 5, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[6] = (WGPUBindGroupLayoutEntry){ .binding = 6, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 7;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    // Post-round-104: store the layout for the resize path's bind-group
    // rebuild (g_3d_pcfbg captures g_3d_shview at binding 3).
    g_3d_pcf_blay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dPcfWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL) return 0;
    // Vertex state: IDENTICAL to the main pipeline (stride 32, three
    // attributes - vs_mesh is verbatim from kMesh3dWgsl).
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    // BGRA8Unorm matches the scene target on all current hosts (same
    // convention as the main pipeline's color target state).
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mesh_pcf");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-pcf");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: IDENTICAL to the main pipeline (the PCF variant
    // draws through the SAME pass shape with the SAME depth attachment - a
    // mismatch would sit on a validation edge; v29 requires the format
    // declared, and stencil stays explicitly disabled per the main pipeline's
    // documented pattern).
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    g_3d_pipe_pcf = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pipe_pcf == NULL) return 0;
    // Bind group: bindings 0-4 bind the SAME core resources as the main
    // pipeline's g_3d_bg (same offsets/sizes), binding 5 the PCFP uniform.
    // Round-104: binding 6 binds the shared BiasU uniform.
    WGPUBindGroupEntry ge[7];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };  // part 13: effective atlas sampler
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = g_3d_shview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_pcfub, .offset = 0, .size = 8 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 7;
    g_3d_pcfbg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_pcfbg == NULL) return 0;
    g_3d_pcf_ready = 1;
    return 1;
}

/// Round 103: lazy one-time setup of the VIZ-PCF pass (max-sized probe quad
/// buffer, 8-byte PCFP uniform buffer, bind group layout - depth texture +
/// comparison sampler + PCFP uniform, the round-100 viz layout plus the
/// uniform, plus round-104 binding 3 the shared BiasU uniform - pipeline with
/// the fs_sviz_pcf fragment entry on the SAME
/// vertex layout (stride 20), and a bind group binding the shadow view + the
/// shared Less comparison sampler). The quad buffer is DEDICATED to this pass
/// (NOT reused from the round-100 viz pass: the pre-verification probe caught
/// that the shared buffer g_3d_svqb is created by nh3d_sviz_ensure only, so a
/// PCF-viz-first caller would write a NULL buffer - the dedicated buffer keeps
/// this lane fully isolated and interleave-free by construction). Mirrors
/// nh3d_sviz_ensure's shape; idempotent; g_3d_svp_ready set LAST. PRECONDITION:
/// nh3d_ensure + nh3d_shadow_ensure succeeded (the bind group binds the shadow
/// texture view).
static int nh3d_svizp_ensure(const Nh3dHost *h) {
    if (g_3d_svp_ready) return 1;
    if (!nh3d_ensure(h)) return 0;
    if (!nh3d_shadow_ensure(h)) return 0;
    if (h->scene_view == NULL || g_3d_shview == NULL) return 0;
    // Round-104: the shared BiasU buffer must exist before the bind group
    // references it (fail closed on creation failure - same class as above).
    if (!nh3d_biasub_ensure(h)) return 0;
    // Probe quad buffer (max-sized once, NH3D_MAX_SHADOW_PROBES probes * 6
    // verts * 5 floats - the round-100 viz buffer's shape, dedicated copy).
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = (uint64_t)NH3D_MAX_SHADOW_PROBES * 6u * 5u * sizeof(float);
    bd.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
    g_3d_svpqb = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_svpqb == NULL) return 0;
    // PCFP uniform buffer (8B: radius + texel).
    WGPUBufferDescriptor ubd = WGPU_BUFFER_DESCRIPTOR_INIT;
    ubd.size = 8;
    ubd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_svp_ub = wgpuDeviceCreateBuffer(h->device, &ubd);
    if (g_3d_svp_ub == NULL) return 0;
    // Bind group layout: the round-100 viz entries (depth texture + comparison
    // sampler) plus the PCFP uniform, plus round-104 binding 3 (the shared
    // BiasU uniform; fs_sviz_pcf reads biasu.bias for the reference).
    WGPUBindGroupLayoutEntry be[4];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 4;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    // Post-round-104: store the layout for the resize path's bind-group
    // rebuild (g_3d_svp_bg captures g_3d_shview at binding 0).
    g_3d_svp_blay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kShadowVizPcfWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL) return 0;
    // Vertex layout: sp vec2f @0, uv vec2f @8, rz f32 @16 - stride 20, the
    // round-100 viz layout (vs_sviz is verbatim from kShadowVizWgsl).
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 8, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32, .offset = 16, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 20; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_sviz");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    // BGRA8Unorm matches the scene target on all current hosts (same
    // convention as the round-100 viz pipeline).
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_sviz_pcf");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-shadow-viz-pcf-pipeline");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    // No depth-stencil state (samples only) and no culling (screen-space quads)
    // - same shape as the round-100 viz pipeline.
    rpd.primitive.cullMode = WGPUCullMode_None;
    g_3d_svp_pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_svp_pipe == NULL) return 0;
    // Bind group: shadow view + the shared Less comparison sampler + PCFP.
    // Round-104: binding 3 binds the shared BiasU uniform.
    WGPUBindGroupEntry ge[4];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .textureView = g_3d_shview };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .sampler = g_3d_svsamp };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .buffer = g_3d_svp_ub, .offset = 0, .size = 8 };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 4;
    g_3d_svp_bg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_svp_bg == NULL) return 0;
    g_3d_svp_ready = 1;
    return 1;
}

int nh3d_shadow_set_pcf(const Nh3dHost *h, int enabled, float radius) {
    // Fail-closed validation BEFORE any state mutation or GPU work (a refusal
    // leaves the module state byte-identical and touches no resource - the
    // behavioral no-mutation proof lives in scripts/host-depth-check.sh
    // section N). Ordering note: the domain comparisons refuse NaN closed (a
    // NaN comparison is false) alongside the explicit isfinite guard.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (enabled != 0 && enabled != 1) return 1;
    if (!isfinite(radius) || radius < NH3D_PCF_RADIUS_MIN || radius > NH3D_PCF_RADIUS_MAX) return 1;
    g_3d_pcf_on = enabled;
    // Effective radius: round HALF-UP ((int)(radius + 0.5f) for radius >= 0;
    // 0.4 -> 0, 0.5 -> 1, 1.4 -> 1, 1.5 -> 2 - documented in the header).
    g_3d_pcf_r = (float)(int)(radius + 0.5f);
    // NO invalidation clear (documented contrast with the light/volume
    // setters): PCF changes how the shadow map is CONSUMED, not its contents -
    // there is nothing stale to clear.
    return 0;
}

int nh3d_shadow_viz_pcf(const Nh3dHost *h, const float *probes, uint64_t nprobes,
                        const float *view_proj, float radius) {
    // Round 108: the slot-0 wrapper over nh3d_shadow_viz_pcf_at (the former
    // singleton behavior - byte-neutral for every existing consumer).
    return nh3d_shadow_viz_pcf_at(h, probes, nprobes, view_proj, radius, 0);
}

/// Round 108 (multi-light slots): PCF visualization of ONE slot's shadow map.
/// Identical contract to nh3d_shadow_viz_pcf except the slot parameter (out-of-
/// range slot refused closed BEFORE any GPU work; scene target untouched;
/// per-slot dedicated bind group, lazy - the R103 dedicated-buffer lesson).
int nh3d_shadow_viz_pcf_at(const Nh3dHost *h, const float *probes, uint64_t nprobes,
                           const float *view_proj, float radius, int slot) {
    // Fail-closed refusals BEFORE any GPU work (same forms as nh3d_shadow_viz
    // plus the radius domain; a refusal leaves the scene target untouched -
    // not even the pass's clear runs).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (h->scene_view == NULL) return 1;
    if (probes == NULL || view_proj == NULL) return 1;
    if (nprobes == 0 || nprobes > NH3D_MAX_SHADOW_PROBES) return 1;
    if (!isfinite(radius) || radius < NH3D_PCF_RADIUS_MIN || radius > NH3D_PCF_RADIUS_MAX) return 1;
    // Round 108: slot validation BEFORE any GPU work (fail closed).
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    if (!nh3d_svizp_ensure(h)) return 1;
    // Round 108: slot 1's resources + dedicated viz-PCF bind group (lazy).
    WGPUBindGroup sbg = g_3d_svp_bg;
    if (slot == 1) {
        if (!nh3d_shadow_ensure_slot1(h)) return 1;
        if (g_3d_svpbg1 == NULL) g_3d_svpbg1 = nh3d_rebind_svizp(h, g_3d_shview1);
        sbg = g_3d_svpbg1;
        if (sbg == NULL) return 1;
    }
    // Upload the PCF params (effective radius rounded half-up + the shadow
    // map's texel size from g_3d_sh_res - one source of truth; post-round-104
    // module state, NH3D_SHADOW_RES by default).
    float pub[2];
    pub[0] = (float)(int)(radius + 0.5f);
    pub[1] = 1.0f / (float)g_3d_sh_res;
    wgpuQueueWriteBuffer(h->queue, g_3d_svp_ub, 0, pub, 8u);
    // Round-104: upload the CURRENT comparison bias (the PCFP per-call pattern;
    // nh3d_svizp_ensure guarantees g_3d_biasub exists). Default = the round-100
    // baked 0.002 - byte-neutral for consumers that never call the setter.
    // ROUND 108: the NAMED slot's bias (slot 0 = the former default).
    float bu[2];
    bu[0] = g_3d_shl_bias[slot];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    // Probe processing: IDENTICAL to nh3d_shadow_viz (light-space uv/rz via
    // the convention VP - the SAME matrix the shadow pass uploaded - main-view
    // screen placement, skip rules for out-of-frustum/viewport probes).
    // Duplicated rather than refactored (additive-only discipline: the
    // round-100 viz entry stays untouched). ROUND 108: the NAMED slot's matrix.
    float lvp[16];
    nh3d_shadow_viewproj_at(slot, lvp);
    static float qv_pcf[NH3D_MAX_SHADOW_PROBES * 6 * 5];
    uint64_t drawn = 0;
    float Wf = (float)h->width;
    float Hf = (float)h->height;
    for (uint64_t i = 0; i < nprobes; i++) {
        float p[3] = { probes[i * 3u], probes[i * 3u + 1u], probes[i * 3u + 2u] };
        // Light-space sample data via the convention VP (ortho: w = 1).
        float lc[4];
        lc[0] = lvp[0] * p[0] + lvp[4] * p[1] + lvp[8] * p[2] + lvp[12];
        lc[1] = lvp[1] * p[0] + lvp[5] * p[1] + lvp[9] * p[2] + lvp[13];
        lc[2] = lvp[2] * p[0] + lvp[6] * p[1] + lvp[10] * p[2] + lvp[14];
        float u = lc[0] * 0.5f + 0.5f;
        float v = 0.5f - lc[1] * 0.5f;   // framebuffer row 0 / texture v 0 = TOP row
        float rz = lc[2];
        // Main-view screen position via the caller's view_proj.
        float sc[4];
        sc[0] = view_proj[0] * p[0] + view_proj[4] * p[1] + view_proj[8] * p[2] + view_proj[12];
        sc[1] = view_proj[1] * p[0] + view_proj[5] * p[1] + view_proj[9] * p[2] + view_proj[13];
        sc[2] = view_proj[2] * p[0] + view_proj[6] * p[1] + view_proj[10] * p[2] + view_proj[14];
        sc[3] = view_proj[3] * p[0] + view_proj[7] * p[1] + view_proj[11] * p[2] + view_proj[15];
        if (sc[3] <= 0.0f) continue;   // behind the camera / degenerate w
        float nx = sc[0] / sc[3];
        float ny = sc[1] / sc[3];
        if (nx < -1.0f || nx > 1.0f || ny < -1.0f || ny > 1.0f) continue;   // outside the frustum
        float pxf = (nx * 0.5f + 0.5f) * Wf;
        float pyf = (0.5f - ny * 0.5f) * Hf;
        if (pxf < 0.0f || pxf >= Wf || pyf < 0.0f || pyf >= Hf) continue;   // outside the viewport
        // 5x5-pixel quad centered on the probe's pixel (same geometry as the
        // round-100 viz pass).
        int fx = (int)pxf;
        int fy = (int)pyf;
        float x0 = ((float)(fx - 2) / Wf) * 2.0f - 1.0f;
        float x1 = ((float)(fx + 3) / Wf) * 2.0f - 1.0f;
        float y0 = 1.0f - ((float)(fy - 2) / Hf) * 2.0f;
        float y1 = 1.0f - ((float)(fy + 3) / Hf) * 2.0f;
        float *q = qv_pcf + drawn * 30u;
        // Two CCW triangles covering [x0,x1] x [y1,y0] (y0 > y1: top edge).
        float verts6[6][5] = {
            { x0, y1, u, v, rz }, { x1, y1, u, v, rz }, { x1, y0, u, v, rz },
            { x0, y1, u, v, rz }, { x1, y0, u, v, rz }, { x0, y0, u, v, rz },
        };
        for (int k = 0; k < 6; k++) {
            for (int c = 0; c < 5; c++) q[k * 5u + (uint64_t)c] = verts6[k][c];
        }
        drawn = drawn + 1u;
    }
    // Skip the write entirely when every probe was skipped (same guard as the
    // round-100 viz pass); the draw below then issues 0 vertices (a valid
    // no-op - the clear above already did the pass's job for that case).
    if (drawn > 0) {
        wgpuQueueWriteBuffer(h->queue, g_3d_svpqb, 0, qv_pcf, (size_t)(drawn * 30u * sizeof(float)));
    }
    // Render pass: IDENTICAL shape to nh3d_shadow_viz (clear the scene target
    // to black, draw the probe quads with the PCF fragment stage, no depth
    // attachment - samples only).
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = WGPULoadOp_Clear;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_svp_pipe);
    // Round 108: the NAMED slot's dedicated bind group (slot 0 = g_3d_svp_bg).
    wgpuRenderPassEncoderSetBindGroup(rp, 0, sbg, 0, NULL);
    if (drawn > 0) {
        wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_svpqb, 0, (size_t)(drawn * 30u * sizeof(float)));
        wgpuRenderPassEncoderDraw(rp, (uint32_t)(drawn * 6u), 1, 0, 0);
    }
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

// ---- U2 GPU-lane PBR (round 107): Cook-Torrance GGX -------------------------
// See render3d_common.h's PBR section for the full sign-off contract (formula
// mapping table with material.blood line references, view-direction derivation
// math, degenerate table with documented divergences, cap-bit decision,
// delivery design, abort-trap note). Additive: the default pipeline and every
// existing entry are untouched; the PBR variant is created lazily and fails
// closed within the draw. Single-threaded-main assumption matches the module.
// The WGSL below was PRE-VERIFIED on macOS arm64 / wgpu-native v29 via a
// standalone real-Metal probe BEFORE shipping (the house abort trap: wgpu-native
// panics the process on WGSL parse errors and native-layer validation errors -
// probe record: scripts/host-depth-check.sh header).

// Round-107 PBR WGSL: the round-100 Phase-C mesh module VERBATIM (same VsIn,
// same VP/BiasU structs, same bindings 0-4, same vs_mesh vertex entry PLUS one
// new interpolant - the object-space position @location(3), needed for the
// per-pixel view-direction reconstruction) plus binding 5 (the MatU material
// uniform) and the fs_mesh_pbr fragment entry - a LINE-BY-LINE port of
// runtime/material.blood pbr_shade (:119-185; every comment cites the mirrored
// line). Separate source string for the same isolation reason as
// kMesh3dPcfWgsl: the default module is never recompiled by the opt-in.
static const char kMesh3dPbrWgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f };\n"
    // Round 107: @location(3) pos carries the fragment's OBJECT-SPACE position
    // (the vertex stream's own coordinate - vp maps object -> clip, so the
    // reconstructed view direction lives in the SAME space as the normals).
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f, @location(3) pos: vec3f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    // MatU: sixteen plain f32 fields (the FogP no-padding-trap pattern; offsets
    // 0..60, size 64 - the C-side upload order matches exactly): material
    // albedo/metallic/roughness + the extracted camera position (deviation W5)
    // + the R112 emission triplet (er/eg/eb - the mat_shade_pbr:199 parity term).
    // Round-134: the former pad4 slot (@60) is now the KHR_materials_unlit
    // flag (0.0/1.0 f32) - NO size change; fs_mesh_pbr consumes it below.
    // Round-135: the former pad0 slot (@12) is now the albedo ALPHA factor -
    // fs_mesh_pbr still IGNORES it (the PBR variant emits opaque alpha 1.0;
    // composed PBR+translucent variants are a documented deferral); the
    // rename is codegen-neutral (probe-measured framediff=0).
    // Arc C part 11: the former pad1 slot (@24) is now occ_strength (consumed
    // by fs_mesh_pbr below; DEFAULT 1.0 = inert with the white-default OCC
    // texture - probe-measured framediff=0 old-vs-new at default state).
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    // Bindings 1/2 (atlas/sampler) stay declared and bound for layout symmetry
    // with the main/PCF pipelines; fs_mesh_pbr reads the material albedo from
    // MatU INSTEAD (deviation W3 - exact cross-lane parity, no u8 quantization
    // layer). Unused bind group entries are legal WebGPU (pre-verified).
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    "@group(0) @binding(5) var<uniform> matu: MatU;\n"
    "@group(0) @binding(6) var<uniform> biasu: BiasU;\n"
    // Arc C part 11 (slot textures): bindings 7/8/9 carry the MR/OCC/EMI slot
    // textures. fs_mesh_pbr consumes ALL THREE: mr_tex feeds the GGX entry
    // per-texel (metallic = B channel, roughness = G channel - glTF's packing;
    // factor x texel composition, the sw3d lane's op order), occ_tex scales
    // the additive ambient FLOOR only, emi_tex multiplies the emission factors
    // (survives every return path including unlit - emission is not a light).
    // The PBR layout carries its OWN 10-entry variant (bindings 5/6 swap
    // MatU/BiasU vs the main layout - the standing R107 shape extended).
    // WHITE-DEFAULT DEGENERACY (probe-measured framediff=0): mrt.b/g = 1 ->
    // m/r unchanged IEEE-exactly; oct.r = 1 -> ao = 1 -> base*(1*ambient) ==
    // base*ambient IEEE-exactly; emt.rgb = 1 -> emv unchanged.
    "@group(0) @binding(7) var mr_tex: texture_2d<f32>;\n"
    "@group(0) @binding(8) var occ_tex: texture_2d<f32>;\n"
    "@group(0) @binding(9) var emi_tex: texture_2d<f32>;\n"
    // Arc C part 13 (slot samplers): bindings 11/12/13 carry the MR/OCC/EMI
    // slot SAMPLERS; fs_mesh_pbr consumes ALL THREE (mr_samp feeds the GGX
    // entry's per-texel sample, occ_samp the ambient floor, emi_samp the
    // emission multiply). The DEFAULT captures bind h->sampler ITSELF
    // (neutrality by construction).
    "@group(0) @binding(11) var mr_samp: sampler;\n"
    "@group(0) @binding(12) var occ_samp: sampler;\n"
    "@group(0) @binding(13) var emi_samp: sampler;\n"
    "@vertex fn vs_mesh(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    o.pos = i.pos;\n"
    "    return o;\n"
    "}\n"
    // fs_mesh_pbr: the pbr_shade port. Kernel body mirrors material.blood
    // :119-185 EXACTLY (op order included - IEEE rounding commutes only with
    // identical order); the host-lane composition wraps it (deviations W1/W2:
    // additive ambient floor on albedo - sw3d precedent - and the SAME shadow
    // factor multiplication as fs_mesh).
    "@fragment fn fs_mesh_pbr(i: VsOut) -> @location(0) vec4f {\n"
    // Coefficient clamp - material.blood:121-122 (m<0 -> 0, m>1 -> 1, else m;
    // WGSL clamp is identical for finite inputs; the C-side setter refuses
    // non-finite values, so NaN never reaches this shader).
    // Arc C part 11 (MR slot): per-texel metallic/roughness - glTF packs
    // metallic in BLUE, roughness in GREEN (R unused); factor x texel
    // composition per spec (the sw3d lane's met/rou construction verbatim:
    // mat.metallic * (mr_texel.b), mat.roughness * (mr_texel.g), THEN the
    // kernel's standing clamp - the CPU lane passes the raw product to
    // pbr_shade which clamps at :121-122, so the clamp stays HERE and the
    // product order matches exactly). The white-default texture (b=g=1)
    // reduces m/r to the flat factors IEEE-exactly (x * 1.0).
    "    let mrt = textureSample(mr_tex, mr_samp, i.uv);\n"  // part 13: MR slot sampler
    "    let m = clamp(matu.metallic * mrt.b, 0.0, 1.0);\n"
    "    let r = clamp(matu.roughness * mrt.g, 0.0, 1.0);\n"
    "    let base = vec3f(matu.ar, matu.ag, matu.ab);\n"
    // R112 emission vector - mat_shade_pbr:199's per-channel addition term
    // (c.x + m.emission_r etc.). PASS-THROUGH: NO clamp here, mirroring the CPU
    // contract EXACTLY (material.blood:199 adds the raw f32 fields verbatim -
    // negative/>1 values shade verbatim and the UNORM store clamps, the Q5
    // documented class); the C-side setter refuses non-finite values first.
    // Arc C part 11 (EMI slot): the EMI texel MULTIPLIES the factors (one
    // sample feeds all three channels - the sw3d lane's construction); sampled
    // BEFORE the unlit branch so the multiply rides EVERY return path (emission
    // is not a light - it survives unlit, the established convention).
    "    let emt = textureSample(emi_tex, emi_samp, i.uv);\n"  // part 13: EMI slot sampler
    "    let emv = vec3f(matu.er, matu.eg, matu.eb) * emt.rgb;\n"
    // Round-134 (KHR_materials_unlit on the PBR variant): the flag returns
    // base + emission DIRECTLY - no kernel, no ambient floor, no shadow
    // modulation (the sw3d lane's fb_draw_mesh_3d_sw_pbr_mat unlit semantics
    // mirrored: "albedo term plus emission, directly"). ONE unlit vocabulary
    // spans both GPU fragment stages (the R133 shadow-slot principle). The
    // DEFAULT state (unlit off) never reaches this branch - the standing Q/T
    // parity baselines are untouched by construction; the early return sits
    // BEFORE every guard so the degenerate table stays kernel-only.
    "    if (matu.unlit > 0.5) {\n"
    "        return vec4f(base + emv, 1.0);\n"
    "    }\n"
    // View direction (deviation W5): per-pixel reconstruction from the extracted
    // camera position (MatU.cam*) minus the fragment's object-space position.
    // Light (deviation W6, sw3d precedent): the per-draw uniform serves BOTH
    // kernel roles - light_dir = normalize(lraw) below, light_color = lraw RAW
    // in the diffuse/specular multipliers (fb_draw_mesh_3d_sw_pbr's call shape:
    // pbr_shade(..., vd, ln, light, ...)).
    "    let vraw = vec3f(matu.camx, matu.camy, matu.camz) - i.pos;\n"
    "    let lraw = vp.light;\n"
    // Degenerate-input guard BEFORE normalizing - material.blood:126-128 (zero-
    // length normal/view/light -> base color; len <= 0 <=> dot(v,v) <= 0 for
    // finite vectors). Zero-view is unreachable in a rendered fragment (it
    // would sit exactly AT the camera position); kept as defense mirroring the
    // CPU degenerate table.
    "    if (dot(i.nrm, i.nrm) <= 0.0 || dot(vraw, vraw) <= 0.0 || dot(lraw, lraw) <= 0.0) {\n"
    // R112: emission rides EVERY return path exactly like mat_shade_pbr:199
    // adds it to EVERY pbr_shade return (here: base-color fallback + em).
    "        return vec4f(base + emv, 1.0);\n"
    "    }\n"
    "    let n = normalize(i.nrm);\n"
    "    let v = normalize(vraw);\n"
    "    let l = normalize(lraw);\n"
    "    let nol = dot(n, l);\n"
    "    let nov = dot(n, v);\n"
    // Facing guard - material.blood:136 (backface or edge-on -> zero; the spec
    // denominator 4*N.L*N.V would divide by zero without it).
    "    if (nol <= 0.0 || nov <= 0.0) {\n"
    // R112: the CPU lane returns v3(0+er, 0+eg, 0+eb) here (:136 zero + :199
    // addition); IEEE 0.0+x == x for every finite x (the -0.0 sign case is
    // erased by the UNORM store anyway), so emv alone is byte-identical.
    "        return vec4f(emv, 1.0);\n"
    "    }\n"
    "    let hraw = v + l;\n"
    // H-degenerate defense - material.blood:140-143 (V == -L forces N.V = -N.L,
    // unreachable after the facing guard; kept with a diffuse-only result).
    "    if (dot(hraw, hraw) == 0.0) {\n"
    "        let d = base * ((1.0 - m) * nol);\n"
    // R112: diffuse-only result + em (SAME op order as :141-142 then :199).
    "        return vec4f(d * vp.light + emv, 1.0);\n"
    "    }\n"
    "    let h = normalize(hraw);\n"
    "    let noh = dot(n, h);\n"
    "    let voh = dot(v, h);\n"
    // Cosine clamps for formula stability - material.blood:148-151.
    "    let nohc = clamp(noh, 0.0, 1.0);\n"
    "    let vohc = clamp(voh, 0.0, 1.0);\n"
    "    let nolc = clamp(nol, 0.0, 1.0);\n"
    "    let novc = clamp(nov, 0.0, 1.0);\n"
    "    let a = r * r;\n"
    "    let a2 = a * a;\n"
    // D: GGX/Trowbridge-Reitz - material.blood:152-158 (pi = 3.14159265, the
    // engine constant; den <= 0 only for the perfect-mirror delta (a == 0 and
    // N.H == 1) -> documented base-color fallback, pinned).
    "    let den = nohc * nohc * (a2 - 1.0) + 1.0;\n"
    "    if (den <= 0.0) {\n"
    // R112: mirror-delta base-color fallback + em (same op order as :156-157
    // then :199).
    "        return vec4f(base + emv, 1.0);\n"
    "    }\n"
    "    let PI: f32 = 3.14159265;\n"
    "    let d_ggx = a2 / (PI * den * den);\n"
    // G: separable exact Smith-GGX masking - material.blood:161-163 (x > 0 is
    // guaranteed by the facing guard, so both denominators are positive).
    "    let gl = (2.0 * nolc) / (nolc + sqrt(a2 + (1.0 - a2) * nolc * nolc));\n"
    "    let gv = (2.0 * novc) / (novc + sqrt(a2 + (1.0 - a2) * novc * novc));\n"
    "    let g = gl * gv;\n"
    // F: Schlick Fresnel, per channel, F0 = mix(0.04, albedo, metallic) -
    // material.blood:165-172.
    "    let u = 1.0 - vohc;\n"
    "    let u5 = u * u * u * u * u;\n"
    "    let f0r = 0.04 * (1.0 - m) + base.r * m;\n"
    "    let f0g = 0.04 * (1.0 - m) + base.g * m;\n"
    "    let f0b = 0.04 * (1.0 - m) + base.b * m;\n"
    "    let fr = f0r + (1.0 - f0r) * u5;\n"
    "    let fg = f0g + (1.0 - f0g) * u5;\n"
    "    let fb = f0b + (1.0 - f0b) * u5;\n"
    // Diffuse: house Lambert convention scaled by (1 - metallic) -
    // material.blood:174-177 (SAME left-to-right multiplication order).
    "    let kd = (1.0 - m) * nolc;\n"
    "    let dr = base.r * kd * vp.light.x;\n"
    "    let dg = base.g * kd * vp.light.y;\n"
    "    let db = base.b * kd * vp.light.z;\n"
    // Specular: D * G * F / (4 N.L N.V) - material.blood:180-183 (all factors
    // positive after the guards, so the division is safe).
    "    let inv = 1.0 / (4.0 * nolc * novc);\n"
    "    let sr = d_ggx * g * fr * inv * vp.light.x;\n"
    "    let sg = d_ggx * g * fg * inv * vp.light.y;\n"
    "    let sb = d_ggx * g * fb * inv * vp.light.z;\n"
    "    let lit = vec3f(dr + sr, dg + sg, db + sb);\n"
    // Host-lane composition (deviations W1/W2): the SAME shadow factor as
    // fs_mesh (biased textureSampleCompare, Less) MULTIPLIES the final shading
    // exactly like the Lambert path, and the ambient floor is ADDITIVE on
    // albedo (sw3d precedent: out = base*ambient + pbr_shade(...)). With the
    // witness scenes' all-lit map (factor exactly 1.0) the output reduces to
    // base*ambient + lit - the bare kernel plus the documented floor.
    // Arc C part 11 (OCC slot): ao scales the additive ambient FLOOR only -
    // the sw3d PBR entry's construction verbatim (sr = br * (ao * ambient) +
    // lit.x + er: the ao*ambient product FIRST, then base x it - the op order
    // mirrored exactly; the GGX kernel itself never sees ao). Sampled AFTER
    // the unlit early return (unlit keeps no ambient term to occlude - the
    // sw3d "AO is inert when unlit" parity). The white-default texel (r=1)
    // reduces ao to 1 and base*(1*ambient) to base*ambient IEEE-exactly.
    "    let oct = textureSample(occ_tex, occ_samp, i.uv);\n"  // part 13: OCC slot sampler
    "    let ao = 1.0 + (oct.r - 1.0) * matu.occ_strength;\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, su, i.lsp.z - biasu.bias);\n"
    "    let c = (base * (ao * vp.ambient) + lit) * sh;\n"
    // R112 (deviation W7): emission ADDS AFTER the host-lane composition -
    // unshadowed and unfloored, mirroring mat_shade_pbr:199 which adds emission
    // AFTER pbr_shade returns (the CPU lane has no shadow/ambient inputs to the
    // kernel, so its emission is outside everything too; self-emissive light is
    // physically unshadowed). At the witness scenes' all-lit map (factor 1.0)
    // and ambient 0 the output reduces to lit + emv - the bare kernel plus the
    // parity term, SAME left-to-right op order as the oracle's kernel+em.
    "    return vec4f(c + emv, 1.0);\n"
    "}\n";

/// Round 107: extract the CAMERA POSITION from a view-proj matrix (column-major
/// 16 floats) into out[3]. Math (documented in render3d_common.h, deviation
/// W5): for vp = P * A with A affine (the engine's mat4_perspective *
/// mat4_look_at * mat4_rot_y family; P's GL-style layout has m[3] = m[7] =
/// m[15] = 0), the shading-space camera position C satisfies A*[C,1] =
/// [0,0,0,1], hence rows {0,1,3} of vp dotted with [C,1] are ALL zero (rows
/// 0/1 of vp are scaled rows 0/1 of A; row 3 of vp = -A[2,:]). The solution is
/// the null vector of the 3x4 matrix [row0; row1; row3], computed by the
/// 3x3-minor expansion n[k] = (-1)^k det(minor_k) (the generalized cross
/// product: n is orthogonal to every row, so [C,1] proportional to n whenever
/// the system has a 1-dimensional null space); C = n.xyz / n.w. FAIL-CLOSED
/// (returns 0, caller refuses the draw): a rank-deficient system (every minor
/// ~0 - singular model/view) or a w-degenerate null vector (|n.w| negligible -
/// e.g. an ORTHOGRAPHIC vp, whose camera sits at infinity; the PBR lane
/// documents perspective cameras only). The extraction is exact f32 arithmetic
/// for well-formed vp; near-degenerate inputs produce garbage cam and are the
/// caller's error territory (fail-closed covers exact degeneracy).
static int nh3d_vp_cam(const float *vp, float *out) {
    float r0[4] = { vp[0],  vp[4],  vp[8],  vp[12] };
    float r1[4] = { vp[1],  vp[5],  vp[9],  vp[13] };
    float r3[4] = { vp[3],  vp[7],  vp[11], vp[15] };
    float n[4];
    float mx = 0.0f;
    for (int k = 0; k < 4; k++) {
        int c[3];
        int nc = 0;
        for (int j = 0; j < 4; j++) { if (j != k) { c[nc] = j; nc = nc + 1; } }
        float a00 = r0[c[0]], a01 = r0[c[1]], a02 = r0[c[2]];
        float a10 = r1[c[0]], a11 = r1[c[1]], a12 = r1[c[2]];
        float a20 = r3[c[0]], a21 = r3[c[1]], a22 = r3[c[2]];
        float det = a00 * (a11 * a22 - a12 * a21)
                  - a01 * (a10 * a22 - a12 * a20)
                  + a02 * (a10 * a21 - a11 * a20);
        n[k] = (k & 1) ? -det : det;
        float ak = fabsf(n[k]);
        if (ak > mx) mx = ak;
    }
    // Rank-deficient system: every minor vanishes (no unique null direction).
    if (mx < 1e-12f) return 0;
    // w-degenerate null vector: the camera sits at infinity (ortho vp family).
    if (fabsf(n[3]) < mx * 1e-9f) return 0;
    out[0] = n[0] / n[3];
    out[1] = n[1] / n[3];
    out[2] = n[2] / n[3];
    return 1;
}

/// Round 107: lazy one-time setup of the MAIN-pipeline PBR variant (64-byte
/// MatU uniform buffer - R112 grew it from 48 with the er/eg/eb emission
/// triplet, bind group layout - bindings 0-4 MIRROR the main
/// pipeline's, binding 5 adds the MatU uniform, binding 6 the shared BiasU
/// uniform - plus pipeline layout, shader module from kMesh3dPbrWgsl, render
/// pipeline with the fs_mesh_pbr fragment entry, and a bind group reusing the
/// core uniform/atlas/sampler/shadow-view/comparison-sampler resources).
/// Mirrors nh3d_pcf_ensure's shape; idempotent; g_3d_pbr_ready is set LAST so
/// a partial failure can never expose a half-built state. PRECONDITION:
/// nh3d_ensure(h) succeeded (the bind group binds the core resources
/// nh3d_ensure created). Called ONLY from nh3d_draw_mesh when the material
/// knob is ON - the default path never reaches it.
static int nh3d_pbr_ensure(const Nh3dHost *h) {
    if (g_3d_pbr_ready) return 1;
    if (!nh3d_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_ubuf == NULL || g_3d_shview == NULL || g_3d_svsamp == NULL) return 0;
    // The shared BiasU buffer must exist before the bind group references it
    // (fail closed on creation failure - same class as above; the round-103
    // cross-lane NULL-buffer trap cannot reach it).
    if (!nh3d_biasub_ensure(h)) return 0;
    // Round-134: the MatU uniform buffer comes from the SHARED helper now
    // (nh3d_ensure creates it eagerly on its critical path; this call is the
    // idempotent create-or-reuse - ONE buffer object serves the default
    // Lambert stage AND the PBR variant, the single-source-of-truth shape the
    // R107 setter family always implied). 64B: sixteen plain f32 fields - the
    // FogP no-padding-trap pattern; the C-side upload order matches exactly;
    // the R112 growth appended er/eg/eb/pad at offsets 48..60 (R134 renamed
    // pad4 to unlit - NO size change; the binding-5 entry size follows in
    // BOTH bind-group creation sites below).
    if (!nh3d_matub_ensure(h)) return 0;
    // Bind group layout: bindings 0-4 mirror the main pipeline's entries
    // (same types/visibility - binding 0 keeps Vertex|Fragment because vs_mesh
    // AND fs_mesh_pbr both read the VP uniform), binding 5 adds the MatU
    // uniform (fragment-only), binding 6 adds the shared BiasU uniform
    // (fragment-only; fs_mesh_pbr reads biasu.bias for the comparison
    // reference). Identical in SHAPE to the PCF variant's layout (both swap
    // one 8B uniform for another at binding 5).
    // Arc C part 11: bindings 7/8/9 extend the layout with the MR/OCC/EMI slot
    // textures (the SAME entry shape as the main layout's - Float sampleType,
    // 2D, fragment-only; fs_mesh_pbr consumes all three).
    // Arc C part 13: bindings 11/12/13 add the MR/OCC/EMI slot SAMPLERS (the
    // binding-2 entry shape verbatim; fs_mesh_pbr consumes all three through
    // mr_samp/occ_samp/emi_samp).
    WGPUBindGroupLayoutEntry be[13];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[4] = (WGPUBindGroupLayoutEntry){ .binding = 4, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    be[5] = (WGPUBindGroupLayoutEntry){ .binding = 5, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[6] = (WGPUBindGroupLayoutEntry){ .binding = 6, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[7] = (WGPUBindGroupLayoutEntry){ .binding = 7, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[8] = (WGPUBindGroupLayoutEntry){ .binding = 8, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[9] = (WGPUBindGroupLayoutEntry){ .binding = 9, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[10] = (WGPUBindGroupLayoutEntry){ .binding = 11, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[11] = (WGPUBindGroupLayoutEntry){ .binding = 12, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[12] = (WGPUBindGroupLayoutEntry){ .binding = 13, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 13;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    // Store the layout for the resize path's bind-group rebuild (g_3d_pbgb
    // captures g_3d_shview at binding 3 - the round-104 discipline).
    g_3d_pbr_blay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dPbrWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL) return 0;
    // Vertex state: IDENTICAL to the main pipeline (stride 32, three
    // attributes - vs_mesh is verbatim from kMesh3dPbrWgsl plus the pos
    // interpolant, which reads the SAME location-0 attribute).
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    // BGRA8Unorm matches the scene target on all current hosts (same
    // convention as the main pipeline's color target state).
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mesh_pbr");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-pbr");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: IDENTICAL to the main pipeline (the PBR variant
    // draws through the SAME pass shape with the SAME depth attachment).
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    g_3d_pipe_pbr = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pipe_pbr == NULL) return 0;
    // Bind group: bindings 0-4 bind the SAME core resources as the main
    // pipeline's g_3d_bg (same offsets/sizes), binding 5 the MatU uniform,
    // binding 6 the shared BiasU uniform. Arc C part 11: bindings 7/8/9 the
    // CURRENT slot views (white defaults until a setter replaces them; the
    // rebind helper recaptures them live on every resize rebuild).
    // Arc C part 13: binding 2 the EFFECTIVE atlas sampler; bindings 11/12/13
    // the EFFECTIVE slot samplers (live reads).
    WGPUBindGroupEntry ge[13];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = g_3d_shview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .textureView = g_3d_slot_mr_view };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .textureView = g_3d_slot_occ_view };
    ge[9] = (WGPUBindGroupEntry){ .binding = 9, .textureView = g_3d_slot_emi_view };
    ge[10] = (WGPUBindGroupEntry){ .binding = 11, .sampler = nh3d_eff_slot_samp(h, 0) };
    ge[11] = (WGPUBindGroupEntry){ .binding = 12, .sampler = nh3d_eff_slot_samp(h, 2) };
    ge[12] = (WGPUBindGroupEntry){ .binding = 13, .sampler = nh3d_eff_slot_samp(h, 3) };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 13;
    g_3d_pbgb = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_pbgb == NULL) return 0;
    g_3d_pbr_ready = 1;
    return 1;
}

int nh3d_set_material(const Nh3dHost *h, float ar, float ag, float ab,
                      float metallic, float roughness) {
    // Fail-closed validation BEFORE any state mutation or GPU work (a refusal
    // leaves the module state byte-identical and touches no resource - the
    // behavioral no-mutation proof lives in scripts/host-depth-check.sh
    // section Q). NON-FINITE values refuse closed (the isfinite guards catch
    // NaN/inf). OUT-OF-DOMAIN finite metallic/roughness are ACCEPTED and
    // CLAMPED in the shader EXACTLY like pbr_shade (:121-122) - documented
    // deviation from the refuse-out-of-domain setter convention (see the
    // header): the parity target's contract IS the clamp (R87 suite 2d pins
    // the equivalences), so refusing here would make the GPU lane unable to
    // reproduce the CPU lane's documented behavior. Albedo accepts ANY finite
    // value (pass-through, mirroring mat_set_albedo's no-range-validation
    // contract, R87 suite 5). NO invalidation clear (consumption, not
    // contents - the R103/R104 rationale).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (!isfinite(ar) || !isfinite(ag) || !isfinite(ab)) return 1;
    if (!isfinite(metallic) || !isfinite(roughness)) return 1;
    g_3d_mat_alb[0] = ar;
    g_3d_mat_alb[1] = ag;
    g_3d_mat_alb[2] = ab;
    g_3d_mat_m = metallic;
    g_3d_mat_r = roughness;
    return 0;
}

int nh3d_set_material_emission(const Nh3dHost *h, float er, float eg, float eb) {
    // R112: the GPU-lane EMISSION triplet (closes the R108 PBR-arc residual -
    // mat_shade_pbr:199's "+emission convention" was unreachable GPU-side).
    // Fail-closed validation BEFORE any state mutation or GPU work (the
    // nh3d_set_material convention: a refusal leaves the module state
    // byte-identical and touches no resource; the behavioral no-mutation proof
    // lives in scripts/host-depth-check.sh section T). DOMAIN (documented,
    // mirroring the CPU contract EXACTLY): emission accepts ANY FINITE value -
    // PASS-THROUGH with NO clamp, because material.blood:199 adds the raw f32
    // fields verbatim (v3(c.x + m.emission_r, ...)) - negative/>1 components
    // shade verbatim on both lanes and the UNORM store clamps (the Q5
    // documented class; the probe pinned out(2,-1,0.5) -> (255,0,255)). This
    // DIFFERS from metallic/roughness (shader-clamped because pbr_shade:121-122
    // clamps them) - emission has NO kernel-side clamp to mirror. NON-FINITE
    // values refuse closed (isfinite catches NaN/inf - the house setter
    // convention; the CPU lane's NaN pass-through stays CPU-side only, the same
    // documented divergence class as nh3d_set_material). NO invalidation clear
    // (consumption, not contents - the R103/R104 rationale). Returns 0 on
    // success, 1 on refusal. Single-threaded-main assumption matches the lane.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (!isfinite(er) || !isfinite(eg) || !isfinite(eb)) return 1;
    g_3d_mat_em[0] = er;
    g_3d_mat_em[1] = eg;
    g_3d_mat_em[2] = eb;
    return 0;
}

int nh3d_set_material_pbr(const Nh3dHost *h, int enabled) {
    // Fail-closed validation BEFORE any state mutation or GPU work (the
    // nh3d_shadow_set_pcf convention: enabled outside {0,1} refused; the
    // behavioral no-mutation proof lives in scripts/host-depth-check.sh
    // section Q). NO invalidation clear (PBR changes how the scene is
    // SHADED, not any recorded contents - the R103/R104 rationale).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (enabled != 0 && enabled != 1) return 1;
    g_3d_mat_on = enabled;
    return 0;
}

int nh3d_set_material_unlit(const Nh3dHost *h, int enabled) {
    // Round-134: the KHR_materials_unlit flag setter (module state; DEFAULT
    // OFF = byte-inert). SIBLING ENTRY (additive-only discipline - the R112
    // emission-setter precedent: a NEW symbol rather than growing an existing
    // signature; no call site or ABI changes). CONSUMPTION (both main-pipeline
    // fragment stages): ON bypasses the lighting term AND the shadow
    // modulation in fs_mesh (out = albedo-factor x texel + emission - the
    // sw3d lane's fb_draw_mesh_3d_sw_mat unlit semantics, plus the GPU lane's
    // documented shadow-bypass deviation), and returns base + emission
    // directly in fs_mesh_pbr (the sw3d PBR material entry's unlit semantics).
    // FAIL-CLOSED REFUSALS (documented rc form): NULL host/device/queue, or
    // `enabled` outside {0, 1} (the nh3d_set_material_pbr convention) -> rc 1
    // with NO state mutation and NO GPU work. NO invalidation clear
    // (consumption, not contents - the R103/R104 rationale). Returns 0 on
    // success, 1 on refusal. Single-threaded-main assumption matches the lane.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (enabled != 0 && enabled != 1) return 1;
    g_3d_mat_unlit = enabled;
    return 0;
}

// ---- Round-135: GPU-lane alpha blending (the transparent pipeline variant) ----
// See render3d_common.h's ROUND-135 section for the full sign-off contract
// (blend-state shape, depth convention, selection rule, precedence position,
// deferred compositions, neutrality). The design in one paragraph: a material
// with albedo alpha < 1.0 draws through a LAZILY created pipeline variant of
// the binary default stage - the SAME 7-entry main bind-group layout (the
// variant binds g_3d_bg / g_3d_bg1 directly: ZERO new capture sites, the
// USER/MRT bind-group-sharing precedent), a SEPARATE shader module (the
// kMesh3dAlphaWgsl isolation string - the DEFAULT module is never touched),
// the fragment entry fs_mesh_alpha (the fs_mesh body plus the coverage
// composition clamp(albedo_a x texel_alpha, 0, 1) emitted as the output
// alpha), and a color target carrying the STRAIGHT-alpha src-over blend state
// (SrcAlpha / OneMinusSrcAlpha / Add) with depth WRITE DISABLED and the Less
// test RETAINED (the sw3d lane's transparent-does-not-write-depth convention;
// probe-verified on real Metal v29: no-write, occlusion-retained, stacking).
// The opaque path (alpha >= 1.0, the DEFAULT) is byte-identical by
// construction: the selection rule never routes it here and the default
// module string is untouched. Single-threaded-main assumption matches the
// module. PRE-VERIFICATION (abort-trap discipline): the standalone probe
// covered module parse, blend-pipeline creation on the mesh-lane shape, the
// closed-form src-over oracles (unlit + lit), the alpha@12 offset, the depth
// convention triple, submission-order painter semantics, and the old-vs-new
// framediff=0 rename neutrality BEFORE wiring (probe record:
// scripts/host-depth-check.sh header, section MB).

/// Round-135: lazy one-time setup of the TRANSPARENT pipeline variant.
/// Idempotent; g_3d_alpha_ready is set LAST so a partial failure can never
/// expose a half-built state. Module + pipeline creation are GATED on the
/// engine-wide error counter (the R117 Phase-0 contract: v29 may return
/// NON-NULL handles even on failure - any Path-A error inside a creation
/// window fails THIS draw closed, rc 1, and the failed handles are released +
/// never used). NO dedicated bind group: the variant wraps the SHARED main
/// layout and the draw path binds the binary variant's groups. PRECONDITION:
/// nh3d_ensure(h) succeeded. Called ONLY from nh3d_draw_mesh_slot's
/// transparency selection - the default path never reaches it.
static int nh3d_alpha_ensure(const Nh3dHost *h) {
    if (g_3d_alpha_ready) return 1;
    if (!nh3d_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_ubuf == NULL || g_3d_shview == NULL || g_3d_svsamp == NULL) return 0;
    // GATED module creation (the Phase-0 contract; the dirty-window release
    // is probe-verified safe - the user/mrt lanes' shape verbatim).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dAlphaWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-pipeline-alpha");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        return 0;
    }
    // Pipeline layout: wraps the SHARED main bind-group layout (g_3d_main_blay
    // - the USER/MRT bind-group-sharing precedent: a dedicated pipeline-layout
    // object wrapping the shared layout object is legal WebGPU). Layout
    // creation is CPU-side descriptor validation: NULL checked without a gate.
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &g_3d_main_blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    if (play == NULL) {
        wgpuShaderModuleRelease(mod);
        return 0;
    }
    // Vertex state: IDENTICAL to the main pipeline (stride 32, three standing
    // attributes - vs_mesh is verbatim from kMesh3dAlphaWgsl).
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    // BGRA8Unorm matches the scene target on all current hosts (same
    // convention as the main pipeline's color target state). THE BLEND STATE
    // (the arc's core addition): STRAIGHT-alpha src-over - src scales by the
    // fragment's output alpha (the coverage ea), dst by one-minus-it; the
    // fragment emits straight (non-premultiplied) color, so SrcAlpha (NOT
    // One) is the correct src factor (the light-glow pass's premultiplied
    // One/OneMinusSrcAlpha shape is the OTHER convention - documented
    // divergence class). Probe-validated on real Metal v29.
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUBlendComponent bc = WGPU_BLEND_COMPONENT_INIT;
    bc.srcFactor = WGPUBlendFactor_SrcAlpha;
    bc.dstFactor = WGPUBlendFactor_OneMinusSrcAlpha;
    bc.operation = WGPUBlendOperation_Add;
    WGPUBlendState bs = WGPU_BLEND_STATE_INIT;
    bs.color = bc;
    bs.alpha = bc;
    cts.blend = &bs;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mesh_alpha");
    fstate.targetCount = 1; fstate.targets = &cts;
    // GATED pipeline creation (the same Phase-0 contract as the module above).
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-alpha");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: the STANDING shape (Depth32Float, Less, stencil
    // explicitly disabled) with ONE change - depth WRITE DISABLED (the sw3d
    // lane's transparent-does-not-write-depth convention; the TEST stays, so
    // translucent fragments behind opaque geometry are still occluded - the
    // probe's T4b/T4c witnesses pin both halves). Probe-validated on real
    // Metal v29.
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_False;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen0) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod);
        return 0;
    }
    g_3d_pipe_alpha = pipe;
    g_3d_alpha_ready = 1;
    return 1;
}

int nh3d_set_material_alpha(const Nh3dHost *h, float alpha) {
    // Round-135: the GPU-lane albedo ALPHA factor setter (module state;
    // DEFAULT 1.0 = byte-inert). SIBLING ENTRY (additive-only discipline -
    // the R112 emission / R134 unlit setter precedents: a NEW symbol rather
    // than growing an existing signature; no call site or ABI changes).
    // CONSUMPTION: alpha < 1.0 routes the binary-default-stage draws through
    // the transparent pipeline variant (blend state + depth-write OFF) whose
    // fragment stage composes the effective coverage clamp(alpha x
    // texel_alpha, 0, 1) (the sw3d lane's ea); alpha >= 1.0 keeps the opaque
    // path (the sw3d "a >= 1 takes the opaque path" parity). DOMAIN (documented,
    // mirroring the sw3d lane's clamp parity): ANY FINITE value accepted -
    // out-of-domain values are CLAMPED fail-safe in the shader (negative ->
    // coverage 0 = fully transparent; >1 -> the selection rule already keeps
    // the opaque path) - the metallic/roughness clamp-deviation precedent
    // (the parity target's contract IS the clamp). NON-FINITE values refuse
    // closed (isfinite catches NaN/inf - the house setter convention). FAIL-
    // CLOSED: NULL host/device/queue or non-finite alpha -> rc 1 with NO
    // state mutation and NO GPU work. NO invalidation clear (consumption, not
    // contents - the R103/R104 rationale). Returns 0 on success, 1 on refusal.
    // Single-threaded-main assumption matches the lane.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (!isfinite(alpha)) return 1;
    g_3d_mat_alpha = alpha;
    return 0;
}

// ---- Arc C part 11: GPU-lane SLOT TEXTURES (the import arc's top remaining
// item - the R136 CPU-arm consumption vocabulary mirrored GPU-side) ----------
// See render3d_common.h's ARC-C-PART-11 section for the full sign-off record.
// The design in one paragraph: the mesh lane's bind-group layouts grow THREE
// texture bindings (7/8/9 = MR/OCC/EMI) beside the atlas; each binding carries
// a module-owned view - the 1x1 WHITE default until nh3d_set_slot_texture
// replaces it per kind - so every consumption term reduces to its pre-part-11
// value IEEE-exactly at default state (probe-measured framediff=0 old-vs-new
// on real Metal/v29: fs_mesh, fs_mesh_alpha AND fs_mesh_pbr all neutral, no
// codegen drift). The fragment stages consume the R136 CPU-arm semantics
// verbatim: OCC scales the AMBIENT floor only (ao = 1 + (texel.r - 1) *
// strength - the sw3d op order; direct light never occluded; inert when unlit
// because the early return sits before the ao computation), MR feeds the GGX
// entry per-texel (metallic = B, roughness = G - glTF's packing; factor x
// texel THEN the standing clamp; PBR variant only), EMI multiplies the
// emission factors (survives unlit - emission is not a light). NRM stays
// deferred (no tangents - the R136 assessment stands; the tangent plumbing is
// a parallel arc) and the setter REFUSES kind 1 at the API surface. The
// USER/MRT/alpha variants wrap the SHARED main layout, so they inherit the
// extended entries automatically (the R134/R135 binding-6 inheritance
// precedent, probe-verified for the alpha variant's consumption); PCF/cascade/
// skinning keep their OWN layouts and consume no slot textures this arc
// (documented deferrals - knob exclusion). Slot views are resolution-STABLE
// (never touched by the shadow-resolution path), so the resize rebuild list
// gains NO new capture sites - the existing helpers recapture the CURRENT
// views live (P0-probe-verified: swap changes the frame, swap-back restores
// byte-identically). Single-threaded-main assumption matches the lane.
// PRE-VERIFIED on macOS arm64 / wgpu-native v29 via the standalone real-Metal
// probe BEFORE wiring (the house abort trap): the 10-entry layout + bind
// groups + pipelines on the mesh-lane shape, the white-default upload (bpr
// 256-aligned), the exact OCC/EMI/MR oracles, the alpha-variant inheritance,
// the rebuild-swap lifecycle, the old-vs-new framediff=0 neutrality triple,
// AND the two error classes (errbind: a usage-mismatched bind group returns a
// NON-NULL handle with the counter dirty - the counter-gate below is REQUIRED;
// errrow: an unaligned bytesPerRow is a FATAL Path-B abort - the upload aligns
// unconditionally). Probe artifact: /tmp throwaway (deleted after landing).

/// Arc C part 11: the OCCLUSION STRENGTH setter (module state; DEFAULT 1.0 =
/// the glTF spec default AND the byte-neutral value with the white-default OCC
/// texture). SIBLING ENTRY (additive-only discipline - the R112 emission /
/// R134 unlit / R135 alpha setter precedents: a NEW symbol rather than growing
/// an existing signature; no call site or ABI changes). DOMAIN (mirrors the
/// sw3d lane's contract EXACTLY): ANY FINITE value accepted - PASS-THROUGH
/// with NO clamp (the sw3d lane applies strength verbatim in
/// ao = 1 + (texel.r/255 - 1) * strength; out-of-domain values extrapolate
/// identically on both lanes). NON-FINITE values refuse closed (isfinite
/// catches NaN/inf - the house setter convention). FAIL-CLOSED: NULL
/// host/device/queue or non-finite strength -> rc 1 with NO state mutation and
/// NO GPU work. NO invalidation clear (consumption, not contents - the
/// R103/R104 rationale). Returns 0 on success, 1 on refusal. Consumed by
/// fs_mesh / fs_mesh_alpha / fs_mesh_pbr via MatU.occ_strength (the former
/// pad1 slot @24 - NO size change); uploaded per draw from BOTH the mesh and
/// the skinning MatU upload sites (one source of truth).
int nh3d_set_material_occ_strength(const Nh3dHost *h, float strength) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (!isfinite(strength)) return 1;
    g_3d_mat_occ_strength = strength;
    return 0;
}

/// Arc C part 11: upload one slot texture (RGBA8 pixels, row-major, top row
/// first - the GltfTex.rgba convention) into a fresh RGBA8Unorm
/// CopyDst|TextureBinding texture + view. INTERNAL. The bytesPerRow is ALWAYS
/// rounded up to NH3D_COPY_BYTES_PER_ROW_ALIGN (256) and the rows expanded
/// into the aligned staging layout - an unaligned bytesPerRow is a FATAL
/// Path-B abort class on v29/Metal (the P0 errrow probe: "Bytes per row does
/// not respect COPY_BYTES_PER_ROW_ALIGNMENT" panics the process), so the
/// alignment is structural, never caller-dependent. Plain creation-error
/// class (NULL fails closed; NO counter-gate - core-init-style resource
/// creation, the nh_upload_atlas / round-104 BiasU precedent). On success the
/// out entries hold the new texture/view (the CALLER owns releasing them on a
/// later failure); on failure both are untouched (NULL).
static int nh3d_slot_upload(const Nh3dHost *h, const uint8_t *px, uint32_t w, uint32_t hgt,
                            WGPUTexture *out_tex, WGPUTextureView *out_view) {
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    td.size = (WGPUExtent3D){ .width = w, .height = hgt, .depthOrArrayLayers = 1 };
    td.format = WGPUTextureFormat_RGBA8Unorm;
    td.usage = WGPUTextureUsage_CopyDst | WGPUTextureUsage_TextureBinding;
    WGPUTexture tex = wgpuDeviceCreateTexture(h->device, &td);
    if (tex == NULL) return 0;
    uint32_t bpr = ((w * 4u + NH3D_COPY_BYTES_PER_ROW_ALIGN - 1u) / NH3D_COPY_BYTES_PER_ROW_ALIGN) * NH3D_COPY_BYTES_PER_ROW_ALIGN;
    uint64_t size = (uint64_t)bpr * (uint64_t)hgt;
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = size;
    bd.usage = WGPUBufferUsage_CopySrc | WGPUBufferUsage_CopyDst;
    WGPUBuffer buf = wgpuDeviceCreateBuffer(h->device, &bd);
    if (buf == NULL) { wgpuTextureRelease(tex); return 0; }
    uint8_t *stage = (uint8_t *)malloc((size_t)size);
    if (stage == NULL) { wgpuBufferRelease(buf); wgpuTextureRelease(tex); return 0; }
    for (uint32_t y = 0; y < hgt; y++) {
        memcpy(stage + (size_t)y * (size_t)bpr, px + (size_t)y * (size_t)w * 4u, (size_t)w * 4u);
    }
    wgpuQueueWriteBuffer(h->queue, buf, 0, stage, (size_t)size);
    free(stage);
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPUTexelCopyBufferInfo src = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
    src.buffer = buf;
    src.layout.bytesPerRow = bpr;
    src.layout.rowsPerImage = hgt;
    WGPUTexelCopyTextureInfo dst = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
    dst.texture = tex;
    WGPUExtent3D extent = { .width = w, .height = hgt, .depthOrArrayLayers = 1 };
    wgpuCommandEncoderCopyBufferToTexture(enc, &src, &dst, &extent);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    wgpuDevicePoll(h->device, WGPU_TRUE, NULL);
    wgpuBufferRelease(buf);
    WGPUTextureView view = wgpuTextureCreateView(tex, NULL);
    if (view == NULL) { wgpuTextureRelease(tex); return 0; }
    *out_tex = tex;
    *out_view = view;
    return 1;
}

/// Arc C part 11: rebuild EVERY live bind group that captures a slot view
/// (g_3d_bg / g_3d_bg1 / g_3d_pbgb / g_3d_pbgb1) AFTER the caller swapped the
/// per-kind slot VIEW globals - the rebind helpers read the views LIVE, so the
/// swap-first ordering lands the NEW handles (the resize path's step-2 shape;
/// the skip conditions mirror its sites exactly: a NULL slot-1 group means
/// that lane never ran for slot 1). GATED on the engine-wide error counter
/// (the R117 Phase-0 contract: v29 may return NON-NULL handles even on failure
/// - the P0 errbind probe verified a usage-mismatched bind group returns
/// NON-NULL with the counter dirty; ANY Path-A error inside the window fails
/// closed and the caller rolls back). Returns 1 when every live group rebuilt;
/// 0 on ANY failure (the out entries hold whatever was built - the CALLER
/// releases them; the globals were NOT touched by this helper).
// Arc C part 12: the tan-NRM variant's group joins as the FIFTH capture site
// (skip condition: g_3d_tannrm_ready - a non-live lane keeps its NULL group).
// Arc C part 14: the multi-UV variant's group joins as the SIXTH capture site
// (skip condition: g_3d_uv1_ready - a non-live lane keeps its NULL group).
// Arc C part 15: the COMPOSED variant's group joins as the SEVENTH capture
// site (skip condition: g_3d_tbnuv1_ready - a non-live lane keeps its NULL
// group; it captures the slot views at bindings 7-10 exactly like both
// parents).
// Arc C part 19: the PCF-uv1 variant's DEDICATED group joins as the EIGHTH
// capture site (skip condition: g_3d_pcf_uv1_ready - a non-live lane keeps its
// NULL group; it captures NO slot view/sampler - the dedicated 8-entry layout
// carries none - but it JOINS here for the same stale-atlas-view hygiene every
// other mesh-lane family enjoys: the rebind helpers recapture the CURRENT
// atlas view live, so any slot-state swap leaves no stale capture behind).
// Arc C part 21: the USER+uv1 variant's DEDICATED group joins as the TENTH
// capture site (skip condition: g_3d_user_uv1_ready - a non-live lane keeps its
// NULL group; it captures the slot views at bindings 7/8/9 exactly like the
// main layout - the nh3d_rebind_main entry shape + UvcU@15 - so it participates
// here for BOTH the stale-slot-view recapture AND the stale-atlas-view hygiene
// the part-19 rationale established).
static int nh3d_slot_rebuild(const Nh3dHost *h, WGPUBindGroup *nb0, WGPUBindGroup *nb1,
                             WGPUBindGroup *np0, WGPUBindGroup *np1, WGPUBindGroup *nt0,
                             WGPUBindGroup *nu0, WGPUBindGroup *ntu0, WGPUBindGroup *npc0,
                             WGPUBindGroup *ncu0, WGPUBindGroup *nuu0, WGPUBindGroup *nsc0) {
    *nb0 = NULL; *nb1 = NULL; *np0 = NULL; *np1 = NULL; *nt0 = NULL; *nu0 = NULL; *ntu0 = NULL; *npc0 = NULL; *ncu0 = NULL; *nuu0 = NULL; *nsc0 = NULL;
    int gen0 = nh3d_error_gen();
    int ok = 1;
    if (g_3d_ready) { *nb0 = nh3d_rebind_main(h, g_3d_shview); ok = ok && (*nb0 != NULL); }
    if (ok && g_3d_bg1 != NULL) { *nb1 = nh3d_rebind_main(h, g_3d_shview1); ok = ok && (*nb1 != NULL); }
    if (ok && g_3d_pbr_ready) { *np0 = nh3d_rebind_pbr(h, g_3d_shview); ok = ok && (*np0 != NULL); }
    if (ok && g_3d_pbgb1 != NULL) { *np1 = nh3d_rebind_pbr(h, g_3d_shview1); ok = ok && (*np1 != NULL); }
    if (ok && g_3d_tannrm_ready) { *nt0 = nh3d_rebind_tannrm(h, g_3d_shview); ok = ok && (*nt0 != NULL); }
    if (ok && g_3d_uv1_ready) { *nu0 = nh3d_rebind_uv1(h, g_3d_shview); ok = ok && (*nu0 != NULL); }
    if (ok && g_3d_tbnuv1_ready) { *ntu0 = nh3d_rebind_tbnuv1(h, g_3d_shview); ok = ok && (*ntu0 != NULL); }
    if (ok && g_3d_pcf_uv1_ready) { *npc0 = nh3d_rebind_pcf_uv1(h, g_3d_shview); ok = ok && (*npc0 != NULL); }
    // Arc C part 20: the CASCADE-uv1 variant's DEDICATED bind group joins as
    // the NINTH out-pointer (BOTH slot-0 cascade views passed EXPLICITLY - the
    // sites 11/12 rebind shape; skip condition g_3d_casc_uv1_ready - a non-
    // live lane keeps its NULL group). The dedicated layout captures no slot
    // view/sampler - participation here is the stale-atlas-view hygiene every
    // other mesh-lane family member enjoys (the part-19 rationale verbatim).
    if (ok && g_3d_casc_uv1_ready) { *ncu0 = nh3d_rebind_casc_uv1(h, g_3d_shviewc[0][0], g_3d_shviewc[0][1]); ok = ok && (*ncu0 != NULL); }
    // Arc C part 21: the USER+uv1 variant's DEDICATED bind group (slot-0 view -
    // the user-uv1 entry has no indexed-slot form; skip condition
    // g_3d_user_uv1_ready - a non-live lane keeps its NULL group).
    if (ok && g_3d_user_uv1_ready) { *nuu0 = nh3d_rebind_useruv1(h, g_3d_shview); ok = ok && (*nuu0 != NULL); }
    // Arc C deepening part 28: the skinning lane's DEDICATED cascade bind group
    // joins as the ELEVENTH out-pointer (BOTH slot-0 cascade views passed
    // EXPLICITLY - the sites 11/12 rebind shape; skip condition
    // g_3d_skinr_casc_ready - a non-live lane keeps its NULL group). The
    // dedicated layout captures no slot view/sampler - participation here is
    // the stale-atlas-view hygiene every other family member enjoys (the
    // part-19 rationale verbatim).
    if (ok && g_3d_skinr_casc_ready) { *nsc0 = nh3d_rebind_skin_casc(h, g_3d_shviewc[0][0], g_3d_shviewc[0][1]); ok = ok && (*nsc0 != NULL); }
    return (ok && nh3d_error_gen() == gen0) ? 1 : 0;
}

/// Arc C part 11: release the rebuilt-or-not group pointers from a
/// FAILED nh3d_slot_rebuild (NULL-guarded; the caller's rollback step).
// Arc C part 12: the fifth pointer (the tan-NRM group) joins.
// Arc C part 14: the sixth pointer (the multi-UV group) joins.
// Arc C part 15: the seventh pointer (the composed group) joins.
// Arc C part 19: the eighth pointer (the PCF-uv1 group) joins.
// Arc C part 20: the ninth pointer (the CASCADE-uv1 group) joins.
// Arc C part 21: the tenth pointer (the USER+uv1 group) joins.
// Arc C deepening part 28: the eleventh pointer (the skinning cascade group)
// joins (the name tracks the count - the part-21 precedent).
static void nh3d_slot_release11(WGPUBindGroup a, WGPUBindGroup b, WGPUBindGroup c, WGPUBindGroup d,
                                WGPUBindGroup e, WGPUBindGroup f, WGPUBindGroup g, WGPUBindGroup hh,
                                WGPUBindGroup ii, WGPUBindGroup jj, WGPUBindGroup kk) {
    if (a != NULL) wgpuBindGroupRelease(a);
    if (b != NULL) wgpuBindGroupRelease(b);
    if (c != NULL) wgpuBindGroupRelease(c);
    if (d != NULL) wgpuBindGroupRelease(d);
    if (e != NULL) wgpuBindGroupRelease(e);
    if (f != NULL) wgpuBindGroupRelease(f);
    if (g != NULL) wgpuBindGroupRelease(g);
    if (hh != NULL) wgpuBindGroupRelease(hh);
    if (ii != NULL) wgpuBindGroupRelease(ii);
    if (jj != NULL) wgpuBindGroupRelease(jj);
    if (kk != NULL) wgpuBindGroupRelease(kk);
}

/// Arc C part 11: the SLOT-TEXTURE setter (module state; the per-kind user
/// texture REPLACES the white default). SIBLING ENTRY (additive-only
/// discipline). KIND mirrors the runtime GLTF_SLOT_* numbering EXACTLY so the
/// import bridge passes GltfSlot.kind verbatim: 0 = MR (metallicRoughness),
/// 1 = NRM (normal - Arc C part 12 LIFTED the refusal now that the tangent
/// plumbing landed; the tan draw entry's routing rule reads the handle),
/// 2 = OCC (occlusion), 3 = EMI (emissive); anything else refuses closed.
/// VALIDATION (fail-closed BEFORE any state
/// mutation or GPU work): NULL host/device/queue, unknown kind, NULL pixels,
/// zero/negative dimensions (the wrapper's int domain), or a w*h*4 product
/// beyond the u32 byte-count domain -> rc 1 with NO mutation. LIFECYCLE
/// (rollback-safe, the resize-path shape): the new texture+view are built
/// FIRST; the kind's view global swaps; every live capturing group rebuilds
/// through the GATED helper; on ANY failure the globals restore, the rebuilt
/// groups release, the new texture/view release, and the OLD state survives
/// byte-identically (a stale view can never survive into a draw). On success
/// the replaced USER texture/view release AFTER the groups swapped (the
/// dependency order: groups first, then the texture); the white default is
/// NEVER released (module-owned, reused by the other kinds + clears). The
/// upload aligns bytesPerRow structurally (nh3d_slot_upload - the errrow
/// abort class). Returns 0 on success, 1 on refusal/failure. NO invalidation
/// clear (consumption, not contents - the R103/R104 rationale).
/// Single-threaded-main assumption matches the lane.
int nh3d_set_slot_texture(const Nh3dHost *h, int kind, const uint8_t *px, uint32_t w, uint32_t hgt) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (kind < 0 || kind > 3) return 1;   // Arc C part 12: kind 1 (NRM) ACCEPTED; unknown refused
    if (px == NULL || w == 0 || hgt == 0) return 1;
    // Size-overflow guard: w*hgt*4 must stay inside the u32 byte-count domain
    // (both dimensions are u32; the product is computed in u64 and compared).
    if ((uint64_t)w * (uint64_t)hgt > (0xFFFFFFFFull - 3ull) / 4ull) return 1;
    if (!nh3d_ensure(h)) return 1;
    if (g_3d_slot_white_view == NULL) return 1;   // defensive (ensure creates it)
    // Step 1: build the replacement (plain creation-error class).
    WGPUTexture ntex = NULL;
    WGPUTextureView nview = NULL;
    if (!nh3d_slot_upload(h, px, w, hgt, &ntex, &nview)) return 1;
    // Step 2: swap the kind's view global (the rebind helpers read it live).
    WGPUTexture otext = NULL;
    WGPUTextureView oview = NULL;
    if (kind == 0)      { otext = g_3d_slot_mr_tex;  oview = g_3d_slot_mr_view;  g_3d_slot_mr_tex = ntex;  g_3d_slot_mr_view = nview; }
    else if (kind == 1) { otext = g_3d_slot_nrm_tex; oview = g_3d_slot_nrm_view; g_3d_slot_nrm_tex = ntex; g_3d_slot_nrm_view = nview;
        }
    else if (kind == 2) { otext = g_3d_slot_occ_tex; oview = g_3d_slot_occ_view; g_3d_slot_occ_tex = ntex; g_3d_slot_occ_view = nview; }
    else                { otext = g_3d_slot_emi_tex; oview = g_3d_slot_emi_view; g_3d_slot_emi_tex = ntex; g_3d_slot_emi_view = nview; }
    // Step 3: rebuild every live capturing group (GATED window).
    WGPUBindGroup nb0 = NULL, nb1 = NULL, np0 = NULL, np1 = NULL, nt0 = NULL, nu0 = NULL, ntu0 = NULL, npc0 = NULL, ncu0 = NULL, nuu0 = NULL, nsc0 = NULL;
    if (!nh3d_slot_rebuild(h, &nb0, &nb1, &np0, &np1, &nt0, &nu0, &ntu0, &npc0, &ncu0, &nuu0, &nsc0)) {
        // Rollback: restore the globals, release the rebuilt groups + the new
        // texture/view; the OLD state was never touched.
        if (kind == 0)      { g_3d_slot_mr_tex = otext;  g_3d_slot_mr_view = oview; }
        else if (kind == 1) { g_3d_slot_nrm_tex = otext; g_3d_slot_nrm_view = oview; }
        else if (kind == 2) { g_3d_slot_occ_tex = otext; g_3d_slot_occ_view = oview; }
        else                { g_3d_slot_emi_tex = otext; g_3d_slot_emi_view = oview; }
        nh3d_slot_release11(nb0, nb1, np0, np1, nt0, nu0, ntu0, npc0, ncu0, nuu0, nsc0);
        wgpuTextureViewRelease(nview);
        wgpuTextureDestroy(ntex);
        wgpuTextureRelease(ntex);
        return 1;
    }
    // Step 4: install (release the old groups FIRST - they reference the old
    // view; the dependency order the resize path's step 4 established).
    if (nb0 != NULL) { if (g_3d_bg != NULL) wgpuBindGroupRelease(g_3d_bg); g_3d_bg = nb0; }
    if (nb1 != NULL) { if (g_3d_bg1 != NULL) wgpuBindGroupRelease(g_3d_bg1); g_3d_bg1 = nb1; }
    if (np0 != NULL) { if (g_3d_pbgb != NULL) wgpuBindGroupRelease(g_3d_pbgb); g_3d_pbgb = np0; }
    if (np1 != NULL) { if (g_3d_pbgb1 != NULL) wgpuBindGroupRelease(g_3d_pbgb1); g_3d_pbgb1 = np1; }
    if (nt0 != NULL) { if (g_3d_tnbgb != NULL) wgpuBindGroupRelease(g_3d_tnbgb); g_3d_tnbgb = nt0; }
    if (nu0 != NULL) { if (g_3d_uvbg != NULL) wgpuBindGroupRelease(g_3d_uvbg); g_3d_uvbg = nu0; }
    if (ntu0 != NULL) { if (g_3d_tbn_uvbg != NULL) wgpuBindGroupRelease(g_3d_tbn_uvbg); g_3d_tbn_uvbg = ntu0; }
    if (npc0 != NULL) { if (g_3d_pcfuv1_bg != NULL) wgpuBindGroupRelease(g_3d_pcfuv1_bg); g_3d_pcfuv1_bg = npc0; }
    if (ncu0 != NULL) { if (g_3d_cascuv1_bg != NULL) wgpuBindGroupRelease(g_3d_cascuv1_bg); g_3d_cascuv1_bg = ncu0; }
    // Arc C part 21: the USER+uv1 variant's DEDICATED group installs alongside
    // its siblings (NULL = the lane was not live during this rebuild).
    if (nuu0 != NULL) { if (g_3d_useruv1_bg != NULL) wgpuBindGroupRelease(g_3d_useruv1_bg); g_3d_useruv1_bg = nuu0; }
    // Arc C deepening part 28: the skinning lane's DEDICATED cascade group installs
    // alongside its siblings (NULL = the lane was not live during this rebuild).
    if (nsc0 != NULL) { if (g_3d_skinr_bg_casc != NULL) wgpuBindGroupRelease(g_3d_skinr_bg_casc); g_3d_skinr_bg_casc = nsc0; }
    // Step 5: release the replaced USER texture/view (the white default is
    // module-owned and NEVER released; the groups no longer reference the old
    // view - step 4 released every capturing group that did).
    if (oview != NULL && oview != g_3d_slot_white_view) {
        wgpuTextureViewRelease(oview);
        if (otext != NULL) { wgpuTextureDestroy(otext); wgpuTextureRelease(otext); }
    }
    return 0;
}

/// Arc C part 11: the SLOT-TEXTURE clear setter (restore the white default for
/// one kind). Idempotent: clearing an already-default kind is rc 0 with NO
/// work (the view-equality check short-circuits). Same KIND encoding +
/// validation as nh3d_set_slot_texture (Arc C part 12: kind 1 (NRM) accepted). Same lifecycle
/// shape (swap -> gated rebuild -> install -> release the user texture); on
/// failure the OLD state survives byte-identically. Returns 0 on success,
/// 1 on refusal/failure. NO invalidation clear (consumption, not contents).
int nh3d_clear_slot_texture(const Nh3dHost *h, int kind) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (kind < 0 || kind > 3) return 1;
    if (!nh3d_ensure(h)) return 1;
    if (g_3d_slot_white_view == NULL) return 1;
    WGPUTextureView cur = (kind == 0) ? g_3d_slot_mr_view : ((kind == 1) ? g_3d_slot_nrm_view : ((kind == 2) ? g_3d_slot_occ_view : g_3d_slot_emi_view));
    if (cur == g_3d_slot_white_view) return 0;   // already default: no-op
    // Swap to the white default, rebuild, install (the setter's shape minus
    // the upload).
    WGPUTexture otext = NULL;
    WGPUTextureView oview = cur;
    if (kind == 0)      { otext = g_3d_slot_mr_tex;  g_3d_slot_mr_view = g_3d_slot_white_view; }
    else if (kind == 1) { otext = g_3d_slot_nrm_tex; g_3d_slot_nrm_view = g_3d_slot_white_view; }
    else if (kind == 2) { otext = g_3d_slot_occ_tex; g_3d_slot_occ_view = g_3d_slot_white_view; }
    else                { otext = g_3d_slot_emi_tex; g_3d_slot_emi_view = g_3d_slot_white_view; }
    WGPUBindGroup nb0 = NULL, nb1 = NULL, np0 = NULL, np1 = NULL, nt0 = NULL, nu0 = NULL, ntu0 = NULL;
    WGPUBindGroup npc0 = NULL;
    WGPUBindGroup ncu0 = NULL;
    WGPUBindGroup nuu0 = NULL;
    WGPUBindGroup nsc0 = NULL;   // Arc C deepening part 28: the skinning cascade group
    if (!nh3d_slot_rebuild(h, &nb0, &nb1, &np0, &np1, &nt0, &nu0, &ntu0, &npc0, &ncu0, &nuu0, &nsc0)) {
        if (kind == 0)      { g_3d_slot_mr_tex = otext;  g_3d_slot_mr_view = oview; }
        else if (kind == 1) { g_3d_slot_nrm_tex = otext; g_3d_slot_nrm_view = oview; }
        else if (kind == 2) { g_3d_slot_occ_tex = otext; g_3d_slot_occ_view = oview; }
        else                { g_3d_slot_emi_tex = otext; g_3d_slot_emi_view = oview; }
        nh3d_slot_release11(nb0, nb1, np0, np1, nt0, nu0, ntu0, npc0, ncu0, nuu0, nsc0);
        return 1;
    }
    if (nb0 != NULL) { if (g_3d_bg != NULL) wgpuBindGroupRelease(g_3d_bg); g_3d_bg = nb0; }
    if (nb1 != NULL) { if (g_3d_bg1 != NULL) wgpuBindGroupRelease(g_3d_bg1); g_3d_bg1 = nb1; }
    if (np0 != NULL) { if (g_3d_pbgb != NULL) wgpuBindGroupRelease(g_3d_pbgb); g_3d_pbgb = np0; }
    if (np1 != NULL) { if (g_3d_pbgb1 != NULL) wgpuBindGroupRelease(g_3d_pbgb1); g_3d_pbgb1 = np1; }
    if (nt0 != NULL) { if (g_3d_tnbgb != NULL) wgpuBindGroupRelease(g_3d_tnbgb); g_3d_tnbgb = nt0; }
    if (nu0 != NULL) { if (g_3d_uvbg != NULL) wgpuBindGroupRelease(g_3d_uvbg); g_3d_uvbg = nu0; }
    if (ntu0 != NULL) { if (g_3d_tbn_uvbg != NULL) wgpuBindGroupRelease(g_3d_tbn_uvbg); g_3d_tbn_uvbg = ntu0; }
    if (npc0 != NULL) { if (g_3d_pcfuv1_bg != NULL) wgpuBindGroupRelease(g_3d_pcfuv1_bg); g_3d_pcfuv1_bg = npc0; }
    if (ncu0 != NULL) { if (g_3d_cascuv1_bg != NULL) wgpuBindGroupRelease(g_3d_cascuv1_bg); g_3d_cascuv1_bg = ncu0; }
    // Arc C part 21: the USER+uv1 variant's DEDICATED group installs alongside
    // its siblings (NULL = the lane was not live during this rebuild).
    if (nuu0 != NULL) { if (g_3d_useruv1_bg != NULL) wgpuBindGroupRelease(g_3d_useruv1_bg); g_3d_useruv1_bg = nuu0; }
    // Arc C deepening part 28: the skinning lane's DEDICATED cascade group installs
    // alongside its siblings (NULL = the lane was not live during this rebuild).
    if (nsc0 != NULL) { if (g_3d_skinr_bg_casc != NULL) wgpuBindGroupRelease(g_3d_skinr_bg_casc); g_3d_skinr_bg_casc = nsc0; }
    // Release the replaced user texture (the white default persists).
    if (oview != NULL) {
        wgpuTextureViewRelease(oview);
        if (otext != NULL) { wgpuTextureDestroy(otext); wgpuTextureRelease(otext); }
    }
    return 0;
}

// ---- Arc C part 13: GPU SAMPLER APPLICATION (the import arc's top remaining
// item - "GPU sampler application (host follow-up)": the R136 CPU arm landed
// the sampler ENUM consumption vocabulary in sw3d - REPEAT/MIRRORED_REPEAT/
// CLAMP wrap + NEAREST/LINEAR + deterministic MIPMAP degradation + the AND-
// filter rule - and this section mirrors it GPU-side with per-texture sampler
// objects built from the stored glTF enums) ----------------------------------
// See render3d_common.h's ARC-C-PART-13 section for the full sign-off record.
// The design in one paragraph: the mesh lane's layouts grow slot-SAMPLER
// bindings beside the slot textures (main/PBR 11/12/13 = MR/OCC/EMI; tan-NRM
// 11/12/13/14 adds NRM), each binding carrying an EFFECTIVE sampler handle -
// the module-owned override when a setter installed one, else the host's
// shared h->sampler ITSELF (the SAME handle object as the pre-part-13 code:
// neutrality by construction, probe-measured framediff=0 on the standing
// baselines). The atlas sampler rides binding 2 (main/PBR/PCF/cascade/skin/
// tan-NRM lanes) through the SAME effective-handle shape via an override
// global. The enum -> descriptor mapping mirrors the CPU arm's conventions
// (the P0 probe verdicts recorded at nh3d_sampler_from_enums): wrap fail-safe
// to ClampToEdge, filters fail-safe to Nearest, and the glTF minFilter set
// maps to (minFilter, mipmapFilter) PAIRS whose within-level component IS the
// CPU lane's sw_mip_degrade map - mipmapFilter is probe-measured INERT on the
// single-level textures png_decode uploads, so the MIPMAP variants resolve to
// their base filter's behavior EXACTLY as the CPU degradation predicts, with
// NO validation-error class. Setter architecture: SIBLING entries (additive-
// only discipline - the R112/R134/R135 precedents: NEW symbols rather than
// growing nh3d_set_slot_texture's signature, which would break every existing
// caller); the sampler lifecycle is INDEPENDENT of the pixel lifecycle (a
// sampler change never re-uploads pixels). LIFECYCLE (the slot-texture
// setter's shape verbatim): create the sampler FIRST (plain creation-error
// class - NULL fails closed; the sampler objects carry NO counter-gate, the
// g_3d_dsamp/g_3d_svsamp precedent); swap the global; rebuild EVERY live
// capturing group through the GATED helper (the R117 Phase-0 contract: v29 may
// return NON-NULL handles even on failure - the P0 err-samp probe verified a
// comparison sampler into a Filtering entry returns NON-NULL with the counter
// dirty); on ANY failure restore the global, release the rebuilt groups,
// release the new sampler, and the OLD state survives byte-identically; on
// success install (release the old groups FIRST), then release the replaced
// OVERRIDE sampler (NULL = the host-owned default - NEVER released). Samplers
// are resolution-STABLE like views (the R136 finding generalized): the resize
// rebuild list gains NO new capture sites - the rebind helpers recapture the
// CURRENT overrides live. Single-threaded-main assumption matches the lane.

/// Rebuild EVERY live bind group that captures the ATLAS sampler (binding 2
/// of main/PBR/PCF/cascade/skin/tan-NRM - the viz lanes capture no atlas
/// sampler and stay excluded). Mirrors the resize path's step-2 skip
/// conditions exactly (a NULL slot-1 group means that lane never ran; the
/// cascade groups exist once their draw pipeline ensured). GATED on the
/// engine-wide error counter (the R117 contract). Returns 1 when every live
/// group rebuilt; 0 on ANY failure (the out entries hold whatever was built -
/// the CALLER releases them; the globals were NOT touched by this helper).
static int nh3d_atlas_samp_rebuild(const Nh3dHost *h, WGPUBindGroup *nb) {
    // Arc C part 14: the multi-UV variant's group joins as the ELEVENTH entry
    // (nb[10]; skip condition: g_3d_uv1_ready - a non-live lane keeps its
    // NULL group).
    // Arc C part 15: the COMPOSED variant's group joins as the TWELFTH entry
    // (nb[11]; skip condition: g_3d_tbnuv1_ready - a non-live lane keeps its
    // NULL group; it captures the atlas sampler at binding 2 exactly like both
    // parents).
    // Arc C part 19: the PCF-uv1 variant's DEDICATED group joins as the
    // THIRTEENTH entry (nb[12]; skip condition: g_3d_pcf_uv1_ready - a
    // non-live lane keeps its NULL group; it captures the atlas view at
    // binding 1 + the effective atlas sampler at binding 2 exactly like every
    // other mesh-lane family member).
    // Arc C part 20: the CASCADE-uv1 variant's DEDICATED group joins as the
    // FOURTEENTH entry (nb[13]; skip condition: g_3d_casc_uv1_ready - a
    // non-live lane keeps its NULL group; it captures BOTH slot-0 cascade
    // views at bindings 3/4 + the effective atlas sampler at binding 2 - the
    // rebind helper reads the CURRENT overrides live).
    // Arc C part 21: the USER+uv1 variant's DEDICATED group joins as the
    // FIFTEENTH entry (nb[14]; skip condition: g_3d_user_uv1_ready - a non-
    // live lane keeps its NULL group; it captures the effective atlas sampler
    // at binding 2 exactly like every other mesh-lane family member).
    // Arc C deepening part 28: the skinning lane's DEDICATED cascade group joins
    // as the SIXTEENTH entry (nb[15]; skip condition: g_3d_skinr_casc_ready - a
    // non-live lane keeps its NULL group; it captures BOTH slot-0 cascade views
    // at bindings 1/2 + the effective atlas sampler at binding 7 - the rebind
    // helper reads the CURRENT overrides live).
    for (int k = 0; k < 16; k++) nb[k] = NULL;
    int gen0 = nh3d_error_gen();
    int ok = 1;
    if (g_3d_ready)            { nb[0] = nh3d_rebind_main(h, g_3d_shview); ok = ok && (nb[0] != NULL); }
    if (ok && g_3d_bg1 != NULL)    { nb[1] = nh3d_rebind_main(h, g_3d_shview1); ok = ok && (nb[1] != NULL); }
    if (ok && g_3d_pcf_ready)      { nb[2] = nh3d_rebind_pcf(h, g_3d_shview); ok = ok && (nb[2] != NULL); }
    if (ok && g_3d_pcfbg1 != NULL) { nb[3] = nh3d_rebind_pcf(h, g_3d_shview1); ok = ok && (nb[3] != NULL); }
    if (ok && g_3d_pbr_ready)      { nb[4] = nh3d_rebind_pbr(h, g_3d_shview); ok = ok && (nb[4] != NULL); }
    if (ok && g_3d_pbgb1 != NULL)  { nb[5] = nh3d_rebind_pbr(h, g_3d_shview1); ok = ok && (nb[5] != NULL); }
    if (ok && g_3d_cbgb != NULL)   { nb[6] = nh3d_rebind_casc(h, g_3d_shviewc[0][0], g_3d_shviewc[0][1]); ok = ok && (nb[6] != NULL); }
    if (ok && g_3d_cbgb1 != NULL)  { nb[7] = nh3d_rebind_casc(h, g_3d_shviewc[1][0], g_3d_shviewc[1][1]); ok = ok && (nb[7] != NULL); }
    if (ok && g_3d_skinr_ready)    { nb[8] = nh3d_rebind_skin(h, g_3d_shview); ok = ok && (nb[8] != NULL); }
    if (ok && g_3d_tannrm_ready)   { nb[9] = nh3d_rebind_tannrm(h, g_3d_shview); ok = ok && (nb[9] != NULL); }
    if (ok && g_3d_uv1_ready)      { nb[10] = nh3d_rebind_uv1(h, g_3d_shview); ok = ok && (nb[10] != NULL); }
    if (ok && g_3d_tbnuv1_ready)   { nb[11] = nh3d_rebind_tbnuv1(h, g_3d_shview); ok = ok && (nb[11] != NULL); }
    if (ok && g_3d_pcf_uv1_ready)  { nb[12] = nh3d_rebind_pcf_uv1(h, g_3d_shview); ok = ok && (nb[12] != NULL); }
    if (ok && g_3d_casc_uv1_ready) { nb[13] = nh3d_rebind_casc_uv1(h, g_3d_shviewc[0][0], g_3d_shviewc[0][1]); ok = ok && (nb[13] != NULL); }
    // Arc C part 21: the USER+uv1 variant's DEDICATED bind group (slot-0 view -
    // the user-uv1 entry has no indexed-slot form; skip condition
    // g_3d_user_uv1_ready - a non-live lane keeps its NULL group).
    if (ok && g_3d_user_uv1_ready) { nb[14] = nh3d_rebind_useruv1(h, g_3d_shview); ok = ok && (nb[14] != NULL); }
    // Arc C deepening part 28: the skinning lane's DEDICATED cascade bind group
    // (BOTH slot-0 cascade views + the effective atlas sampler recaptured live -
    // skip condition g_3d_skinr_casc_ready - a non-live lane keeps its NULL
    // group).
    if (ok && g_3d_skinr_casc_ready) { nb[15] = nh3d_rebind_skin_casc(h, g_3d_shviewc[0][0], g_3d_shviewc[0][1]); ok = ok && (nb[15] != NULL); }
    return (ok && nh3d_error_gen() == gen0) ? 1 : 0;
}

/// Release the fourteen rebuilt-or-not group pointers from a FAILED
/// nh3d_atlas_samp_rebuild (NULL-guarded; the caller's rollback step).
// Arc C part 14: the eleventh pointer (the multi-UV group) joins.
// Arc C part 15: the twelfth pointer (the composed group) joins.
// Arc C part 19: the thirteenth pointer (the PCF-uv1 group) joins.
// Arc C part 20: the fourteenth pointer (the CASCADE-uv1 group) joins.
// Arc C part 21: the fifteenth pointer (the USER+uv1 group) joins.
// Arc C deepening part 28: the sixteenth pointer (the skinning cascade group)
// joins (the name tracks the count - the part-21 precedent).
static void nh3d_atlas_samp_release16(WGPUBindGroup *nb) {
    for (int k = 0; k < 16; k++) {
        if (nb[k] != NULL) wgpuBindGroupRelease(nb[k]);
    }
}

/// Arc C part 13: the ATLAS-SAMPLER setter (module state; the user sampler
/// REPLACES the host's shared sampler at binding 2 of every mesh-lane-family
/// group). SIBLING ENTRY (additive-only discipline). ENUMS: the raw glTF
///  sampler values (wrap_s/wrap_t in {10497 repeat, 33071 clamp-to-edge, 33648
// mirrored repeat}; min_filter in {9728, 9984, 9985, 9986, 9987}; mag_filter
// in {9728, 9985}) - the GltfTex fields pass VERBATIM (the importer validates
// the exact sets at parse; UNKNOWN values fail safe to the CPU arm's
// conventions at the mapping helpers, so hand-built records never crash the
// lane). VALIDATION (fail-closed BEFORE any state mutation or GPU work): NULL
// host/device/queue -> rc 1. LIFECYCLE: the slot-texture setter's shape
// verbatim (create -> swap -> gated rebuild -> install -> release the replaced
// override; the host-owned default is NEVER released). Returns 0 on success,
// 1 on refusal/failure. NO invalidation clear (consumption, not contents -
// the R103/R104 rationale). Single-threaded-main assumption matches the lane.
int nh3d_set_atlas_sampler(const Nh3dHost *h, int wrap_s, int wrap_t, int min_filter, int mag_filter) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (!nh3d_ensure(h)) return 1;
    // Step 1: build the replacement (plain creation-error class).
    WGPUSampler nsamp = nh3d_sampler_from_enums(h, wrap_s, wrap_t, min_filter, mag_filter);
    if (nsamp == NULL) return 1;
    // Step 2: swap the override global (the rebind helpers read it live).
    WGPUSampler osamp = g_3d_samp_ovr;
    g_3d_samp_ovr = nsamp;
    // Step 3: rebuild every live capturing group (GATED window).
    WGPUBindGroup nb[16];
    if (!nh3d_atlas_samp_rebuild(h, nb)) {
        // Rollback: restore the global, release the rebuilt groups + the new
        // sampler; the OLD state was never touched.
        g_3d_samp_ovr = osamp;
        nh3d_atlas_samp_release16(nb);
        wgpuSamplerRelease(nsamp);
        return 1;
    }
    // Step 4: install (release the old groups FIRST - they reference the old
    // sampler; the dependency order the resize path's step 4 established).
    if (nb[0] != NULL) { if (g_3d_bg != NULL) wgpuBindGroupRelease(g_3d_bg); g_3d_bg = nb[0]; }
    if (nb[1] != NULL) { if (g_3d_bg1 != NULL) wgpuBindGroupRelease(g_3d_bg1); g_3d_bg1 = nb[1]; }
    if (nb[2] != NULL) { if (g_3d_pcfbg != NULL) wgpuBindGroupRelease(g_3d_pcfbg); g_3d_pcfbg = nb[2]; }
    if (nb[3] != NULL) { if (g_3d_pcfbg1 != NULL) wgpuBindGroupRelease(g_3d_pcfbg1); g_3d_pcfbg1 = nb[3]; }
    if (nb[4] != NULL) { if (g_3d_pbgb != NULL) wgpuBindGroupRelease(g_3d_pbgb); g_3d_pbgb = nb[4]; }
    if (nb[5] != NULL) { if (g_3d_pbgb1 != NULL) wgpuBindGroupRelease(g_3d_pbgb1); g_3d_pbgb1 = nb[5]; }
    if (nb[6] != NULL) { if (g_3d_cbgb != NULL) wgpuBindGroupRelease(g_3d_cbgb); g_3d_cbgb = nb[6]; }
    if (nb[7] != NULL) { if (g_3d_cbgb1 != NULL) wgpuBindGroupRelease(g_3d_cbgb1); g_3d_cbgb1 = nb[7]; }
    if (nb[8] != NULL) { if (g_3d_skinr_bg != NULL) wgpuBindGroupRelease(g_3d_skinr_bg); g_3d_skinr_bg = nb[8]; }
    if (nb[9] != NULL) { if (g_3d_tnbgb != NULL) wgpuBindGroupRelease(g_3d_tnbgb); g_3d_tnbgb = nb[9]; }
    if (nb[10] != NULL) { if (g_3d_uvbg != NULL) wgpuBindGroupRelease(g_3d_uvbg); g_3d_uvbg = nb[10]; }
    if (nb[11] != NULL) { if (g_3d_tbn_uvbg != NULL) wgpuBindGroupRelease(g_3d_tbn_uvbg); g_3d_tbn_uvbg = nb[11]; }
    if (nb[12] != NULL) { if (g_3d_pcfuv1_bg != NULL) wgpuBindGroupRelease(g_3d_pcfuv1_bg); g_3d_pcfuv1_bg = nb[12]; }
    if (nb[13] != NULL) { if (g_3d_cascuv1_bg != NULL) wgpuBindGroupRelease(g_3d_cascuv1_bg); g_3d_cascuv1_bg = nb[13]; }
    // Arc C part 21: the USER+uv1 variant's DEDICATED group installs alongside
    // its siblings (NULL = the lane was not live during this rebuild).
    if (nb[14] != NULL) { if (g_3d_useruv1_bg != NULL) wgpuBindGroupRelease(g_3d_useruv1_bg); g_3d_useruv1_bg = nb[14]; }
    // Arc C deepening part 28: the skinning lane's DEDICATED cascade group installs
    // alongside its siblings (NULL = the lane was not live during this rebuild).
    if (nb[15] != NULL) { if (g_3d_skinr_bg_casc != NULL) wgpuBindGroupRelease(g_3d_skinr_bg_casc); g_3d_skinr_bg_casc = nb[15]; }
    // Step 5: release the replaced OVERRIDE sampler (NULL = the host-owned
    // default - never released; the groups no longer reference the old
    // override - step 4 released every capturing group that did).
    if (osamp != NULL) wgpuSamplerRelease(osamp);
    return 0;
}

/// Arc C part 13: the ATLAS-SAMPLER clear setter (restore the host's shared
/// sampler; idempotent - clearing the already-default state is rc 0 with NO
/// work, the view-equality short-circuit shape of nh3d_clear_slot_texture).
/// Same validation + lifecycle as nh3d_set_atlas_sampler. Returns 0 on
/// success, 1 on refusal/failure.
int nh3d_clear_atlas_sampler(const Nh3dHost *h) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (!nh3d_ensure(h)) return 1;
    if (g_3d_samp_ovr == NULL) return 0;   // already default: no-op
    WGPUSampler osamp = g_3d_samp_ovr;
    g_3d_samp_ovr = NULL;
    WGPUBindGroup nb[16];
    if (!nh3d_atlas_samp_rebuild(h, nb)) {
        g_3d_samp_ovr = osamp;
        nh3d_atlas_samp_release16(nb);
        return 1;
    }
    if (nb[0] != NULL) { if (g_3d_bg != NULL) wgpuBindGroupRelease(g_3d_bg); g_3d_bg = nb[0]; }
    if (nb[1] != NULL) { if (g_3d_bg1 != NULL) wgpuBindGroupRelease(g_3d_bg1); g_3d_bg1 = nb[1]; }
    if (nb[2] != NULL) { if (g_3d_pcfbg != NULL) wgpuBindGroupRelease(g_3d_pcfbg); g_3d_pcfbg = nb[2]; }
    if (nb[3] != NULL) { if (g_3d_pcfbg1 != NULL) wgpuBindGroupRelease(g_3d_pcfbg1); g_3d_pcfbg1 = nb[3]; }
    if (nb[4] != NULL) { if (g_3d_pbgb != NULL) wgpuBindGroupRelease(g_3d_pbgb); g_3d_pbgb = nb[4]; }
    if (nb[5] != NULL) { if (g_3d_pbgb1 != NULL) wgpuBindGroupRelease(g_3d_pbgb1); g_3d_pbgb1 = nb[5]; }
    if (nb[6] != NULL) { if (g_3d_cbgb != NULL) wgpuBindGroupRelease(g_3d_cbgb); g_3d_cbgb = nb[6]; }
    if (nb[7] != NULL) { if (g_3d_cbgb1 != NULL) wgpuBindGroupRelease(g_3d_cbgb1); g_3d_cbgb1 = nb[7]; }
    if (nb[8] != NULL) { if (g_3d_skinr_bg != NULL) wgpuBindGroupRelease(g_3d_skinr_bg); g_3d_skinr_bg = nb[8]; }
    if (nb[9] != NULL) { if (g_3d_tnbgb != NULL) wgpuBindGroupRelease(g_3d_tnbgb); g_3d_tnbgb = nb[9]; }
    if (nb[10] != NULL) { if (g_3d_uvbg != NULL) wgpuBindGroupRelease(g_3d_uvbg); g_3d_uvbg = nb[10]; }
    if (nb[11] != NULL) { if (g_3d_tbn_uvbg != NULL) wgpuBindGroupRelease(g_3d_tbn_uvbg); g_3d_tbn_uvbg = nb[11]; }
    if (nb[12] != NULL) { if (g_3d_pcfuv1_bg != NULL) wgpuBindGroupRelease(g_3d_pcfuv1_bg); g_3d_pcfuv1_bg = nb[12]; }
    if (nb[13] != NULL) { if (g_3d_cascuv1_bg != NULL) wgpuBindGroupRelease(g_3d_cascuv1_bg); g_3d_cascuv1_bg = nb[13]; }
    // Arc C part 21: the USER+uv1 variant's DEDICATED group installs alongside
    // its siblings (NULL = the lane was not live during this rebuild).
    if (nb[14] != NULL) { if (g_3d_useruv1_bg != NULL) wgpuBindGroupRelease(g_3d_useruv1_bg); g_3d_useruv1_bg = nb[14]; }
    // Arc C deepening part 28: the skinning lane's DEDICATED cascade group installs
    // alongside its siblings (NULL = the lane was not live during this rebuild).
    if (nb[15] != NULL) { if (g_3d_skinr_bg_casc != NULL) wgpuBindGroupRelease(g_3d_skinr_bg_casc); g_3d_skinr_bg_casc = nb[15]; }
    wgpuSamplerRelease(osamp);
    return 0;
}

/// Arc C part 13: the SLOT-SAMPLER setter (per-kind user sampler REPLACES the
/// host's shared sampler at the kind's slot-sampler binding). KIND mirrors the
/// runtime GLTF_SLOT_* numbering EXACTLY (the import bridge passes GltfSlot.kind
/// verbatim, mirroring nh3d_set_slot_texture): 0 = MR, 1 = NRM (the tan-NRM
/// variant's binding 14), 2 = OCC, 3 = EMI; anything else refuses closed.
/// ENUMS: the raw glTF values (the GltfTex fields pass verbatim; unknown fail
///  safe at the mapping helpers). The sampler lifecycle is INDEPENDENT of the
/// pixel lifecycle (a sampler change never re-uploads pixels - the sibling-
/// setter architecture's rationale). Same validation + lifecycle shape as
/// nh3d_set_atlas_sampler (the rebuild rides nh3d_slot_rebuild - the slot
/// samplers enter ONLY the main/PBR/tan-NRM families). Returns 0 on success,
/// 1 on refusal/failure. NO invalidation clear. Single-threaded-main.
int nh3d_set_slot_sampler(const Nh3dHost *h, int kind, int wrap_s, int wrap_t, int min_filter, int mag_filter) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (kind < 0 || kind > 3) return 1;
    if (!nh3d_ensure(h)) return 1;
    // Step 1: build the replacement (plain creation-error class).
    WGPUSampler nsamp = nh3d_sampler_from_enums(h, wrap_s, wrap_t, min_filter, mag_filter);
    if (nsamp == NULL) return 1;
    // Step 2: swap the kind's override global (the rebind helpers read it live).
    WGPUSampler osamp;
    if (kind == 0)      { osamp = g_3d_slot_mr_samp;  g_3d_slot_mr_samp = nsamp; }
    else if (kind == 1) { osamp = g_3d_slot_nrm_samp; g_3d_slot_nrm_samp = nsamp; }
    else if (kind == 2) { osamp = g_3d_slot_occ_samp; g_3d_slot_occ_samp = nsamp; }
    else                { osamp = g_3d_slot_emi_samp; g_3d_slot_emi_samp = nsamp; }
    // Step 3: rebuild every live capturing group (GATED window).
    WGPUBindGroup nb0 = NULL, nb1 = NULL, np0 = NULL, np1 = NULL, nt0 = NULL, nu0 = NULL, ntu0 = NULL, npc0 = NULL, ncu0 = NULL, nuu0 = NULL, nsc0 = NULL;
    if (!nh3d_slot_rebuild(h, &nb0, &nb1, &np0, &np1, &nt0, &nu0, &ntu0, &npc0, &ncu0, &nuu0, &nsc0)) {
        if (kind == 0)      { g_3d_slot_mr_samp = osamp; }
        else if (kind == 1) { g_3d_slot_nrm_samp = osamp; }
        else if (kind == 2) { g_3d_slot_occ_samp = osamp; }
        else                { g_3d_slot_emi_samp = osamp; }
        nh3d_slot_release11(nb0, nb1, np0, np1, nt0, nu0, ntu0, npc0, ncu0, nuu0, nsc0);
        wgpuSamplerRelease(nsamp);
        return 1;
    }
    // Step 4: install (release the old groups FIRST).
    if (nb0 != NULL) { if (g_3d_bg != NULL) wgpuBindGroupRelease(g_3d_bg); g_3d_bg = nb0; }
    if (nb1 != NULL) { if (g_3d_bg1 != NULL) wgpuBindGroupRelease(g_3d_bg1); g_3d_bg1 = nb1; }
    if (np0 != NULL) { if (g_3d_pbgb != NULL) wgpuBindGroupRelease(g_3d_pbgb); g_3d_pbgb = np0; }
    if (np1 != NULL) { if (g_3d_pbgb1 != NULL) wgpuBindGroupRelease(g_3d_pbgb1); g_3d_pbgb1 = np1; }
    if (nt0 != NULL) { if (g_3d_tnbgb != NULL) wgpuBindGroupRelease(g_3d_tnbgb); g_3d_tnbgb = nt0; }
    if (nu0 != NULL) { if (g_3d_uvbg != NULL) wgpuBindGroupRelease(g_3d_uvbg); g_3d_uvbg = nu0; }
    if (ntu0 != NULL) { if (g_3d_tbn_uvbg != NULL) wgpuBindGroupRelease(g_3d_tbn_uvbg); g_3d_tbn_uvbg = ntu0; }
    if (npc0 != NULL) { if (g_3d_pcfuv1_bg != NULL) wgpuBindGroupRelease(g_3d_pcfuv1_bg); g_3d_pcfuv1_bg = npc0; }
    if (ncu0 != NULL) { if (g_3d_cascuv1_bg != NULL) wgpuBindGroupRelease(g_3d_cascuv1_bg); g_3d_cascuv1_bg = ncu0; }
    // Arc C part 21: the USER+uv1 variant's DEDICATED group installs alongside
    // its siblings (NULL = the lane was not live during this rebuild).
    if (nuu0 != NULL) { if (g_3d_useruv1_bg != NULL) wgpuBindGroupRelease(g_3d_useruv1_bg); g_3d_useruv1_bg = nuu0; }
    // Arc C deepening part 28: the skinning lane's DEDICATED cascade group installs
    // alongside its siblings (NULL = the lane was not live during this rebuild).
    if (nsc0 != NULL) { if (g_3d_skinr_bg_casc != NULL) wgpuBindGroupRelease(g_3d_skinr_bg_casc); g_3d_skinr_bg_casc = nsc0; }
    // Step 5: release the replaced OVERRIDE sampler (NULL = host-owned default).
    if (osamp != NULL) wgpuSamplerRelease(osamp);
    return 0;
}

/// Arc C part 13: the SLOT-SAMPLER clear setter (restore the host's shared
/// sampler for one kind; idempotent - clearing an already-default kind is rc 0
/// with NO work). Same KIND encoding + validation as nh3d_set_slot_sampler.
/// Same lifecycle shape (swap -> gated rebuild -> install -> release the
/// replaced override); on failure the OLD state survives byte-identically.
/// Returns 0 on success, 1 on refusal/failure.
int nh3d_clear_slot_sampler(const Nh3dHost *h, int kind) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (kind < 0 || kind > 3) return 1;
    if (!nh3d_ensure(h)) return 1;
    WGPUSampler cur = (kind == 0) ? g_3d_slot_mr_samp : ((kind == 1) ? g_3d_slot_nrm_samp
                    : ((kind == 2) ? g_3d_slot_occ_samp : g_3d_slot_emi_samp));
    if (cur == NULL) return 0;   // already default: no-op
    if (kind == 0)      { g_3d_slot_mr_samp = NULL; }
    else if (kind == 1) { g_3d_slot_nrm_samp = NULL; }
    else if (kind == 2) { g_3d_slot_occ_samp = NULL; }
    else                { g_3d_slot_emi_samp = NULL; }
    WGPUBindGroup nb0 = NULL, nb1 = NULL, np0 = NULL, np1 = NULL, nt0 = NULL, nu0 = NULL, ntu0 = NULL, npc0 = NULL, ncu0 = NULL, nuu0 = NULL, nsc0 = NULL;
    if (!nh3d_slot_rebuild(h, &nb0, &nb1, &np0, &np1, &nt0, &nu0, &ntu0, &npc0, &ncu0, &nuu0, &nsc0)) {
        if (kind == 0)      { g_3d_slot_mr_samp = cur; }
        else if (kind == 1) { g_3d_slot_nrm_samp = cur; }
        else if (kind == 2) { g_3d_slot_occ_samp = cur; }
        else                { g_3d_slot_emi_samp = cur; }
        nh3d_slot_release11(nb0, nb1, np0, np1, nt0, nu0, ntu0, npc0, ncu0, nuu0, nsc0);
        return 1;
    }
    if (nb0 != NULL) { if (g_3d_bg != NULL) wgpuBindGroupRelease(g_3d_bg); g_3d_bg = nb0; }
    if (nb1 != NULL) { if (g_3d_bg1 != NULL) wgpuBindGroupRelease(g_3d_bg1); g_3d_bg1 = nb1; }
    if (np0 != NULL) { if (g_3d_pbgb != NULL) wgpuBindGroupRelease(g_3d_pbgb); g_3d_pbgb = np0; }
    if (np1 != NULL) { if (g_3d_pbgb1 != NULL) wgpuBindGroupRelease(g_3d_pbgb1); g_3d_pbgb1 = np1; }
    if (nt0 != NULL) { if (g_3d_tnbgb != NULL) wgpuBindGroupRelease(g_3d_tnbgb); g_3d_tnbgb = nt0; }
    if (nu0 != NULL) { if (g_3d_uvbg != NULL) wgpuBindGroupRelease(g_3d_uvbg); g_3d_uvbg = nu0; }
    if (ntu0 != NULL) { if (g_3d_tbn_uvbg != NULL) wgpuBindGroupRelease(g_3d_tbn_uvbg); g_3d_tbn_uvbg = ntu0; }
    if (npc0 != NULL) { if (g_3d_pcfuv1_bg != NULL) wgpuBindGroupRelease(g_3d_pcfuv1_bg); g_3d_pcfuv1_bg = npc0; }
    if (ncu0 != NULL) { if (g_3d_cascuv1_bg != NULL) wgpuBindGroupRelease(g_3d_cascuv1_bg); g_3d_cascuv1_bg = ncu0; }
    // Arc C part 21: the USER+uv1 variant's DEDICATED group installs alongside
    // its siblings (NULL = the lane was not live during this rebuild).
    if (nuu0 != NULL) { if (g_3d_useruv1_bg != NULL) wgpuBindGroupRelease(g_3d_useruv1_bg); g_3d_useruv1_bg = nuu0; }
    // Arc C deepening part 28: the skinning lane's DEDICATED cascade group installs
    // alongside its siblings (NULL = the lane was not live during this rebuild).
    if (nsc0 != NULL) { if (g_3d_skinr_bg_casc != NULL) wgpuBindGroupRelease(g_3d_skinr_bg_casc); g_3d_skinr_bg_casc = nsc0; }
    wgpuSamplerRelease(cur);
    return 0;
}

// ---- Arc C part 12: GPU TANGENT CONSUMPTION (the import arc's top follow-up
// - "GPU tangent consumption": the R137 CPU arm plumbed TANGENT through the
// vertex record + the sw3d PBR entry consumed it for NRM normal mapping with
// numpy-mirror byte-exact oracles, but mesh_flatten SKIPPED tangents and the
// GPU stride-32 layout carried none) ------------------------------------------
// See render3d_common.h's ARC-C-PART-12 section for the full sign-off record.
// The design in one paragraph: runtime/mesh3d.blood gained mesh_flatten_tan
// (the stride-48 stream: pos3 nrm3 uv2 tan4 = 12 floats per vertex; the first
// 8 floats per vertex are BYTE-IDENTICAL to mesh_flatten's stride-32 output -
// mesh_flatten itself stays untouched, every pre-existing consumer keeps its
// stream byte-identically). The public draw entry nh3d_draw_mesh_tan accepts
// that stream and routes: when NRM consumption is NOT active it SPLITS the
// stream back to stride-32 (per-vertex memcpy of the first 32 bytes) and
// delegates to nh3d_draw_mesh_slot - the standard knob chain handles the draw
// verbatim, so a tangent-bearing mesh renders IDENTICALLY to its tangent-less
// twin whenever no NRM is consumed (the plumbing-inertness contract, pinned by
// the demo GPU leg + host-depth section T2). NRM consumption activates iff ALL
// THREE hold: (a) the per-draw tangent gate passes (EVERY vertex carries
// tan_w != 0 - the element-wise scan mirrors the CPU arm's per-triangle gate
// at mesh granularity; the importer validates count == POSITION count, so
// imported assets agree lane-for-lane), (b) the PBR knob is ON (NRM is a
// PBR-entry feature on BOTH lanes - the R137 scoping mirrored), and (c) an NRM
// slot texture is bound (the view differs from the white-default sentinel).
// The active path draws through the lazily created TAN-NRM pipeline variant
// (stride-48 vertex state + the tangent interpolant + binding 10 nrm_tex +
// fs_mesh_pbr_tbn - the PBR kernel with the R137-mirrored TBN prefix). The
// kind-1 setter refusal LIFTS with this arc (the deferral the refusal pinned
// is closed); the two check-script pins that encoded it flip with justification
// (scripts/gltf-demo-check.sh S-g battery + scripts/host-depth-check.sh ST6).
// PRE-VERIFIED on macOS arm64 / wgpu-native v29 via the standalone real-Metal
// probe BEFORE wiring (the house abort trap): the stride-48 vertex layout +
// Float32x4 tangent attribute + the vec4f tangent interpolant + the WGSL TBN
// math (normalize/cross/dot/select all confirmed in naga v29) with the
// closed-form C oracle BYTE-EXACT at every probe pixel (flat-blue near-
// identity d=(0,0,0); red-dominant tilt + handedness mirror d=(0,0,0); the
// degenerate-frame geometric fallback exact; the sign-fold teeth firing), the
// side-stream alternative shape (two vertex buffers - validated, NOT chosen:
// the single stride-48 buffer keeps ONE FFI array + ONE SetVertexBuffer call),
// and the 11-entry bind-group layout (binding 10 = NRM) validating + sampling
// cleanly. Probe artifact: /tmp throwaway (deleted after landing). Device
// limits documented by the probe: maxVertexBufferArrayStride 2048,
// maxVertexAttributes 16, maxInterStageShaderVariables 16 - stride 48 + 4
// attributes + 5 inter-stage variables sit far inside every limit.
// ERROR CLASSES ENCOUNTERED BY THE PROBE (documented for the next arc): a
// pipeline/pass DEPTH-FORMAT mismatch (pipeline declares Depth32Float while
// the pass carries no depth attachment) is a SUBMIT-TIME PANIC class - the
// uncaptured-error counter does NOT catch it (the first probe run aborted
// exactly here); every pass drawing through a depth-stated pipeline MUST carry
// the matching attachment (this section's pass does).

// Arc C part 12: the TAN-NRM variant WGSL - the production kMesh3dPbrWgsl
// with THREE additions: (1) the vertex stage gains the tangent attribute
// (@location(3) vec4f: xyz direction + w handedness) and rides it through as
// a SECOND interpolant (@location(4) - the hardware perspective-correct
// interpolation matches the R134 premultiplied construction the CPU arm
// mirrors); (2) binding 10 carries the NRM slot texture; (3) fs_mesh_pbr_tbn
// computes the perturbed shading normal with the R137 CPU-arm construction
// VERBATIM (sw3d.blood fb_draw_mesh_3d_sw_pbr_mat :993-1048): N_hat =
// normalize(interpolated N); Gram-Schmidt T' = T - N(N.T) with the tt <= 1e-12
// degenerate guard falling back to the geometric normal; B' = cross(N_hat, T')
// x sign(W_interp) (the interpolated w sign-folds deterministically - uniform-w
// triangles recover their sign exactly, mixed-w triangles are degenerate
// assets); glTF normal-map decode t = ((2r-1)*sc, (2g-1)*sc, 2b-1) with the
// scale from MatU.pad2; n' = normalize(T't.x + B't.y + N t.z) with the
// zero-length defense keeping the geometric normal. The kernel body below the
// TBN block is kMesh3dPbrWgsl VERBATIM with i.nrm swapped for the perturbed
// sn (the CPU arm feeds pbr_shade the perturbed normal - the degenerate guard
// + normalize ride sn, the parity target's contract). SEPARATE source string
// (the kMesh3dPcfWgsl/kMesh3dAlphaWgsl isolation precedent): the DEFAULT and
// PBR module strings are NEVER touched by this lane, so every pre-existing
// consumer is byte-identical by construction. UNLIT inertness: the unlit
// early return sits BEFORE the TBN block (no normal-dependent term survives -
// the sw3d "NRM inert under unlit" parity).
static const char kMesh3dTanNrmWgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f, @location(3) tan: vec4f };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f, @location(3) pos: vec3f, @location(4) tan: vec4f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    // MatU: the SAME 64B layout as every other variant (sixteen plain f32
    // fields; the C-side upload order matches exactly). Arc C part 12: the
    // former pad2 slot (@28) now carries the NRM SCALE factor (fs_mesh_pbr_tbn
    // consumes it; DEFAULT 1.0 = the glTF spec default - every other stage
    // declares pad2 and never reads it, so the upload-site change is
    // pixel-neutral for them).
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    // Bindings 1/2 (atlas/sampler) stay declared and bound for layout symmetry
    // with the PBR variant (fs_mesh_pbr_tbn reads the material albedo from
    // MatU INSTEAD - deviation W3 parity; unused entries are legal WebGPU).
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    "@group(0) @binding(5) var<uniform> matu: MatU;\n"
    "@group(0) @binding(6) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(7) var mr_tex: texture_2d<f32>;\n"
    "@group(0) @binding(8) var occ_tex: texture_2d<f32>;\n"
    "@group(0) @binding(9) var emi_tex: texture_2d<f32>;\n"
    // Arc C part 12: binding 10 - the NRM slot texture (Float sampleType, 2D,
    // fragment-only; the entry shape mirrors bindings 7/8/9 exactly). The
    // tan draw entry's routing rule guarantees a USER-set texture whenever
    // this variant draws (the white-default sentinel routes elsewhere), so the
    // TBN block never samples the white default.
    "@group(0) @binding(10) var nrm_tex: texture_2d<f32>;\n"
    // Arc C part 13 (slot samplers): bindings 11/12/13/14 carry the MR/OCC/
    // EMI/NRM slot SAMPLERS; fs_mesh_pbr_tbn consumes ALL FOUR (the TBN block
    // samples nrm_tex through nrm_samp). The DEFAULT captures bind h->sampler
    // ITSELF (neutrality by construction).
    "@group(0) @binding(11) var mr_samp: sampler;\n"
    "@group(0) @binding(12) var occ_samp: sampler;\n"
    "@group(0) @binding(13) var emi_samp: sampler;\n"
    "@group(0) @binding(14) var nrm_samp: sampler;\n"
    "@vertex fn vs_mesh_tan(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    o.pos = i.pos;\n"
    "    o.tan = i.tan;\n"
    "    return o;\n"
    "}\n"
    // fs_mesh_pbr_tbn: the fs_mesh_pbr body with the R137-mirrored TBN prefix
    // (construction + gates above) and i.nrm swapped for the perturbed sn in
    // the degenerate guard + normalize (the CPU arm feeds pbr_shade the
    // perturbed normal; a gate failure leaves sn at the geometric normal
    // verbatim - today's expression, byte-identical).
    "@fragment fn fs_mesh_pbr_tbn(i: VsOut) -> @location(0) vec4f {\n"
    "    let mrt = textureSample(mr_tex, mr_samp, i.uv);\n"  // part 13: MR slot sampler
    "    let m = clamp(matu.metallic * mrt.b, 0.0, 1.0);\n"
    "    let r = clamp(matu.roughness * mrt.g, 0.0, 1.0);\n"
    "    let base = vec3f(matu.ar, matu.ag, matu.ab);\n"
    "    let emt = textureSample(emi_tex, emi_samp, i.uv);\n"  // part 13: EMI slot sampler
    "    let emv = vec3f(matu.er, matu.eg, matu.eb) * emt.rgb;\n"
    "    if (matu.unlit > 0.5) {\n"
        "        return vec4f(base + emv, 1.0);\n"
    "    }\n"
    "    let vraw = vec3f(matu.camx, matu.camy, matu.camz) - i.pos;\n"
    "    let lraw = vp.light;\n"
    // Arc C part 12 (TBN normal mapping - the R137 CPU-arm mirror): the
    // perturbed shading normal. Gate structure (documented divergences from
    // the CPU arm): the per-TRIANGLE all-three-vertices gate runs C-SIDE as
    // the per-DRAW tangent scan (mesh granularity - the importer validates
    // count == POSITION count, so imported assets never mix); the slot-resolves
    // gate is STRUCTURAL (the routing rule binds a user texture or never draws
    // here); the lit gate is the unlit early return above. What remains in-
    // shader: the Gram-Schmidt degenerate guard (tt <= 1e-12 -> geometric
    // fallback) + the zero-length-sum defense (dot(np,np) > 0), both verbatim
    // CPU-arm semantics.
    "    var sn = i.nrm;\n"
    "    {\n"
    "        let nh = normalize(i.nrm);\n"
    "        let dnt = dot(nh, i.tan.xyz);\n"
    "        let tp = i.tan.xyz - nh * dnt;\n"
    "        let tt = dot(tp, tp);\n"
    "        if (tt > 1.0e-12) {\n"
    "            let th = normalize(tp);\n"
    "            let hnd = select(1.0, -1.0, i.tan.w < 0.0);\n"
    "            let bh = cross(nh, th) * hnd;\n"
        "            let nt = textureSample(nrm_tex, nrm_samp, i.uv);\n"  // part 13: NRM slot sampler
        "            let sc = matu.pad2;\n"
    "            let t = vec3f((2.0 * nt.r - 1.0) * sc, (2.0 * nt.g - 1.0) * sc, 2.0 * nt.b - 1.0);\n"
    "            let np = th * t.x + bh * t.y + nh * t.z;\n"
    "            if (dot(np, np) > 0.0) {\n"
    "                sn = normalize(np);\n"
    "            }\n"
    "        }\n"
    "    }\n"
    "    if (dot(sn, sn) <= 0.0 || dot(vraw, vraw) <= 0.0 || dot(lraw, lraw) <= 0.0) {\n"
    "        return vec4f(base + emv, 1.0);\n"
    "    }\n"
    "    let n = normalize(sn);\n"
    "    let v = normalize(vraw);\n"
    "    let l = normalize(lraw);\n"
    "    let nol = dot(n, l);\n"
    "    let nov = dot(n, v);\n"
    "    if (nol <= 0.0 || nov <= 0.0) {\n"
    "        return vec4f(emv, 1.0);\n"
    "    }\n"
    "    let hraw = v + l;\n"
    "    if (dot(hraw, hraw) == 0.0) {\n"
    "        let d = base * ((1.0 - m) * nol);\n"
    "        return vec4f(d * vp.light + emv, 1.0);\n"
    "    }\n"
    "    let h = normalize(hraw);\n"
    "    let noh = dot(n, h);\n"
    "    let voh = dot(v, h);\n"
    "    let nohc = clamp(noh, 0.0, 1.0);\n"
    "    let vohc = clamp(voh, 0.0, 1.0);\n"
    "    let nolc = clamp(nol, 0.0, 1.0);\n"
    "    let novc = clamp(nov, 0.0, 1.0);\n"
    "    let a = r * r;\n"
    "    let a2 = a * a;\n"
    "    let den = nohc * nohc * (a2 - 1.0) + 1.0;\n"
    "    if (den <= 0.0) {\n"
    "        return vec4f(base + emv, 1.0);\n"
    "    }\n"
    "    let PI: f32 = 3.14159265;\n"
    "    let d_ggx = a2 / (PI * den * den);\n"
    "    let gl = (2.0 * nolc) / (nolc + sqrt(a2 + (1.0 - a2) * nolc * nolc));\n"
    "    let gv = (2.0 * novc) / (novc + sqrt(a2 + (1.0 - a2) * novc * novc));\n"
    "    let g = gl * gv;\n"
    "    let u = 1.0 - vohc;\n"
    "    let u5 = u * u * u * u * u;\n"
    "    let f0r = 0.04 * (1.0 - m) + base.r * m;\n"
    "    let f0g = 0.04 * (1.0 - m) + base.g * m;\n"
    "    let f0b = 0.04 * (1.0 - m) + base.b * m;\n"
    "    let fr = f0r + (1.0 - f0r) * u5;\n"
    "    let fg = f0g + (1.0 - f0g) * u5;\n"
    "    let fb = f0b + (1.0 - f0b) * u5;\n"
    "    let kd = (1.0 - m) * nolc;\n"
    "    let dr = base.r * kd * vp.light.x;\n"
    "    let dg = base.g * kd * vp.light.y;\n"
    "    let db = base.b * kd * vp.light.z;\n"
    "    let inv = 1.0 / (4.0 * nolc * novc);\n"
    "    let sr = d_ggx * g * fr * inv * vp.light.x;\n"
    "    let sg = d_ggx * g * fg * inv * vp.light.y;\n"
    "    let sb = d_ggx * g * fb * inv * vp.light.z;\n"
    "    let lit = vec3f(dr + sr, dg + sg, db + sb);\n"
    "    let oct = textureSample(occ_tex, occ_samp, i.uv);\n"  // part 13: OCC slot sampler
    "    let ao = 1.0 + (oct.r - 1.0) * matu.occ_strength;\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, su, i.lsp.z - biasu.bias);\n"
    "    let c = (base * (ao * vp.ambient) + lit) * sh;\n"
    "    return vec4f(c + emv, 1.0);\n"
    "}\n";

// Arc C part 12: the stride-48 tangent vertex buffer (LAZY - created by
// nh3d_tannrm_ensure on the first NRM-active draw; consumers that never reach
// the active path pay zero memory, the round-103 variant-isolation precedent).
// Sized at the mesh-lane capacity (MESH3D_MAX_VERTS * 48 bytes). DEDICATED
// (the R103 cross-lane-reuse lesson: g_3d_vbuf stays stride-32 untouched).
static WGPUBuffer g_3d_tvbuf = NULL;
// The tan-NRM pipeline variant state (lazy; the ready flag merges with the
// tentative def above - zero-initializer match, the skinning-lane pattern).
static WGPURenderPipeline g_3d_pipe_tannrm = NULL;
static WGPUBindGroupLayout g_3d_tannrm_blay = NULL;

/// Arc C part 12: lazy one-time setup of the TAN-NRM pipeline variant - the
/// 11-entry bind-group layout (the PBR variant's 10 entries PLUS binding 10,
/// the NRM slot texture), the stride-48 vertex state (pos3@0 nrm3@12 uv2@24
/// tan4@32 - the mesh_flatten_tan layout; Float32x4 at offset 32 ->
/// @location(3)), the shader module from kMesh3dTanNrmWgsl, the render
/// pipeline (vs_mesh_tan / fs_mesh_pbr_tbn), the stride-48 vertex buffer, and
/// the bind group (PBR entries + binding 10 = the CURRENT NRM view). Mirrors
/// nh3d_pbr_ensure's shape; idempotent; g_3d_tannrm_ready is set LAST so a
/// partial failure can never expose a half-built state. Every creation gated
/// on the engine-wide error counter (the R117 Phase-0 contract: v29 may return
/// NON-NULL handles even on failure - any Path-A error inside a creation
/// window fails THIS draw closed). PRECONDITION: nh3d_ensure(h) succeeded.
/// Called ONLY from nh3d_draw_mesh_tan's NRM-active branch.
static int nh3d_tannrm_ensure(const Nh3dHost *h) {
    if (g_3d_tannrm_ready) return 1;
    if (!nh3d_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_ubuf == NULL || g_3d_shview == NULL || g_3d_svsamp == NULL) return 0;
    if (!nh3d_biasub_ensure(h)) return 0;
    if (!nh3d_matub_ensure(h)) return 0;
    // Defense-in-depth (never NULL after nh3d_ensure + the part-11 setters).
    if (g_3d_slot_mr_view == NULL || g_3d_slot_occ_view == NULL || g_3d_slot_emi_view == NULL) return 0;
    if (g_3d_slot_nrm_view == NULL) return 0;
    int gen0 = nh3d_error_gen();
    // 15-entry layout (Arc C part 13): bindings 0-9 MIRROR nh3d_pbr_ensure's
    // entries exactly
    // (same types/visibility/order - the standing R107 shape), binding 10 adds
    // the NRM slot texture (the binding-7/8/9 entry shape verbatim).
    // Part 13 adds 11/12/13/14: the MR/OCC/EMI/NRM slot SAMPLERS (the
    // binding-2 entry shape verbatim; fs_mesh_pbr_tbn consumes all four).
    WGPUBindGroupLayoutEntry be[15];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[4] = (WGPUBindGroupLayoutEntry){ .binding = 4, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    be[5] = (WGPUBindGroupLayoutEntry){ .binding = 5, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[6] = (WGPUBindGroupLayoutEntry){ .binding = 6, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[7] = (WGPUBindGroupLayoutEntry){ .binding = 7, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[8] = (WGPUBindGroupLayoutEntry){ .binding = 8, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[9] = (WGPUBindGroupLayoutEntry){ .binding = 9, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[10] = (WGPUBindGroupLayoutEntry){ .binding = 10, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[11] = (WGPUBindGroupLayoutEntry){ .binding = 11, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[12] = (WGPUBindGroupLayoutEntry){ .binding = 12, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[13] = (WGPUBindGroupLayoutEntry){ .binding = 13, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[14] = (WGPUBindGroupLayoutEntry){ .binding = 14, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 15;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    if (blay == NULL || nh3d_error_gen() != gen0) return 0;
    // Store the layout for the resize path's bind-group rebuild (g_3d_tnbgb
    // captures g_3d_shview at binding 3 - site 14 of the resize audit).
    g_3d_tannrm_blay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    if (play == NULL || nh3d_error_gen() != gen0) return 0;
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dTanNrmWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    // The WGSL parse class panics natively on invalid source (the house abort
    // trap); the probe pre-verified this module's shape on real Metal.
    if (mod == NULL || nh3d_error_gen() != gen0) return 0;
    // Stride-48 vertex state: FOUR attributes (the mesh_flatten_tan layout).
    WGPUVertexAttribute va[4];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    va[3] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x4, .offset = 32, .shaderLocation = 3 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 48; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 4; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh_tan");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mesh_pbr_tbn");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-tan-nrm");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: IDENTICAL to the PBR variant (the same pass shape
    // with the SAME depth attachment - the probe's panic class: a depth-stated
    // pipeline REQUIRES the matching pass attachment; this lane's pass carries
    // it).
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    g_3d_pipe_tannrm = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pipe_tannrm == NULL || nh3d_error_gen() != gen1) return 0;
    // The stride-48 vertex buffer (DEDICATED - g_3d_vbuf stays stride-32).
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = (uint64_t)MESH3D_MAX_VERTS * 48u;
    bd.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
    g_3d_tvbuf = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_tvbuf == NULL || nh3d_error_gen() != gen1) return 0;
    // Bind group: the PBR variant's entries verbatim + binding 10 (the CURRENT
    // NRM view - live read; the rebind helper recaptures it on every resize
    // rebuild).
    // Arc C part 13: binding 2 the EFFECTIVE atlas sampler; bindings
    // 11/12/13/14 the EFFECTIVE MR/OCC/EMI/NRM slot samplers (live reads).
    WGPUBindGroupEntry ge[15];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = g_3d_shview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .textureView = g_3d_slot_mr_view };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .textureView = g_3d_slot_occ_view };
    ge[9] = (WGPUBindGroupEntry){ .binding = 9, .textureView = g_3d_slot_emi_view };
    ge[10] = (WGPUBindGroupEntry){ .binding = 10, .textureView = g_3d_slot_nrm_view };
    ge[11] = (WGPUBindGroupEntry){ .binding = 11, .sampler = nh3d_eff_slot_samp(h, 0) };
    ge[12] = (WGPUBindGroupEntry){ .binding = 12, .sampler = nh3d_eff_slot_samp(h, 2) };
    ge[13] = (WGPUBindGroupEntry){ .binding = 13, .sampler = nh3d_eff_slot_samp(h, 3) };
    ge[14] = (WGPUBindGroupEntry){ .binding = 14, .sampler = nh3d_eff_slot_samp(h, 1) };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 15;
    int gen2 = nh3d_error_gen();
    g_3d_tnbgb = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_tnbgb == NULL || nh3d_error_gen() != gen2) return 0;
    g_3d_tannrm_ready = 1;
    return 1;
}

/// Arc C part 12: rebuild the tan-NRM variant's bind group against the NEW
/// shadow view (the resize path's step-2 shape; mirrors nh3d_rebind_pbr plus
/// binding 10 reading the CURRENT NRM view live). Returns NULL on any
/// precondition failure (the caller's skip condition: a non-live lane keeps
/// its NULL group).
static WGPUBindGroup nh3d_rebind_tannrm(const Nh3dHost *h, WGPUTextureView nview) {
    if (!g_3d_tannrm_ready || g_3d_tannrm_blay == NULL) return NULL;
    if (g_3d_ubuf == NULL || h->atlas_view == NULL || h->sampler == NULL) return NULL;
    if (nview == NULL || g_3d_svsamp == NULL || g_3d_matub == NULL || g_3d_biasub == NULL) return NULL;
    if (g_3d_slot_mr_view == NULL || g_3d_slot_occ_view == NULL || g_3d_slot_emi_view == NULL) return NULL;
    if (g_3d_slot_nrm_view == NULL) return NULL;
    WGPUBindGroupEntry ge[15];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = nview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .textureView = g_3d_slot_mr_view };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .textureView = g_3d_slot_occ_view };
    ge[9] = (WGPUBindGroupEntry){ .binding = 9, .textureView = g_3d_slot_emi_view };
    ge[10] = (WGPUBindGroupEntry){ .binding = 10, .textureView = g_3d_slot_nrm_view };
    // Arc C part 13: the EFFECTIVE slot samplers (live reads).
    ge[11] = (WGPUBindGroupEntry){ .binding = 11, .sampler = nh3d_eff_slot_samp(h, 0) };
    ge[12] = (WGPUBindGroupEntry){ .binding = 12, .sampler = nh3d_eff_slot_samp(h, 2) };
    ge[13] = (WGPUBindGroupEntry){ .binding = 13, .sampler = nh3d_eff_slot_samp(h, 3) };
    ge[14] = (WGPUBindGroupEntry){ .binding = 14, .sampler = nh3d_eff_slot_samp(h, 1) };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_tannrm_blay; bgd.entries = ge; bgd.entryCount = 15;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Arc C part 12: the NRM-ACTIVE draw path (INTERNAL - reached only from
/// nh3d_draw_mesh_tan's active branch). Uploads the stride-48 stream into the
/// dedicated tangent vertex buffer and draws through the tan-NRM variant: the
/// VP/BiasU/MatU uploads mirror nh3d_draw_mesh_slot's shapes EXACTLY (the
/// MatU upload carries the camera extraction + the NRM scale in pad2), the
/// pass carries the depth attachment (the probe's panic class), and the knob
/// chain is REPLACED (documented knob exclusion: MRT/USER/cascade/PCF/alpha
/// are IGNORED while NRM consumption runs - the tan entry serves the material
/// family; composed variants are additive future work, the W4 deferral class).
/// Slot 0 ONLY (the tan entry has no indexed-slot form - documented).
static int nh3d_draw_mesh_tan_nrm(const Nh3dHost *h, const float *verts, uint64_t nv,
                                  const uint16_t *idx, uint64_t ni, const float *view_proj,
                                  const float *light, float ambient, int clear_first) {
    if (!nh3d_tannrm_ensure(h)) return 1;
    wgpuQueueWriteBuffer(h->queue, g_3d_tvbuf, 0, verts, (size_t)(nv * 48));
    wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx, (size_t)(ni * 2));
    // VP uniform (the 144B lane layout - identical to nh3d_draw_mesh_slot).
    float ub[36];
    memcpy(ub, view_proj, 64u);
    float lvp[16];
    nh3d_shadow_viewproj_at(0, lvp);
    memcpy(ub + 16, lvp, 64u);
    ub[32] = light[0]; ub[33] = light[1]; ub[34] = light[2];
    ub[35] = ambient;
    wgpuQueueWriteBuffer(h->queue, g_3d_ubuf, 0, ub, 144u);
    // Camera extraction (the PBR family's documented precondition - a
    // rank-deficient / non-perspective vp fails THIS draw closed).
    float mcam[3] = { 0.0f, 0.0f, 0.0f };
    if (!nh3d_vp_cam(view_proj, mcam)) return 1;
    // BiasU (slot 0's bias - the tan entry is slot-0 only).
    float bu[2];
    bu[0] = g_3d_shl_bias[0];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    // MatU (the shared 64B upload - the SAME order as every other variant;
    // field 7 (@28, the former pad2) now carries the NRM scale).
    float mu[16];
    mu[0] = g_3d_mat_alb[0]; mu[1] = g_3d_mat_alb[1]; mu[2] = g_3d_mat_alb[2]; mu[3] = g_3d_mat_alpha;
    mu[4] = g_3d_mat_m;      mu[5] = g_3d_mat_r;      mu[6] = g_3d_mat_occ_strength; mu[7] = g_3d_mat_nrm_scale;
    mu[8] = mcam[0];          mu[9] = mcam[1];          mu[10] = mcam[2];         mu[11] = 0.0f;
    mu[12] = g_3d_mat_em[0]; mu[13] = g_3d_mat_em[1]; mu[14] = g_3d_mat_em[2];   mu[15] = (float)g_3d_mat_unlit;
    wgpuQueueWriteBuffer(h->queue, g_3d_matub, 0, mu, 64u);
    if (clear_first) {
        // The light-target black clear (the nh3d_draw_mesh_slot shape verbatim).
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = g_3d_dview;
    dsa.depthLoadOp = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    // THE PASS CARRIES THE DEPTH ATTACHMENT (the probe's panic class: a
    // depth-stated pipeline without the matching attachment aborts at submit).
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe_tannrm);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_tnbgb, 0, NULL);
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(ni * 2));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_tvbuf, 0, (size_t)(nv * 48));
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

/// Arc C part 12: the GPU TANGENT-LANE draw entry (PUBLIC; sibling of
/// nh3d_draw_mesh - additive-only discipline, no existing signature grows).
/// `verts` is the stride-48 stream runtime/mesh3d.blood's mesh_flatten_tan
/// produces (12 floats per vertex: pos3 nrm3 uv2 tan4; the first 8 floats per
/// vertex are BYTE-IDENTICAL to mesh_flatten's stride-32 output).
/// ROUTING (the split-when-inert design): NRM consumption activates iff ALL
/// THREE hold - (a) the per-draw tangent gate passes (EVERY vertex's tan_w !=
/// 0; the element-wise scan mirrors the CPU arm's per-triangle gate at mesh
/// granularity - a partial frame renders geometric-normal verbatim via the
/// split path, the CPU arm's fallback semantics), (b) the PBR knob is ON (NRM
/// is a PBR-entry feature on BOTH lanes), and (c) an NRM slot texture is bound
/// (the view differs from the white-default sentinel). The ACTIVE path draws
/// through the tan-NRM variant (nh3d_draw_mesh_tan_nrm); EVERY other state
/// SPLITS the stream back to stride-32 and delegates to nh3d_draw_mesh_slot -
/// the standard knob chain handles the draw verbatim, so a tangent-bearing
/// mesh renders IDENTICALLY to its tangent-less twin whenever no NRM is
/// consumed (the plumbing-inertness contract). VALIDATION mirrors
/// nh3d_draw_mesh (NULL pointers / zero counts / capacity -> rc 1, frame
/// untouched). Returns 0 on success, 1 on refusal/failure. Single-threaded-
/// main assumption matches the lane.
int nh3d_draw_mesh_tan(const Nh3dHost *h, const float *verts, uint64_t nv,
                       const uint16_t *idx, uint64_t ni, const float *view_proj,
                       const float *light, float ambient, int clear_first) {
    if (verts == NULL || idx == NULL || view_proj == NULL || light == NULL) return 1;
    if (nv == 0 || ni == 0 || nv > MESH3D_MAX_VERTS || ni > MESH3D_MAX_IDX) return 1;
    if (!nh3d_ensure(h)) return 1;
    // Per-draw tangent gate: element-wise scan of the w lane (stride-48
    // offset 11) - NEVER a folded hash (the repo's comparison vocabulary).
    int all_tan = 1;
    for (uint64_t i = 0; i < nv; i++) {
        if (verts[i * 12u + 11u] == 0.0f) { all_tan = 0; }
    }
    int nrm_active = 0;
    if (all_tan && g_3d_mat_on && g_3d_slot_nrm_view != NULL &&
        g_3d_slot_nrm_view != g_3d_slot_white_view) {
        nrm_active = 1;
    }
    if (nrm_active) {
        return nh3d_draw_mesh_tan_nrm(h, verts, nv, idx, ni, view_proj, light, ambient, clear_first);
    }
    // Split-when-inert: stride-48 -> stride-32 (the first 8 floats per vertex,
    // a 32-byte memcpy each), then the STANDARD chain takes over.
    float split[MESH3D_MAX_VERTS * 8];
    for (uint64_t i = 0; i < nv; i++) {
        memcpy(split + i * 8u, verts + i * 12u, 32u);
    }
    return nh3d_draw_mesh_slot(h, split, nv, idx, ni, view_proj, light, ambient, clear_first, 0);
}

/// Arc C part 12: the NRM SCALE setter (module state; DEFAULT 1.0 = the glTF
/// spec default AND the byte-neutral value). SIBLING ENTRY (additive-only
/// discipline - the R112 emission / R134 unlit / R135 alpha / part-11 occ-
/// strength setter precedents: a NEW symbol rather than growing an existing
/// signature; no call site or ABI changes). DOMAIN (mirrors the sw3d lane's
/// contract EXACTLY): ANY FINITE value accepted - PASS-THROUGH with NO clamp
/// (the sw3d lane scales the X/Y decode components verbatim; out-of-domain
/// values extrapolate identically on both lanes). NON-FINITE values refuse
/// closed (isfinite catches NaN/inf - the house setter convention). FAIL-
/// CLOSED: NULL host/device/queue or non-finite scale -> rc 1 with NO state
/// mutation and NO GPU work. NO invalidation clear (consumption, not contents
/// - the R103/R104 rationale). Consumed by fs_mesh_pbr_tbn via MatU.pad2 (the
/// former pad slot @28 - NO size change); uploaded per draw from the mesh AND
/// skinning MatU upload sites (one source of truth). Returns 0 on success,
/// 1 on refusal. Single-threaded-main assumption matches the lane.
int nh3d_set_material_nrm_scale(const Nh3dHost *h, float scale) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (!isfinite(scale)) return 1;
    g_3d_mat_nrm_scale = scale;
    return 0;
}

// ---- Arc C part 14: GPU MULTI-UV lane (the import arc's top remaining item
// post-R139: "GPU multi-UV [host vertex-layout follow-up]") ------------------
// See render3d_common.h's ARC-C-PART-14 section for the full sign-off record.
// The design in one paragraph: runtime/mesh3d.blood gained mesh_flatten_uv1
// (the stride-60 stream: pos3 nrm3 uv2 tan4 uv1_2 + the uv1-presence flag =
// 15 floats per vertex; the first 12 floats per vertex are BYTE-IDENTICAL to
// mesh_flatten_tan's stride-48 output and the first 8 to mesh_flatten's
// stride-32 output - both existing flatters stay untouched, every pre-existing
// consumer keeps its stream byte-identically). The public draw entry
// nh3d_draw_mesh_uv1 accepts that stream and routes: when NO uv1 slot routing
// is requested it SPLITS the stream back to stride-48 (per-vertex memcpy of
// the first 48 bytes) and delegates to nh3d_draw_mesh_tan - whose own routing
// consumes NRM or splits further to stride-32 - so a uv1-bearing mesh renders
// IDENTICALLY to its uv1-less twin whenever no routing is requested (the
// plumbing-inertness contract, pinned by the demo GPU leg + host-depth
// section SU). uv1 consumption activates iff BOTH hold: (a) the per-draw uv1
// gate passes (EVERY vertex carries the presence flag 1.0 - the element-wise
// scan mirrors the CPU arm's per-triangle gate at mesh granularity; the
// importer's GLTF_E_TEXCOORD count gate keeps imported assets all-or-nothing,
// the R138 tangent-gate rationale verbatim), and (b) at least one routing
// flag is set AND the PBR knob is ON. A requested-but-failed activation
// REFUSES the draw (rc 1, frame untouched) rather than delegating: the
// standard chain samples the slot bindings through uv0, and a routed slot
// landing on uv0 is the silent-wrong class the R139 CPU arm refuses
// ("NEVER onto uv0" - the INERT outcome the standard stage cannot express).
// The ACTIVE path draws through the lazily created MULTI-UV pipeline variant
// (stride-60 vertex state + the uv1 interpolant + binding 15 UvcU +
// fs_mesh_pbr_uv1 - the fs_mesh_pbr kernel VERBATIM with the three slot
// sampling coordinates routed through select(i.uv, i.uv1, flag)). PRE-VERIFIED
// on macOS arm64 / wgpu-native v29 via the standalone real-Metal probe BEFORE
// wiring (the house abort trap): the stride-60 layout + six attributes + the
// vec2f uv1 @location(4) interpolant + the f32 flag @location(5) interpolant
// + the vec2f select() coordinate routing + the 16-entry bind-group layout
// (tan-NRM's 15 entries + binding 15) ALL validate and sample cleanly with
// exact red/blue half-split oracles; device limits documented by the probe:
// maxVertexBufferArrayStride 2048, maxVertexAttributes 16,
// maxInterStageShaderVariables 16, maxBindGroups 4 - stride 60 + 6 attributes
// + 5 inter-stage variables + 1 bind group sit far inside every limit.
// ERROR CLASSES ENCOUNTERED BY THE PROBE (documented for the next arc): (a) a
// vertex-attribute FORMAT mismatch against the shader input type (Float32x2
// feeding a vec3f input) is SILENTLY ACCEPTED at creation AND draw time on
// v29 - the structural layout-mirrors-flatten discipline + the witness pixels
// are the ONLY defense (recorded, not claimed capturable); (b) a shader input
// location the vertex state does NOT cover is REFUSED at creation via the
// uncaptured-error counter BUT RETURNS A NON-NULL HANDLE - using it panics at
// SUBMIT time (the R117 Phase-0 counter-gate discipline is load-bearing: every
// creation window below gates on nh3d_error_gen()); (c) an attribute offset at
// or beyond the stride is refused via the counter (non-NULL handle again);
// (d) an attribute count past maxVertexAttributes (16) is refused via the
// counter; (e) the errrow class RE-CONFIRMED the hard way: an unaligned
// bytesPerRow on a texture copy is a FATAL Path-B abort (the probe's own
// readback hit it; this section's uploads keep the structural 256-alignment).

// Arc C part 14: the MULTI-UV variant WGSL - the production kMesh3dPbrWgsl
// with FOUR additions: (1) the vertex stage gains the tangent attribute
// (@location(3) vec4f - DECLARED but NOT forwarded: the variant has no TBN;
// the lane exists so the vertex state mirrors the stride-60 stream exactly,
// the probe-verified shape), the uv1 attribute (@location(4) vec2f) and the
// presence-flag attribute (@location(5) f32 - DECLARED but NOT forwarded: the
// gate runs C-SIDE at mesh granularity, the R138 precedent); (2) the fragment
// stage gains the uv1 interpolant (@location(4) in VsOut); (3) binding 15
// carries the UvcU routing-flag uniform; (4) fs_mesh_pbr_uv1 routes the THREE
// slot sampling coordinates (MR/OCC/EMI) through select(i.uv, i.uv1, flag) -
// the R139 CPU arm's coordinate routing (sw3d.blood fb_draw_mesh_3d_sw_mat
// :1018-1035: "uv1 when the slot routes AND the triangle passes; uv0 verbatim
// otherwise") realized GPU-side. THE MESH GATE IS STRUCTURAL: the draw entry's
// routing rule guarantees every vertex carries the flag whenever this variant
// draws (a failed gate REFUSES the draw), so the in-shader coordinates are
// always real uv1 data for routed slots - the INERT outcome (gate failure ->
// factor passthrough / ao = 1 / geometric normal, NEVER uv0) lives in the
// routing rule, exactly like the tan entry's NRM-absent structural gate. The
// kernel body everywhere else is kMesh3dPbrWgsl VERBATIM (op order included -
// IEEE rounding commutes only with identical order). SEPARATE source string
// (the kMesh3dPcfWgsl/kMesh3dAlphaWgsl/kMesh3dTanNrmWgsl isolation precedent):
// the DEFAULT and PBR module strings are NEVER touched by this lane, so every
// pre-existing consumer is byte-identical by construction. UNLIT inertness:
// the unlit early return sits before the OCC/shadow terms (EMI rides above it
// - emission is not a light); the routing substitutions ride the SAME sample
// sites as the pre-part-14 stage.
static const char kMesh3dUv1Wgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f, @location(3) tan: vec4f, @location(4) uv1: vec2f, @location(5) uv1f: f32 };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f, @location(3) pos: vec3f, @location(4) uv1: vec2f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    // MatU: the SAME 64B layout as every other variant (sixteen plain f32
    // fields; the C-side upload order matches exactly). This stage IGNORES
    // pad2 (the NRM scale - no TBN here); the upload site mirrors the tan
    // path verbatim (one source of truth for the shared upload).
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    // Arc C part 14: the UvcU routing-flag uniform (binding 15) - sixteen
    // bytes, four plain f32 fields (the FogP no-padding-trap pattern; the
    // C-side upload order matches exactly). Each flag is 0.0 (uv0) or 1.0
    // (uv1); the pad slot keeps the struct 16B-aligned.
    // Arc C part 16: the FIFTH field base_uv1 (@16) joins the struct (16B ->
    // 20B; the P0 probe verified the shape + the 20-byte bind-group entry on
    // real Metal/v29). INDEPENDENT of the four slot flags: glTF's
    // baseColorTexture.texCoord is its OWN field. 0.0 = the base lane does
    // NOT sample the atlas (the pre-part-16 W3 behavior - byte-neutral
    // default); 1.0 = the base lane samples the atlas through uv1 (the gated
    // var-btex shape below). Arc C deepening part 22 (W3 closure): the FOURTH
    // field (@12 - the former pad slot, RENAMED base_tex0) joins as the
    // THIRD-STATE signal distinguishing "a base texture EXISTS but rides
    // texCoord-0" from "NO base texture at all": the gated var-btex shape below
    // gains an `else if (uvc.base_tex0 > 0.5)` arm sampling the atlas through
    // uv0 (matching the CPU arm's use_tex && !base_tex_uv1 path at sw3d.blood
    // :1119-1121 / :1499-1501), closing the W3 divergence where a uv1 variant
    // entered via a SLOT route while the BASE texture is texCoord-0 sampled
    // WHITE on GPU but at UV0 on CPU. The genuine no-base-texture case
    // (base_tex0 AND base_uv1 both 0) keeps the WHITE literal. DEFAULT 0 =
    // byte-neutral (the pre-part-22 behavior: base_uv1=0 stays WHITE).
    "struct UvcU { mr_uv1: f32, occ_uv1: f32, emi_uv1: f32, base_tex0: f32, base_uv1: f32 };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    // Bindings 1/2 (atlas/sampler) stay declared and bound for layout symmetry
    // with the PBR variant (fs_mesh_pbr_uv1 reads the material albedo from
    // MatU INSTEAD - deviation W3 parity; unused entries are legal WebGPU).
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    "@group(0) @binding(5) var<uniform> matu: MatU;\n"
    "@group(0) @binding(6) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(7) var mr_tex: texture_2d<f32>;\n"
    "@group(0) @binding(8) var occ_tex: texture_2d<f32>;\n"
    "@group(0) @binding(9) var emi_tex: texture_2d<f32>;\n"
    // Binding 10: the NRM slot texture - DECLARED but NOT sampled (this
    // variant has no TBN; the entry stays for layout symmetry with the tan-NRM
    // variant, the R134 binding-1/2-in-PBR precedent - unused entries are
    // legal WebGPU). NRM uv1 routing requires the composed tan+uv1 variant
    // (the part-14 setter refuses kind 1 - documented deferral).
    "@group(0) @binding(10) var nrm_tex: texture_2d<f32>;\n"
    "@group(0) @binding(11) var mr_samp: sampler;\n"
    "@group(0) @binding(12) var occ_samp: sampler;\n"
    "@group(0) @binding(13) var emi_samp: sampler;\n"
    "@group(0) @binding(14) var nrm_samp: sampler;\n"
    "@group(0) @binding(15) var<uniform> uvc: UvcU;\n"
    "@vertex fn vs_mesh_uv1(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    o.pos = i.pos;\n"
    "    o.uv1 = i.uv1;\n"
    "    return o;\n"
    "}\n"
    // fs_mesh_pbr_uv1: the fs_mesh_pbr body with the THREE slot sampling
    // coordinates routed through select(i.uv, i.uv1, flag) (the R139 CPU-arm
    // coordinate routing mirrored; the mesh gate is structural - see the
    // section header). Everything else is VERBATIM.
    "@fragment fn fs_mesh_pbr_uv1(i: VsOut) -> @location(0) vec4f {\n"
    "    let mrt = textureSample(mr_tex, mr_samp, select(i.uv, i.uv1, uvc.mr_uv1 > 0.5));\n"
    "    let m = clamp(matu.metallic * mrt.b, 0.0, 1.0);\n"
    "    let r = clamp(matu.roughness * mrt.g, 0.0, 1.0);\n"
    // Arc C part 16: the BASE-COLOR atlas consumption with uv1 routing (the
    // R140 CPU arm's sw3d.blood :1499-1501 semantics realized GPU-side). The
    // white-literal default IS the R140 CPU arm's gate-failure outcome
    // (white implicit texel x albedo factor = factors-only, INERT): at
    // base_uv1 = 0.0 the sample never runs and x * 1.0 is IEEE-exact (the
    // probe measured OLD-vs-NEW framediff=0 - codegen-stable neutrality). At
    // 1.0 the sample runs through uv1 - the draw entry's routing rule
    // guarantees the flag rides 1.0 ONLY when the per-draw mesh gate passed
    // (EVERY vertex carries the presence flag), so the in-shader coordinate is
    // always real uv1 data (the structural-gate precedent verbatim). The
    // branch is UNIFORM-dependent (uvc is a uniform buffer) - textureSample
    // inside it is legal (the cascade variant's guarded-sample precedent).
    "    var btex = vec4f(1.0, 1.0, 1.0, 1.0);\n"
    "    if (uvc.base_uv1 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv1);\n"
    "    } else if (uvc.base_tex0 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv);\n"
    "    }\n"
    "    let base = vec3f(matu.ar, matu.ag, matu.ab) * btex.rgb;\n"
    "    let emt = textureSample(emi_tex, emi_samp, select(i.uv, i.uv1, uvc.emi_uv1 > 0.5));\n"
    "    let emv = vec3f(matu.er, matu.eg, matu.eb) * emt.rgb;\n"
    "    if (matu.unlit > 0.5) {\n"
    "        return vec4f(base + emv, 1.0);\n"
    "    }\n"
    "    let vraw = vec3f(matu.camx, matu.camy, matu.camz) - i.pos;\n"
    "    let lraw = vp.light;\n"
    "    if (dot(i.nrm, i.nrm) <= 0.0 || dot(vraw, vraw) <= 0.0 || dot(lraw, lraw) <= 0.0) {\n"
    "        return vec4f(base + emv, 1.0);\n"
    "    }\n"
    "    let n = normalize(i.nrm);\n"
    "    let v = normalize(vraw);\n"
    "    let l = normalize(lraw);\n"
    "    let nol = dot(n, l);\n"
    "    let nov = dot(n, v);\n"
    "    if (nol <= 0.0 || nov <= 0.0) {\n"
    "        return vec4f(emv, 1.0);\n"
    "    }\n"
    "    let hraw = v + l;\n"
    "    if (dot(hraw, hraw) == 0.0) {\n"
    "        let d = base * ((1.0 - m) * nol);\n"
    "        return vec4f(d * vp.light + emv, 1.0);\n"
    "    }\n"
    "    let h = normalize(hraw);\n"
    "    let noh = dot(n, h);\n"
    "    let voh = dot(v, h);\n"
    "    let nohc = clamp(noh, 0.0, 1.0);\n"
    "    let vohc = clamp(voh, 0.0, 1.0);\n"
    "    let nolc = clamp(nol, 0.0, 1.0);\n"
    "    let novc = clamp(nov, 0.0, 1.0);\n"
    "    let a = r * r;\n"
    "    let a2 = a * a;\n"
    "    let den = nohc * nohc * (a2 - 1.0) + 1.0;\n"
    "    if (den <= 0.0) {\n"
    "        return vec4f(base + emv, 1.0);\n"
    "    }\n"
    "    let PI: f32 = 3.14159265;\n"
    "    let d_ggx = a2 / (PI * den * den);\n"
    "    let gl = (2.0 * nolc) / (nolc + sqrt(a2 + (1.0 - a2) * nolc * nolc));\n"
    "    let gv = (2.0 * novc) / (novc + sqrt(a2 + (1.0 - a2) * novc * novc));\n"
    "    let g = gl * gv;\n"
    "    let u = 1.0 - vohc;\n"
    "    let u5 = u * u * u * u * u;\n"
    "    let f0r = 0.04 * (1.0 - m) + base.r * m;\n"
    "    let f0g = 0.04 * (1.0 - m) + base.g * m;\n"
    "    let f0b = 0.04 * (1.0 - m) + base.b * m;\n"
    "    let fr = f0r + (1.0 - f0r) * u5;\n"
    "    let fg = f0g + (1.0 - f0g) * u5;\n"
    "    let fb = f0b + (1.0 - f0b) * u5;\n"
    "    let kd = (1.0 - m) * nolc;\n"
    "    let dr = base.r * kd * vp.light.x;\n"
    "    let dg = base.g * kd * vp.light.y;\n"
    "    let db = base.b * kd * vp.light.z;\n"
    "    let inv = 1.0 / (4.0 * nolc * novc);\n"
    "    let sr = d_ggx * g * fr * inv * vp.light.x;\n"
    "    let sg = d_ggx * g * fg * inv * vp.light.y;\n"
    "    let sb = d_ggx * g * fb * inv * vp.light.z;\n"
    "    let lit = vec3f(dr + sr, dg + sg, db + sb);\n"
    "    let oct = textureSample(occ_tex, occ_samp, select(i.uv, i.uv1, uvc.occ_uv1 > 0.5));\n"
    "    let ao = 1.0 + (oct.r - 1.0) * matu.occ_strength;\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, su, i.lsp.z - biasu.bias);\n"
    "    let c = (base * (ao * vp.ambient) + lit) * sh;\n"
    "    return vec4f(c + emv, 1.0);\n"
    "}\n";

// Arc C part 14: the stride-60 multi-UV vertex buffer (LAZY - created by
// nh3d_uv1_ensure on the first routing-active draw; consumers that never reach
// the active path pay zero memory, the round-103 variant-isolation precedent).
// Sized at the mesh-lane capacity (MESH3D_MAX_VERTS * 60 bytes). DEDICATED
// (the R103 cross-lane-reuse lesson: g_3d_vbuf stays stride-32 and g_3d_tvbuf
// stays stride-48, both untouched).
static WGPUBuffer g_3d_uvbuf = NULL;
// The UvcU routing-flag uniform (16B; LAZY with the variant - the flags are
// uploaded PER DRAW from the module state, so the buffer is pure contents and
// joins no rebuild recapture beyond the bind-group entries' static reference).
static WGPUBuffer g_3d_uvcub = NULL;
// The multi-UV pipeline variant state (lazy; the ready flag merges with the
// tentative def above - zero-initializer match, the skinning-lane pattern).
static WGPURenderPipeline g_3d_pipe_uv1 = NULL;
static WGPUBindGroupLayout g_3d_uv1_blay = NULL;

/// Arc C part 14: lazy one-time setup of the MULTI-UV pipeline variant - the
/// 16-entry bind-group layout (the tan-NRM variant's 15 entries PLUS binding
/// 15, the UvcU routing-flag uniform), the stride-60 vertex state (pos3@0
/// nrm3@12 uv2@24 tan4@32 uv1_2@48 flag@56 - the mesh_flatten_uv1 layout;
/// six attributes, probe-validated), the shader module from kMesh3dUv1Wgsl,
/// the render pipeline (vs_mesh_uv1 / fs_mesh_pbr_uv1), the stride-60 vertex
/// buffer, the UvcU uniform buffer, and the bind group (tan-NRM entries +
/// binding 15 = g_3d_uvcub). Mirrors nh3d_tannrm_ensure's shape; idempotent;
/// g_3d_uv1_ready is set LAST so a partial failure can never expose a
/// half-built state. Every creation gated on the engine-wide error counter
/// (the R117 Phase-0 contract: v29 may return NON-NULL handles even on failure
/// - any Path-A error inside a creation window fails THIS draw closed; the
/// part-14 probe's uncovered-location class proved the non-NULL-handle risk
/// real). PRECONDITION: nh3d_ensure(h) succeeded. Called ONLY from
/// nh3d_draw_mesh_uv1's routing-active branch.
static int nh3d_uv1_ensure(const Nh3dHost *h) {
    if (g_3d_uv1_ready) return 1;
    if (!nh3d_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_ubuf == NULL || g_3d_shview == NULL || g_3d_svsamp == NULL) return 0;
    if (!nh3d_biasub_ensure(h)) return 0;
    if (!nh3d_matub_ensure(h)) return 0;
    // Defense-in-depth (never NULL after nh3d_ensure + the part-11 setters).
    if (g_3d_slot_mr_view == NULL || g_3d_slot_occ_view == NULL || g_3d_slot_emi_view == NULL) return 0;
    if (g_3d_slot_nrm_view == NULL) return 0;
    int gen0 = nh3d_error_gen();
    // 16-entry layout: bindings 0-14 MIRROR nh3d_tannrm_ensure's entries
    // exactly (same types/visibility/order - the standing R107 shape), binding
    // 15 adds the UvcU uniform (the binding-5/6 entry shape verbatim).
    WGPUBindGroupLayoutEntry be[16];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[4] = (WGPUBindGroupLayoutEntry){ .binding = 4, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    be[5] = (WGPUBindGroupLayoutEntry){ .binding = 5, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[6] = (WGPUBindGroupLayoutEntry){ .binding = 6, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[7] = (WGPUBindGroupLayoutEntry){ .binding = 7, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[8] = (WGPUBindGroupLayoutEntry){ .binding = 8, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[9] = (WGPUBindGroupLayoutEntry){ .binding = 9, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[10] = (WGPUBindGroupLayoutEntry){ .binding = 10, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[11] = (WGPUBindGroupLayoutEntry){ .binding = 11, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[12] = (WGPUBindGroupLayoutEntry){ .binding = 12, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[13] = (WGPUBindGroupLayoutEntry){ .binding = 13, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[14] = (WGPUBindGroupLayoutEntry){ .binding = 14, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[15] = (WGPUBindGroupLayoutEntry){ .binding = 15, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 16;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    if (blay == NULL || nh3d_error_gen() != gen0) return 0;
    // Store the layout for the resize path's bind-group rebuild (g_3d_uvbg
    // captures g_3d_shview at binding 3 - site 15 of the resize audit).
    g_3d_uv1_blay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    if (play == NULL || nh3d_error_gen() != gen0) return 0;
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dUv1Wgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    // The WGSL parse class panics natively on invalid source (the house abort
    // trap); the probe pre-verified this module's shape on real Metal.
    if (mod == NULL || nh3d_error_gen() != gen0) return 0;
    // Stride-60 vertex state: SIX attributes (the mesh_flatten_uv1 layout -
    // the probe-validated shape; every declared location covered by the
    // vertex state, the probe's uncovered-location refusal class honored).
    WGPUVertexAttribute va[6];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0,  .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    va[3] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x4, .offset = 32, .shaderLocation = 3 };
    va[4] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 48, .shaderLocation = 4 };
    va[5] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32,   .offset = 56, .shaderLocation = 5 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 60; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 6; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh_uv1");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mesh_pbr_uv1");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-uv1");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: IDENTICAL to the PBR/tan variants (the same pass
    // shape with the SAME depth attachment - the probe's panic class: a
    // depth-stated pipeline REQUIRES the matching pass attachment; this
    // lane's pass carries it).
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    g_3d_pipe_uv1 = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pipe_uv1 == NULL || nh3d_error_gen() != gen1) return 0;
    // The stride-60 vertex buffer (DEDICATED - g_3d_vbuf/g_3d_tvbuf stay
    // untouched) + the UvcU uniform buffer. NOTE: the descriptor's usage is
    // RESET for the second buffer (the first run's SU section caught the
    // inherited Vertex|CopyDst usage failing the bind group's uniform-entry
    // validation - the counter-gate refused the draw exactly as designed).
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = (uint64_t)MESH3D_MAX_VERTS * 60u;
    bd.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
    g_3d_uvbuf = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_uvbuf == NULL || nh3d_error_gen() != gen1) return 0;
    // Arc C part 16: the UvcU uniform grows 16B -> 20B (the FIFTH field
    // base_uv1 @16 - the P0 probe verified the 20-byte shape + entry on real
    // Metal/v29; the bind-group entry's size below matches).
    bd.size = 20;
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_uvcub = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_uvcub == NULL || nh3d_error_gen() != gen1) return 0;
    // Bind group: the tan-NRM variant's entries verbatim + binding 15 (the
    // UvcU buffer - static object, per-draw contents).
    // Bindings 2/11/12/13/14 the EFFECTIVE samplers (live reads, the part-13
    // shape).
    WGPUBindGroupEntry ge[16];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = g_3d_shview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .textureView = g_3d_slot_mr_view };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .textureView = g_3d_slot_occ_view };
    ge[9] = (WGPUBindGroupEntry){ .binding = 9, .textureView = g_3d_slot_emi_view };
    ge[10] = (WGPUBindGroupEntry){ .binding = 10, .textureView = g_3d_slot_nrm_view };
    ge[11] = (WGPUBindGroupEntry){ .binding = 11, .sampler = nh3d_eff_slot_samp(h, 0) };
    ge[12] = (WGPUBindGroupEntry){ .binding = 12, .sampler = nh3d_eff_slot_samp(h, 2) };
    ge[13] = (WGPUBindGroupEntry){ .binding = 13, .sampler = nh3d_eff_slot_samp(h, 3) };
    ge[14] = (WGPUBindGroupEntry){ .binding = 14, .sampler = nh3d_eff_slot_samp(h, 1) };
    ge[15] = (WGPUBindGroupEntry){ .binding = 15, .buffer = g_3d_uvcub, .offset = 0, .size = 20 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 16;
    int gen2 = nh3d_error_gen();
    g_3d_uvbg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_uvbg == NULL || nh3d_error_gen() != gen2) return 0;
    g_3d_uv1_ready = 1;
    return 1;
}

/// Arc C part 14: rebuild the multi-UV variant's bind group against the NEW
/// shadow view (the resize path's step-2 shape; mirrors nh3d_rebind_tannrm
/// plus binding 15 = the STATIC UvcU buffer - the contents ride the per-draw
/// upload, so no recapture concern beyond the entry itself). Returns NULL on
/// any precondition failure (the caller's skip condition: a non-live lane
/// keeps its NULL group).
static WGPUBindGroup nh3d_rebind_uv1(const Nh3dHost *h, WGPUTextureView nview) {
    if (!g_3d_uv1_ready || g_3d_uv1_blay == NULL) return NULL;
    if (g_3d_ubuf == NULL || h->atlas_view == NULL || h->sampler == NULL) return NULL;
    if (nview == NULL || g_3d_svsamp == NULL || g_3d_matub == NULL || g_3d_biasub == NULL) return NULL;
    if (g_3d_slot_mr_view == NULL || g_3d_slot_occ_view == NULL || g_3d_slot_emi_view == NULL) return NULL;
    if (g_3d_slot_nrm_view == NULL) return NULL;
    if (g_3d_uvcub == NULL) return NULL;
    WGPUBindGroupEntry ge[16];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = nview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .textureView = g_3d_slot_mr_view };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .textureView = g_3d_slot_occ_view };
    ge[9] = (WGPUBindGroupEntry){ .binding = 9, .textureView = g_3d_slot_emi_view };
    ge[10] = (WGPUBindGroupEntry){ .binding = 10, .textureView = g_3d_slot_nrm_view };
    ge[11] = (WGPUBindGroupEntry){ .binding = 11, .sampler = nh3d_eff_slot_samp(h, 0) };
    ge[12] = (WGPUBindGroupEntry){ .binding = 12, .sampler = nh3d_eff_slot_samp(h, 2) };
    ge[13] = (WGPUBindGroupEntry){ .binding = 13, .sampler = nh3d_eff_slot_samp(h, 3) };
    ge[14] = (WGPUBindGroupEntry){ .binding = 14, .sampler = nh3d_eff_slot_samp(h, 1) };
    ge[15] = (WGPUBindGroupEntry){ .binding = 15, .buffer = g_3d_uvcub, .offset = 0, .size = 20 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_uv1_blay; bgd.entries = ge; bgd.entryCount = 16;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Arc C part 14: the ROUTING-ACTIVE draw path (INTERNAL - reached only from
/// nh3d_draw_mesh_uv1's active branch). Uploads the stride-60 stream into the
/// dedicated multi-UV vertex buffer + the UvcU flags into the routing uniform
/// and draws through the multi-UV variant: the VP/BiasU/MatU uploads mirror
/// nh3d_draw_mesh_tan_nrm's shapes EXACTLY (the MatU upload carries the camera
/// extraction; pad2 rides the NRM scale verbatim - this stage IGNORES it, the
/// one-source-of-truth upload order), the pass carries the depth attachment
/// (the probe's panic class), and the knob chain is REPLACED (documented knob
/// exclusion: MRT/USER/cascade/PCF/alpha/TBN are IGNORED while uv1 consumption
/// runs - the uv1 entry serves the PBR material family; composed variants are
/// additive future work, the W4 deferral class the tan entry established).
/// Slot 0 ONLY (the uv1 entry has no indexed-slot form - documented).
/// ARC C PART 16: the `base_on` parameter carries the per-draw base-uv1 UvcU
/// field value (computed once by nh3d_draw_mesh_uv1's routing rule: 1 when the
/// base_tex_uv1 module state is set AND the mesh gate passed; 0 otherwise -
/// the INERT-to-factors-only outcome at flag 0). Uploaded as the FIFTH field
/// (@16) of the 20-byte UvcU.
static int nh3d_draw_mesh_uv1_pbr(const Nh3dHost *h, const float *verts, uint64_t nv,
                                  const uint16_t *idx, uint64_t ni, const float *view_proj,
                                  const float *light, float ambient, int clear_first, int base_on) {
    if (!nh3d_uv1_ensure(h)) return 1;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvbuf, 0, verts, (size_t)(nv * 60));
    wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx, (size_t)(ni * 2));
    // VP uniform (the 144B lane layout - identical to nh3d_draw_mesh_tan_nrm).
    float ub[36];
    memcpy(ub, view_proj, 64u);
    float lvp[16];
    nh3d_shadow_viewproj_at(0, lvp);
    memcpy(ub + 16, lvp, 64u);
    ub[32] = light[0]; ub[33] = light[1]; ub[34] = light[2];
    ub[35] = ambient;
    wgpuQueueWriteBuffer(h->queue, g_3d_ubuf, 0, ub, 144u);
    // Camera extraction (the PBR family's documented precondition - a
    // rank-deficient / non-perspective vp fails THIS draw closed).
    float mcam[3] = { 0.0f, 0.0f, 0.0f };
    if (!nh3d_vp_cam(view_proj, mcam)) return 1;
    // BiasU (slot 0's bias - the uv1 entry is slot-0 only).
    float bu[2];
    bu[0] = g_3d_shl_bias[0];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    // MatU (the shared 64B upload - the SAME order as every other variant;
    // pad2 rides the NRM scale verbatim - ignored by this stage).
    float mu[16];
    mu[0] = g_3d_mat_alb[0]; mu[1] = g_3d_mat_alb[1]; mu[2] = g_3d_mat_alb[2]; mu[3] = g_3d_mat_alpha;
    mu[4] = g_3d_mat_m;      mu[5] = g_3d_mat_r;      mu[6] = g_3d_mat_occ_strength; mu[7] = g_3d_mat_nrm_scale;
    mu[8] = mcam[0];          mu[9] = mcam[1];          mu[10] = mcam[2];         mu[11] = 0.0f;
    mu[12] = g_3d_mat_em[0]; mu[13] = g_3d_mat_em[1]; mu[14] = g_3d_mat_em[2];   mu[15] = (float)g_3d_mat_unlit;
    wgpuQueueWriteBuffer(h->queue, g_3d_matub, 0, mu, 64u);
    // UvcU (the routing flags - module state, uploaded PER DRAW; the 0.0/1.0
    // encoding matches the WGSL's > 0.5 test exactly). Arc C part 16: the
    // struct grows to five fields / 20 bytes - the FIFTH field (@16) carries
    // the base-uv1 signal (INDEPENDENT of the four slot flags: glTF's
    // baseColorTexture.texCoord is its OWN field). Arc C deepening part 22 (W3
    // closure): the FOURTH field (@12 - the former pad slot, RENAMED base_tex0)
    // carries the texCoord-0 base-presence third state (this variant has no TBN
    // - the nrm flag rides the composed variant's dedicated buffer only); the
    // gated var-btex sample's else-if arm consumes it (uv0 landing when the base
    // texture exists at texCoord-0; WHITE when both base fields ride 0).
    float uvc[5];
    uvc[0] = (g_3d_slot_uv1_mr != 0) ? 1.0f : 0.0f;
    uvc[1] = (g_3d_slot_uv1_occ != 0) ? 1.0f : 0.0f;
    uvc[2] = (g_3d_slot_uv1_emi != 0) ? 1.0f : 0.0f;
    uvc[3] = (g_3d_base_tex0 != 0) ? 1.0f : 0.0f;
    uvc[4] = (base_on != 0) ? 1.0f : 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvcub, 0, uvc, 20u);
    if (clear_first) {
        // The light-target black clear (the nh3d_draw_mesh_tan_nrm shape verbatim).
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = g_3d_dview;
    dsa.depthLoadOp = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    // THE PASS CARRIES THE DEPTH ATTACHMENT (the probe's panic class: a
    // depth-stated pipeline without the matching attachment aborts at submit).
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe_uv1);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_uvbg, 0, NULL);
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(ni * 2));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_uvbuf, 0, (size_t)(nv * 60));
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

/// Arc C part 14: the GPU MULTI-UV-LANE draw entry (PUBLIC; sibling of
/// nh3d_draw_mesh_tan - additive-only discipline, no existing signature grows).
/// `verts` is the stride-60 stream runtime/mesh3d.blood's mesh_flatten_uv1
/// produces (15 floats per vertex: pos3 nrm3 uv2 tan4 uv1_2 + the presence
/// flag; the first 12 floats per vertex are BYTE-IDENTICAL to mesh_flatten_tan's
/// stride-48 output and the first 8 to mesh_flatten's stride-32 output).
/// ROUTING (the split-when-inert design, extended): when NO uv1 routing flag
/// is set, the stream SPLITS back to stride-48 (per-vertex memcpy of the first
/// 48 bytes) and delegates to nh3d_draw_mesh_tan - whose own routing consumes
/// NRM or splits further to stride-32 - so a uv1-bearing mesh renders
/// IDENTICALLY to its uv1-less twin whenever no routing is requested (the
/// plumbing-inertness contract). uv1 consumption activates iff BOTH hold:
/// (a) the per-draw uv1 gate passes (EVERY vertex carries the presence flag
/// 1.0 - the element-wise scan mirrors the CPU arm's per-triangle gate at mesh
/// granularity; the importer's GLTF_E_TEXCOORD count gate keeps imported assets
/// all-or-nothing, the R138 tangent-gate rationale verbatim), and (b) at least
/// one routing flag is set AND the PBR knob is ON. A requested-but-failed
/// activation REFUSES the draw (rc 1, frame untouched - NO GPU work submitted):
/// the standard chain samples the slot bindings through uv0, and a routed slot
/// landing on uv0 is the silent-wrong class the R139 CPU arm refuses ("NEVER
/// onto uv0"); the refusal is the fail-closed alternative to the INERT outcome
/// the standard stage cannot express (documented divergence: the CPU arm
/// renders the INERT result per-triangle; the GPU lane refuses the whole draw
/// - imported assets never reach the mixed case, the count gate).
/// ARC C PART 15 EXTENSION (composed tan+uv1): the routing rule now reads the
/// kind-1 NRM flag too, and TWO composed branches join - (a) kind-1 routing
/// requested -> the COMPOSED variant (fs_mesh_pbr_tbn_uv1: TBN + uv1 routing
/// in one kernel), with ANY missing NRM-consumption condition (tangent gate /
/// PBR knob / bound non-white NRM view) REFUSING the draw (the R140
/// requested-but-failed discipline); (b) NRM consumption active AND another
/// slot routes -> the COMPOSED variant carries both capabilities in one draw
/// (the nrm_uv1 flag rides 0 - the NRM samples uv0 verbatim). Streams WITHOUT
/// NRM consumption stay on the multi-UV variant (part-14 behavior verbatim).
/// ARC C PART 16 EXTENSION (baseColorTexture texCoord routing): the
/// base_tex_uv1 module state (nh3d_set_material_base_tex_uv1) joins the
/// routing request as an INDEPENDENT signal (the UvcU uniform's FIFTH field -
/// glTF's baseColorTexture.texCoord is its OWN field). The gate discipline
/// SPLITS BY REQUESTER: slot requests keep the R140/R141 requested-but-failed
/// REFUSAL verbatim; a base-only request with a FAILED mesh gate PROCEEDS
/// INERT (the UvcU base field rides 0.0 = no atlas sampling = the white
/// implicit texel x albedo factor - the R140 CPU arm's factors-only outcome,
/// pixel-identical to an explicit white texel, NEVER a uv0 landing); PBR OFF
/// refuses every requester. When active, the two stride-60 variants sample the
/// base-color atlas through uv1 (the gated var-btex shape - white-literal
/// default, probe-measured framediff=0 neutrality at flag 0). The binary-family
/// stages (stride-32, no uv1 data) keep their unconditional uv0 sampling -
/// documented remaining gap.
/// VALIDATION
/// mirrors nh3d_draw_mesh_tan (NULL pointers / zero counts / capacity -> rc 1,
/// frame untouched). Returns 0 on success, 1 on refusal/failure. Single-
/// threaded-main assumption matches the lane.
int nh3d_draw_mesh_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                       const uint16_t *idx, uint64_t ni, const float *view_proj,
                       const float *light, float ambient, int clear_first) {
    if (verts == NULL || idx == NULL || view_proj == NULL || light == NULL) return 1;
    if (nv == 0 || ni == 0 || nv > MESH3D_MAX_VERTS || ni > MESH3D_MAX_IDX) return 1;
    if (!nh3d_ensure(h)) return 1;
    // Per-draw uv1 gate: element-wise scan of the presence-flag lane (stride-60
    // offset 14) - NEVER a folded hash (the repo's comparison vocabulary; the
    // tan_w scan precedent).
    int all_uv1 = 1;
    for (uint64_t i = 0; i < nv; i++) {
        if (verts[i * 15u + 14u] != 1.0f) { all_uv1 = 0; }
    }
    int route_a = (g_3d_slot_uv1_mr != 0 || g_3d_slot_uv1_occ != 0);
    int route_b = (g_3d_slot_uv1_emi != 0 || g_3d_slot_uv1_nrm != 0);
    // Arc C part 16: the base_tex_uv1 module state joins the routing request
    // (INDEPENDENT of the slot flags - glTF's baseColorTexture.texCoord is its
    // OWN field; the signal rides the UvcU uniform's FIFTH field). The
    // gate/PBR discipline SPLITS BY REQUESTER: a SLOT request with a failed
    // gate still REFUSES the draw (the R140/R141 requested-but-failed
    // discipline verbatim - a routed slot landing on uv0 is the silent-wrong
    // class the R139 CPU arm refuses), while a BASE-ONLY request with a failed
    // gate PROCEEDS INERT (the R140 CPU arm's INERT-to-factors-only outcome:
    // the UvcU base field rides 0.0 = no atlas sampling = the white implicit
    // texel x albedo factor - pixel-identical to an explicit white texel, x *
    // 1.0 IEEE-exact; NEVER a uv0 landing). Arc C PART 17 LIFTS the old "PBR
    // OFF refuses EVERY requester" rule for BASE-ONLY requests: the binary uv1
    // variant (g_3d_pipe_binuv1) now carries them (the binary/Lambert fs_mesh
    // stage with the uv1 interpolant + the gated white-literal base sample).
    // SLOT requests with PBR OFF STILL refuse (the slot select() routing lives
    // in the PBR variants - the requested-but-failed discipline verbatim).
    int route_base = (g_3d_base_tex_uv1 != 0);
    int slot_route = route_a || route_b;
    int any_route = slot_route || route_base;
    if (any_route) {
        // Routing requested: the multi-UV / COMPOSED variants are the ONLY
        // stages that honor SLOT routing (the standard chain would sample routed
        // slots onto uv0 - the silent-wrong class). Gate failure REFUSES slot
        // requesters. Arc C part 17: PBR OFF carries a BASE-ONLY request through
        // the BINARY uv1 variant instead of refusing every requester.
        if (!g_3d_mat_on) {
            // Slot routing cannot be honored without PBR (the select() routing
            // lives in the PBR variants) -> refuse slot requesters (the R140
            // requested-but-failed discipline verbatim, even when a base signal
            // also rides - an un-honorable request refuses the whole draw).
            if (slot_route) return 1;
            // The per-draw base field value: 1 iff the mesh gate passed (EVERY
            // vertex carries the presence flag); 0 otherwise (the INERT-to-
            // factors-only outcome - the R142 semantics mirrored, NEVER a uv0
            // landing). The binary uv1 variant samples the base-color atlas
            // through uv1 when this rides 1 (the gated var-btex shape).
            int bin_base_on = all_uv1 ? 1 : 0;
            // Arc C part 18: the STAGE-KNOB COMPOSITIONS ride this base-only
            // branch with the MAIN chain's precedence (nh3d_draw_mesh_slot's
            // MRT > USER > cascade > PCF > alpha; PBR is OFF here). MRT ON ->
            // the MRT-uv1 composition (top precedence - the MRT stage replaces
            // the fragment stage AND adds the auxiliary attachment). USER knob
            // ON -> Arc C part 21 LIFTED the deferral: the USER+uv1
            // prelude-contract extension (the R144 feasibility matrix (e) -
            // the engine PROVIDES the uv1 interpolant + the UvcU flags for the
            // user shader to CONSUME per the documented contract; the DEDICATED
            // 14-entry layout preserves the user prelude's documented main
            // binding order - the binding-order hazard RESOLVED by construction,
            // the part-21 P0 probe's verdict). alpha < 1.0 with NO higher knob
            // -> the ALPHA-uv1 composition (the R135 transparency conventions
            // over the gated base sample). Else the binary uv1 variant (the
            // R143 default). EVERY pre-part-18 combination is byte-identical by
            // construction: the BV/BU witnesses run alpha 1.0 + MRT off, so
            // they keep taking the R143 fall-through. Arc C part 19 LIFTED the
            // PCF deferral: PCF ON (with no higher knob) -> the PCF-uv1
            // composition (the DEDICATED 8-entry layout - PCFP has no home in
            // the shared uv1 layout; the new resize capture site landed with
            // it). Arc C part 20 LIFTED the CASCADE deferral: cascade ON (with
            // no higher knob) -> the CASCADE-uv1 composition (the DEDICATED
            // 9-entry layout - TWO cascade depth views + CascU have no home in
            // the shared uv1 layout; the new resize capture site mirrors the
            // sites 11/12 cascade rebind shape).
            if (g_3d_mrt_on) {
                return nh3d_draw_mesh_mrt_uv1(h, verts, nv, idx, ni, view_proj, light, ambient, clear_first, bin_base_on);
            }
            if (g_3d_user_on) {
                // Arc C part 21: USER ON -> the USER+uv1 composition (the
                // prelude-contract extension: the extended prelude provides the
                // uv1 interpolant + UvcU@15 over the DEDICATED 14-entry layout
                // - the MAIN binding order preserved, the binding-order hazard
                // resolved; the user's fs_user CONSUMES i.uv1/uvc.base_uv1 per
                // the documented contract - the engine cannot inject the
                // gated-base semantics into user code, R144's finding (1)
                // realized as PROVIDE-not-inject). The draw fails closed
                // (rc 1) when the lane's lazy compile refuses (the same
                // requested-but-failed discipline as every other lane).
                return nh3d_draw_mesh_user_uv1(h, verts, nv, idx, ni, view_proj, light, ambient, clear_first, bin_base_on);
            }
            // Arc C part 20: cascade ON -> the CASCADE-uv1 composition (the
            // gated base sample + the per-fragment range selection + boundary
            // crossfade over slot 0's TWO cascade maps + the CascU/BiasU
            // uniforms over the DEDICATED 9-entry layout; the main chain's
            // precedence places cascade below MRT/USER and above PCF/alpha).
            if (g_3d_shl_casc_on[0]) {
                return nh3d_draw_mesh_casc_uv1(h, verts, nv, idx, ni, view_proj, light, ambient, clear_first, bin_base_on);
            }
            // Arc C part 19: PCF ON -> the PCF-uv1 composition (the gated base
            // sample + the tap loop + the PCFP/BiasU uniforms over the
            // DEDICATED 8-entry layout; the main chain's precedence places PCF
            // below MRT/USER/cascade and above alpha).
            if (g_3d_pcf_on) {
                return nh3d_draw_mesh_pcf_uv1(h, verts, nv, idx, ni, view_proj, light, ambient, clear_first, bin_base_on);
            }
            if (g_3d_mat_alpha < 1.0f) {
                return nh3d_draw_mesh_alpha_uv1(h, verts, nv, idx, ni, view_proj, light, ambient, clear_first, bin_base_on);
            }
            return nh3d_draw_mesh_binuv1(h, verts, nv, idx, ni, view_proj, light, ambient, clear_first, bin_base_on);
        }
        if (slot_route && !all_uv1) return 1;
        // The per-draw base field value (computed ONCE here - the inner draws
        // take it as a parameter): 1 iff the base state is set AND the mesh
        // gate passed; 0 otherwise (the INERT-to-factors-only outcome).
        int base_on = (route_base && all_uv1) ? 1 : 0;
        // Arc C part 15: the NRM-consumption-active determination (mirrors
        // nh3d_draw_mesh_tan's gate: the per-draw tangent scan at stride-60
        // offset 11 + the non-white NRM view). The composed variant activates
        // when BOTH capability families are live: (a) kind-1 routing requested
        // - the composed variant is the ONLY stage that honors it, and ANY
        // missing NRM-consumption condition REFUSES the draw (the R140
        // requested-but-failed discipline: a white-default NRM would decode to
        // a non-identity perturbation - the silent-wrong class); (b) NRM
        // consumption active AND another slot routes - the composed variant
        // carries TBN + routing in ONE draw (the nrm_uv1 flag rides 0 - the
        // NRM samples uv0 verbatim, its own texCoord's contract). Everything
        // else stays on the multi-UV variant (no TBN there - the tangent data
        // rides unused, the part-14 behavior verbatim for tan-less streams).
        int all_tan = 1;
        for (uint64_t i = 0; i < nv; i++) {
            if (verts[i * 15u + 11u] == 0.0f) { all_tan = 0; }
        }
        int nrm_bound = (g_3d_slot_nrm_view != NULL && g_3d_slot_nrm_view != g_3d_slot_white_view);
        if (g_3d_slot_uv1_nrm != 0) {
            if (!all_tan || !nrm_bound) return 1;
            return nh3d_draw_mesh_tbn_uv1(h, verts, nv, idx, ni, view_proj, light, ambient, clear_first, base_on);
        }
        if (all_tan && nrm_bound) {
            return nh3d_draw_mesh_tbn_uv1(h, verts, nv, idx, ni, view_proj, light, ambient, clear_first, base_on);
        }
        return nh3d_draw_mesh_uv1_pbr(h, verts, nv, idx, ni, view_proj, light, ambient, clear_first, base_on);
    }
    // Split-when-inert: stride-60 -> stride-48 (the first 12 floats per
    // vertex, a 48-byte memcpy each), then the TAN entry takes over (its own
    // routing consumes NRM or splits further to stride-32).
    float split[MESH3D_MAX_VERTS * 12];
    for (uint64_t i = 0; i < nv; i++) {
        memcpy(split + i * 12u, verts + i * 15u, 48u);
    }
    return nh3d_draw_mesh_tan(h, split, nv, idx, ni, view_proj, light, ambient, clear_first);
}

/// Arc C part 14: the per-slot-kind UV1 ROUTING setter (module state; the
/// glTF texCoord == 1 routing flag mirrored GPU-side). SIBLING ENTRY
/// (additive-only discipline - the R112/R134/R135/part-12 setter precedents:
/// a NEW symbol rather than growing an existing signature; no call site or ABI
/// changes). KINDS: 0 (MR) / 2 (OCC) / 3 (EMI) - the three slot kinds the
/// multi-UV variant's fs_mesh_pbr_uv1 routes through select() - PLUS kind 1
/// (NRM) since Arc C part 15: the LIFT of the part-14 refusal now that the
/// COMPOSED tan+uv1 variant exists (fs_mesh_pbr_tbn_uv1 routes the TBN block's
/// NRM sample coordinate through select() on the UvcU pad-slot flag). The
/// kind-1 flag is consumed ONLY by the composed variant: a draw that requests
/// it activates the composed path when the NRM-consumption conditions hold
/// (the uv1 entry's routing rule below); a draw WITHOUT uv1 data cannot honor
/// it and does not participate (the documented per-draw-routing boundary the
/// mr/occ/emi family already shares - the routing flags ride the uv1 entry).
/// `on` must be 0 or 1 (anything else refuses). NO bind-group rebuild (the
/// flags are per-draw UPLOAD CONTENTS of the UvcU uniform, not captured
/// handles - the setter's lifecycle is pure module state). FAIL-CLOSED: NULL
/// host/device/queue / bad kind / bad `on` -> rc 1 with NO state mutation.
/// Returns 0 on success, 1 on refusal. Single-threaded-main assumption matches
/// the lane.
int nh3d_set_slot_uv1(const Nh3dHost *h, int kind, int on) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (kind < 0 || kind > 3) return 1;
    if (on != 0 && on != 1) return 1;
    if (!nh3d_ensure(h)) return 1;
    if (kind == 0) { g_3d_slot_uv1_mr = on; }
    else if (kind == 1) { g_3d_slot_uv1_nrm = on; }   // part 15: LIFTED (composed variant)
    else if (kind == 2) { g_3d_slot_uv1_occ = on; }
    else { g_3d_slot_uv1_emi = on; }
    return 0;
}

/// Arc C part 16: the BASE-COLOR texCoord routing setter (module state; the
/// glTF baseColorTexture.texCoord == 1 mirror - the R140 CPU arm's
/// Sw3DMat.base_tex_uv1 semantics realized GPU-side). SIBLING ENTRY
/// (additive-only discipline - the R112/R134/part-12/part-14 setter precedents:
/// a NEW symbol rather than growing an existing signature; no call site or ABI
/// changes). INDEPENDENCE from the slot flags (documented): glTF's
/// baseColorTexture.texCoord is its OWN field - it may differ from
/// occlusionTexture.texCoord etc. - so this flag rides the UvcU uniform's
/// FIFTH field (@16, base_uv1; the struct grows 16B -> 20B) and NEVER reuses
/// any of the mr/occ/emi/nrm slot flags. CONSUMPTION: nh3d_draw_mesh_uv1's
/// routing rule reads the state - when set, a stride-60 draw activates iff the
/// PBR knob is ON, and the multi-UV (or COMPOSED, when NRM consumption is
/// active / kind-1 requested) variant samples the base-color atlas through uv1
/// WHEN the per-draw mesh gate passes (EVERY vertex carries the presence
/// flag); a base-only request with a FAILED gate PROCEEDS INERT (the R140 CPU
/// arm's factors-only outcome: the UvcU base field rides 0.0 = no atlas
/// sampling = the white implicit texel x albedo factor - pixel-identical to an
/// explicit white texel, x * 1.0 IEEE-exact; NEVER a uv0 landing), while a
/// SLOT request with a failed gate still REFUSES (the R140/R141
/// requested-but-failed discipline unchanged). The flag is consumed ONLY by
/// the two stride-60 variants (the ONLY stages carrying both a uv1
/// interpolant and the binding-15 UvcU); the binary-family stages (fs_mesh /
/// fs_mesh_alpha / fs_mesh_pcf / fs_mesh_cascade / fs_mrt / the skinning
/// lane) sample the atlas through uv0 unconditionally and are stride-32 lanes
/// with NO uv1 data - routing them would require vertex-layout surgery
/// (documented remaining gap, render3d_common.h's part-16 section). `on` must
/// be 0 or 1 (anything else refuses). NO bind-group rebuild (the flag is
/// per-draw UPLOAD CONTENTS of the UvcU uniform, not a captured handle - the
/// part-14 lifecycle verbatim); NO invalidation clear (consumption, not
/// contents - the R103/R104 rationale). DEFAULT 0 = byte-neutral (the
/// pre-part-16 W3 behavior: the uv1 variants read the albedo from MatU
/// factors only). FAIL-CLOSED: NULL host/device/queue / bad `on` -> rc 1 with
/// NO state mutation. Returns 0 on success, 1 on refusal. Single-threaded-main
/// assumption matches the lane.
int nh3d_set_material_base_tex_uv1(const Nh3dHost *h, int on) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (on != 0 && on != 1) return 1;
    if (!nh3d_ensure(h)) return 1;
    g_3d_base_tex_uv1 = on;
    return 0;
}

/// Arc C deepening part 22 (W3 closure): the GPU-lane BASE-TEXTURE-PRESENCE
/// setter for the texCoord-0 case - the THIRD-STATE signal distinguishing「a
/// base texture EXISTS but rides texCoord-0」from「NO base texture at all」.
/// SIBLING ENTRY (additive-only discipline - the part-14/16 setter precedents:
/// a NEW symbol rather than growing an existing signature; no call site or ABI
/// changes). CONSUMPTION: nh_draw_mesh_uv1_3d's routing rule uploads this state
/// into the UvcU uniform's FOURTH field (@12 - the pad slot RENAMED base_tex0
/// in the seven variants whose stage never reads it); the uv1 variants' gated
/// var-btex sample gains an `else if (uvc.base_tex0 > 0.5)` arm sampling the
/// atlas through uv0 - mirroring the R140 CPU arm's use_tex && !base_tex_uv1
/// path (sw3d.blood :1119-1121 / :1499-1501: bu/bv = if base_tex_uv1 { su1/sv1 }
/// else { su/sv }; condition use_tex && (!base_tex_uv1 || uv1_tri_ok)). The
/// genuine no-base-texture case (this flag AND base_uv1 both 0) keeps the WHITE
/// literal (the R140 gate-failure INERT outcome). This closes the W3 divergence
/// where a uv1 variant is entered via a SLOT route (occ/mr/emi/nrm tex_coord==1)
/// while the BASE texture is texCoord-0: GPU samples base at UV0 (matching CPU)
/// instead of WHITE. COHERENCE: the caller sets this flag and
/// nh3d_set_material_base_tex_uv1 CONSISTENTLY (a material's base texture is
/// EITHER texCoord-0 OR texCoord-1 OR absent); the WGSL precedence checks
/// base_uv1 FIRST, so an inconsistent both-set state degrades to the uv1
/// routing (documented, not refused - the setters stay independent like every
/// sibling). `on` must be 0 or 1 (anything else refuses). NO bind-group rebuild
/// (per-draw UPLOAD CONTENTS of the UvcU uniform - the part-14 lifecycle
/// verbatim); NO invalidation clear (consumption, not contents). DEFAULT 0 =
/// byte-neutral (the pre-part-22 behavior: base_uv1=0 stays WHITE). FAIL-CLOSED:
/// NULL host/device/queue / bad `on` -> rc 1 with NO state mutation. Returns 0
/// on success, 1 on refusal. Single-threaded-main assumption matches the lane.
int nh3d_set_material_base_tex0(const Nh3dHost *h, int on) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (on != 0 && on != 1) return 1;
    if (!nh3d_ensure(h)) return 1;
    g_3d_base_tex0 = on;
    return 0;
}

// ---- Arc C part 17: BINARY-FAMILY base-uv1 routing (the shader arc's TOP
// post-R142 item: "Binary-family base-uv1 routing ... top shader-arc item for
// full baseColor texCoord parity") -------------------------------------------
// See render3d_common.h's ARC-C-PART-17 section for the full sign-off record.
// The design in one paragraph: R142 routed baseColorTexture.texCoord == 1 to
// uv1 on the TWO stride-60 PBR variants (fs_mesh_pbr_uv1 / fs_mesh_pbr_tbn_uv1)
// - the only stages carrying BOTH a uv1 interpolant AND the binding-15 UvcU.
// The BINARY-family stages (fs_mesh default et al.) sample the base-color atlas
// at uv0 UNCONDITIONALLY and lack the uv1 vertex data entirely (stride-32).
// This part lands base-uv1 routing on the binary family's DEFAULT stage via a
// LAZY stride-60 binary pipeline variant (the R140/R141 lazy-variant pattern,
// NOT main-pipeline vertex-state surgery - the P0 probe's verdict: surgery
// would change the stride-32 vertex state for EVERY consumer and break the
// byte-identity mandate; the lazy variant leaves the main pipeline untouched).
// The variant SHARES the part-14 multi-UV variant's resources (the 16-entry
// bind-group layout g_3d_uv1_blay, the bind group g_3d_uvbg, the stride-60
// vertex buffer g_3d_uvbuf, the UvcU uniform g_3d_uvcub) - so it JOINS the
// resize rebuild via site 15 with ZERO new capture sites. Its fragment stage is
// the kMesh3dWgsl fs_mesh body VERBATIM (op order included - IEEE rounding
// commutes only with identical order) with ONE substitution: the base-color
// atlas sample becomes the R142 gated var-btex shape (white-literal INERT
// default; uniform-dependent branch). SEPARATE source string (the
// kMesh3dPcfWgsl/kMesh3dAlphaWgsl/kMesh3dUv1Wgsl isolation precedent): the
// DEFAULT module string is NEVER touched, so every opaque consumer is
// byte-identical by construction. SPLIT-WHEN-INERT is preserved STRUCTURALLY:
// the inert path (no routing requested) splits the stride-60 stream back down
// to the standard chain BEFORE the routing rule runs, so a uv1-bearing mesh
// renders identically to its uv1-less twin whenever no routing is requested.
// The P0 probe pre-verified this exact shape on real Metal / wgpu-native v29
// (the house abort-trap discipline): WGSL parse + the stride-60 six-attribute
// vertex state + the 16-binding layout + the depth-stated pipeline all validate,
// headroom re-confirmed (maxInterStageShaderVariables 16 >= the binary shape's
// 11 components; maxVertexAttributes 16 >= 6; maxBindGroups 4 >= 1;
// maxVertexBufferArrayStride 2048 >= 60).
static const char kMesh3dBinUv1Wgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f, @location(3) tan: vec4f, @location(4) uv1: vec2f, @location(5) uv1f: f32 };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f, @location(3) uv1: vec2f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    // MatU: the SAME 64B layout as every other variant (sixteen plain f32
    // fields; the C-side upload order matches exactly). This stage IGNORES
    // metallic/roughness/cam*/alpha/pad2 (the binary Lambert vocabulary); the
    // upload site mirrors the uv1 path verbatim (one source of truth).
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    // UvcU: the SAME 20B five-field layout as the part-14/16 variants. This
    // stage consumes ONLY the FIFTH field base_uv1 (@16) - the slot flags ride
    // unused (the binary variant has NO slot select() routing; slot requests
    // are refused upstream when PBR is OFF).
    "struct UvcU { mr_uv1: f32, occ_uv1: f32, emi_uv1: f32, base_tex0: f32, base_uv1: f32 };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    // Arc C part 17: the BINDING ORDER MIRRORS THE SHARED PART-14 UV1 BIND GROUP
    // (g_3d_uvbg) EXACTLY - MatU rides binding 5 and BiasU binding 6 (NOT the
    // main pipeline's 5=BiasU/6=MatU swap). The shared bind group fixes this
    // mapping; a mismatch would read the wrong uniform (the P0 probe + the BV
    // section's pixel witnesses are the defense). Bindings 7/10/11/14 (the MR/
    // NRM slot textures + samplers) stay DECLARED-UNUSED (the binary stage has
    // no metallic/roughness/TBN; the entries ride for layout symmetry across
    // the shared-layout variants - the R134 unused-entry precedent).
    "@group(0) @binding(5) var<uniform> matu: MatU;\n"
    "@group(0) @binding(6) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(7) var mr_tex: texture_2d<f32>;\n"
    "@group(0) @binding(8) var occ_tex: texture_2d<f32>;\n"
    "@group(0) @binding(9) var emi_tex: texture_2d<f32>;\n"
    "@group(0) @binding(10) var nrm_tex: texture_2d<f32>;\n"
    "@group(0) @binding(11) var mr_samp: sampler;\n"
    "@group(0) @binding(12) var occ_samp: sampler;\n"
    "@group(0) @binding(13) var emi_samp: sampler;\n"
    "@group(0) @binding(14) var nrm_samp: sampler;\n"
    "@group(0) @binding(15) var<uniform> uvc: UvcU;\n"
    // vs_mesh_binuv1: the stride-60 vertex stage. The tangent (@location(3)) and
    // the presence flag (@location(5)) are DECLARED but NOT forwarded (the
    // variant has no TBN; the gate runs C-SIDE at mesh granularity - the part-14
    // precedent verbatim, so the vertex state mirrors the stride-60 stream
    // exactly). uv1 rides @location(4) -> VsOut @location(3).
    "@vertex fn vs_mesh_binuv1(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    o.uv1 = i.uv1;\n"
    "    return o;\n"
    "}\n"
    // fs_mesh_binuv1: the kMesh3dWgsl fs_mesh body VERBATIM with ONE
    // substitution - the base-color atlas sample becomes the R142 gated
    // var-btex shape. The white-literal default IS the INERT outcome (the R140
    // CPU arm's gate-failure result: factors-only, x * 1.0 IEEE-exact, NEVER a
    // uv0 landing); the branch is UNIFORM-dependent (uvc is a uniform buffer) -
    // textureSample inside it is legal (the R142 cascade guarded-sample
    // precedent). The EMI/OCC samples STAY on uv0 (this arc routes ONLY
    // baseColorTexture.texCoord; the slot-coordinate routing is the PBR
    // variants' select() feature). Everything else is op-order-identical.
    "@fragment fn fs_mesh_binuv1(i: VsOut) -> @location(0) vec4f {\n"
    "    var btex = vec4f(1.0, 1.0, 1.0, 1.0);\n"
    "    if (uvc.base_uv1 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv1);\n"
    "    } else if (uvc.base_tex0 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv);\n"
    "    }\n"
    "    let alb = vec3f(matu.ar, matu.ag, matu.ab) * btex.rgb;\n"
    "    let emt = textureSample(emi_tex, emi_samp, i.uv);\n"
    "    let emv = vec3f(matu.er, matu.eg, matu.eb) * emt.rgb;\n"
    "    if (matu.unlit > 0.5) {\n"
    "        return vec4f(alb + emv, 1.0);\n"
    "    }\n"
    "    let oct = textureSample(occ_tex, occ_samp, i.uv);\n"
    "    let ao = 1.0 + (oct.r - 1.0) * matu.occ_strength;\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vp.light), 0.0);\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, su, i.lsp.z - biasu.bias);\n"
    "    let c = alb * (ao * vp.ambient + (1.0 - vp.ambient) * lam) * sh + emv;\n"
    "    return vec4f(c, 1.0);\n"
    "}\n";

/// Arc C part 17: lazy creation of the BINARY uv1 pipeline variant. SHARES the
/// part-14 multi-UV variant's resources by routing through nh3d_uv1_ensure (the
/// 16-entry layout g_3d_uv1_blay, the bind group g_3d_uvbg, the stride-60 vertex
/// buffer g_3d_uvbuf, the UvcU uniform g_3d_uvcub) - so the variant JOINS the
/// resize rebuild via site 15 with ZERO new capture sites, and this helper adds
/// NO new bind-group lifecycle. The side effect of routing through
/// nh3d_uv1_ensure is that the PBR uv1 pipeline (g_3d_pipe_uv1) is ALSO created
/// on the binary-only path - a one-time lazy waste accepted to keep the shared
/// resource creation single-sourced (the round-103 variant-isolation precedent
/// weighs the isolation against the duplication; the DRY choice wins here
/// because the resources are genuinely shared, not merely similar). Every
/// creation gated on the engine-wide error counter (the R117 Phase-0 contract:
/// v29 may return NON-NULL handles even on failure - any Path-A error inside a
/// creation window fails THIS draw closed; the failed handle is never used).
/// Idempotent; g_3d_binuv1_ready is set LAST so a partial failure can never
/// expose a half-built state. PRECONDITION: nh3d_ensure(h) succeeded (via the
/// nh3d_uv1_ensure route). Called ONLY from nh3d_draw_mesh_binuv1.
static int nh3d_binuv1_ensure(const Nh3dHost *h) {
    if (g_3d_binuv1_ready) return 1;
    // The shared resources (layout + bind group + stride-60 vbuf + UvcU buffer)
    // - nh3d_uv1_ensure creates-or-fails-closed and sets g_3d_uv1_ready (which
    // lands the site-15 resize rebuild for the shared bind group).
    if (!nh3d_uv1_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_uv1_blay == NULL || g_3d_uvbg == NULL) return 0;
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dBinUv1Wgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    // The WGSL parse class panics natively on invalid source (the house abort
    // trap); the P0 probe pre-verified this module's shape on real Metal/v29.
    if (mod == NULL || nh3d_error_gen() != gen0) return 0;
    // A pipeline layout over the SHARED bind-group layout (the part-14 variant's
    // own play is a local - not stored - so a fresh layout object wraps the same
    // layout; multiple pipeline layouts over one bind-group layout are legal).
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &g_3d_uv1_blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    if (play == NULL || nh3d_error_gen() != gen0) return 0;
    // Stride-60 vertex state: SIX attributes (the mesh_flatten_uv1 layout -
    // IDENTICAL to the part-14 uv1 variant's; the P0-probe-validated shape;
    // every declared location covered by the vertex state, the uncovered-
    // location refusal class honored).
    WGPUVertexAttribute va[6];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0,  .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    va[3] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x4, .offset = 32, .shaderLocation = 3 };
    va[4] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 48, .shaderLocation = 4 };
    va[5] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32,   .offset = 56, .shaderLocation = 5 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 60; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 6; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh_binuv1");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mesh_binuv1");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-binuv1");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: IDENTICAL to the part-14 uv1 variant (the same pass
    // shape with the SAME depth attachment - the probe's panic class: a
    // depth-stated pipeline REQUIRES the matching pass attachment; this lane's
    // pass carries it).
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    g_3d_pipe_binuv1 = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pipe_binuv1 == NULL || nh3d_error_gen() != gen1) return 0;
    g_3d_binuv1_ready = 1;
    return 1;
}

/// Arc C part 17: the BINARY uv1 draw helper (internal; reached ONLY from
/// nh3d_draw_mesh_uv1's routing rule when PBR is OFF and a BASE-ONLY request
/// rides). Mirrors nh3d_draw_mesh_uv1_pbr's shapes EXACTLY (the VP/BiasU/MatU
/// uploads, the clear_first light-target black clear, the depth-carrying pass)
/// with THREE deltas: (1) the pipeline is g_3d_pipe_binuv1 (the binary/Lambert
/// fragment stage); (2) NO camera extraction (nh3d_vp_cam is the PBR family's
/// precondition - the binary stage ignores cam*, so the MatU cam* fields ride
/// ZERO); (3) the UvcU slot flags ride 0 (the binary variant has NO slot
/// select() routing - slot requests are refused upstream; the FIFTH field
/// carries the base signal). `verts` is the stride-60 stream; `base_on` is the
/// per-draw base-uv1 field value (computed ONCE by the routing rule). Returns
/// 0 on success, 1 on refusal/failure. Single-threaded-main assumption matches
/// the lane.
static int nh3d_draw_mesh_binuv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                 const uint16_t *idx, uint64_t ni, const float *view_proj,
                                 const float *light, float ambient, int clear_first, int base_on) {
    if (!nh3d_binuv1_ensure(h)) return 1;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvbuf, 0, verts, (size_t)(nv * 60));
    wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx, (size_t)(ni * 2));
    // VP uniform (the 144B lane layout - identical to nh3d_draw_mesh_uv1_pbr).
    float ub[36];
    memcpy(ub, view_proj, 64u);
    float lvp[16];
    nh3d_shadow_viewproj_at(0, lvp);
    memcpy(ub + 16, lvp, 64u);
    ub[32] = light[0]; ub[33] = light[1]; ub[34] = light[2];
    ub[35] = ambient;
    wgpuQueueWriteBuffer(h->queue, g_3d_ubuf, 0, ub, 144u);
    // BiasU (slot 0's bias - the uv1 entry is slot-0 only).
    float bu[2];
    bu[0] = g_3d_shl_bias[0];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    // MatU (the shared 64B upload - the SAME order as every other variant; the
    // cam* fields ride ZERO - the binary stage ignores them, no vp_cam solve).
    float mu[16];
    mu[0] = g_3d_mat_alb[0]; mu[1] = g_3d_mat_alb[1]; mu[2] = g_3d_mat_alb[2]; mu[3] = g_3d_mat_alpha;
    mu[4] = g_3d_mat_m;      mu[5] = g_3d_mat_r;      mu[6] = g_3d_mat_occ_strength; mu[7] = g_3d_mat_nrm_scale;
    mu[8] = 0.0f;            mu[9] = 0.0f;            mu[10] = 0.0f;          mu[11] = 0.0f;
    mu[12] = g_3d_mat_em[0]; mu[13] = g_3d_mat_em[1]; mu[14] = g_3d_mat_em[2];   mu[15] = (float)g_3d_mat_unlit;
    wgpuQueueWriteBuffer(h->queue, g_3d_matub, 0, mu, 64u);
    // UvcU (the routing flags - uploaded PER DRAW; the 0.0/1.0 encoding matches
    // the WGSL's > 0.5 test exactly). The THREE slot flags (mr/occ/emi) ride 0
    // (the binary variant consumes ONLY the base fields; slot routing is refused
    // upstream when PBR is OFF); the FIFTH field (@16) carries the base-uv1
    // signal and the FOURTH field (@12 - the former pad slot RENAMED base_tex0,
    // Arc C deepening part 22 W3 closure) carries the texCoord-0 base-presence
    // third state consumed by the gated sample's else-if arm.
    float uvc[5];
    uvc[0] = 0.0f;
    uvc[1] = 0.0f;
    uvc[2] = 0.0f;
    uvc[3] = (g_3d_base_tex0 != 0) ? 1.0f : 0.0f;
    uvc[4] = (base_on != 0) ? 1.0f : 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvcub, 0, uvc, 20u);
    if (clear_first) {
        // The light-target black clear (the nh3d_draw_mesh_uv1_pbr shape verbatim).
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = g_3d_dview;
    dsa.depthLoadOp = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    // THE PASS CARRIES THE DEPTH ATTACHMENT (the probe's panic class: a
    // depth-stated pipeline without the matching attachment aborts at submit).
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe_binuv1);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_uvbg, 0, NULL);
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(ni * 2));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_uvbuf, 0, (size_t)(nv * 60));
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

// ---- Arc C part 18: remaining binary-stage uv1 compositions (ALPHA + MRT) --
// See render3d_common.h's ARC-C-PART-18 section for the full sign-off record
// (the P0 probe verdicts, the five-stage feasibility matrix, the staging
// decisions). The design in one paragraph: R143 brought base-uv1 routing to the
// binary family's DEFAULT stage via the lazy stride-60 variant g_3d_pipe_binuv1.
// This part extends the SAME lazy-variant pattern to two MORE binary-family
// stages - the TRANSPARENT stage (fs_mesh_alpha: blend state SrcAlpha /
// OneMinusSrcAlpha / Add + depth WRITE disabled, the R135 convention) and the
// MRT stage (fs_mrt: TWO color targets, the struct-return naga-v29 shape) -
// each as a SEPARATE WGSL source string carrying that stage's fragment body
// VERBATIM (op order included) with ONE substitution: the base-color atlas
// sample becomes the R142 gated var-btex shape (white-literal INERT default;
// uniform-dependent branch - the R143 semantics verbatim). Both variants SHARE
// the part-14 multi-UV variant's resources (the 16-entry layout g_3d_uv1_blay,
// the bind group g_3d_uvbg, the stride-60 vertex buffer g_3d_uvbuf, the UvcU
// uniform g_3d_uvcub) via nh3d_uv1_ensure - so each JOINS the resize rebuild
// via site 15 with ZERO new capture sites; the MRT-uv1 ensure ALSO routes
// through nh3d_mrt_ensure so the auxiliary target-1 texture lifecycle stays
// single-sourced (the binuv1 DRY-waste precedent: the stride-32 siblings are
// created alongside as a one-time lazy waste). The binding order MIRRORS THE
// SHARED PART-14 UV1 BIND GROUP EXACTLY (MatU @5, BiasU @6, UvcU @15 - the
// R143 mapping; the shared g_3d_uvbg fixes it). The routing rule in
// nh3d_draw_mesh_uv1's base-only branch (PBR OFF) gains the stage-knob
// compositions with the MAIN chain's precedence: MRT ON -> the MRT-uv1 variant
// (top precedence); USER/cascade/PCF knobs ON -> DEFERRED stages fall through
// to the binary uv1 variant VERBATIM (the R143 behavior - their compositions
// need dedicated bind-group layouts + new resize capture sites, documented in
// the header's matrix); alpha < 1.0 with no higher knob -> the ALPHA-uv1
// variant; else the binary uv1 variant (the R143 default). Every existing
// consumer is byte-identical by construction: the DEFAULT module strings are
// NEVER touched, the new pipelines are separate objects reached ONLY through
// the base-only routing branch (which no pre-part-18 witness combines with the
// MRT knob or alpha < 1.0 - the BV/BU sections run alpha 1.0 + MRT off).

// Alpha-uv1 WGSL: the kMesh3dBinUv1Wgsl declarations VERBATIM (stride-60
// VsIn/VsOut, the 16-binding table in the shared uv1 order) with the
// fs_mesh_alpha body substituted for fs_mesh_binuv1: the R135 coverage
// composition (ea = clamp(matu.alpha x btex.a, 0, 1) - the base texel's alpha
// rides the base coordinate routing, glTF's baseColorFactor.a x
// baseColorTexture(uv1).a) emitted on EVERY return path; the EMI/OCC samples
// STAY on uv0 (this arc routes ONLY baseColorTexture.texCoord). PRE-VERIFIED
// end-to-end on real Metal / vendored wgpu-native v29 by the part-18 P0 probe
// BEFORE wiring (the house abort-trap discipline): module parse + the
// stride-60 six-attribute vertex state + the 16-entry layout + the blend-state
// pipeline with depth-write OFF + the pixel oracles (discrimination: blended
// BLUE-via-uv1 over a known dst EXACT; inert: white-btex blend EXACT).
static const char kMesh3dAlphaUv1Wgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f, @location(3) tan: vec4f, @location(4) uv1: vec2f, @location(5) uv1f: f32 };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f, @location(3) uv1: vec2f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    // MatU: the SAME 64B layout as every other variant; fs_mesh_alpha_uv1
    // CONSUMES ar/ag/ab + alpha (the ea coverage) + er/eg/eb + unlit +
    // occ_strength (the lit path's ao term); metallic/roughness/cam*/pad* ride
    // unused (the binary Lambert vocabulary). The upload site mirrors the uv1
    // path verbatim (one source of truth).
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    // UvcU: the SAME 20B five-field layout as the part-14/16/17 variants. This
    // stage consumes ONLY the FIFTH field base_uv1 (@16) - the slot flags ride
    // unused (the binary variant has NO slot select() routing; slot requests
    // are refused upstream when PBR is OFF).
    "struct UvcU { mr_uv1: f32, occ_uv1: f32, emi_uv1: f32, base_tex0: f32, base_uv1: f32 };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    // Arc C part 18: the BINDING ORDER MIRRORS THE SHARED PART-14 UV1 BIND GROUP
    // (g_3d_uvbg) EXACTLY - MatU @5, BiasU @6 (NOT the main pipeline's
    // 5=BiasU/6=MatU swap). Bindings 7/10/11/14 (the MR/NRM slot textures +
    // samplers) stay DECLARED-UNUSED (layout symmetry - the R134 precedent).
    "@group(0) @binding(5) var<uniform> matu: MatU;\n"
    "@group(0) @binding(6) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(7) var mr_tex: texture_2d<f32>;\n"
    "@group(0) @binding(8) var occ_tex: texture_2d<f32>;\n"
    "@group(0) @binding(9) var emi_tex: texture_2d<f32>;\n"
    "@group(0) @binding(10) var nrm_tex: texture_2d<f32>;\n"
    "@group(0) @binding(11) var mr_samp: sampler;\n"
    "@group(0) @binding(12) var occ_samp: sampler;\n"
    "@group(0) @binding(13) var emi_samp: sampler;\n"
    "@group(0) @binding(14) var nrm_samp: sampler;\n"
    "@group(0) @binding(15) var<uniform> uvc: UvcU;\n"
    // vs_mesh_alpha_uv1: the stride-60 vertex stage - IDENTICAL to
    // vs_mesh_binuv1 (tangent/presence declared-not-forwarded; uv1 @4 ->
    // VsOut @3). A distinct entry name keeps the two modules' sources
    // self-describing; each module is standalone.
    "@vertex fn vs_mesh_alpha_uv1(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    o.uv1 = i.uv1;\n"
    "    return o;\n"
    "}\n"
    // fs_mesh_alpha_uv1: the kMesh3dAlphaWgsl fs_mesh_alpha body VERBATIM with
    // ONE substitution - the base-color atlas sample becomes the R142 gated
    // var-btex shape (the R143 semantics verbatim). The ea coverage composes
    // from btex.a (the gated texel's alpha - the base texture's alpha rides the
    // base coordinate routing); the white-literal default makes the INERT
    // outcome ea = clamp(matu.alpha x 1.0) = the factor alone (the R140 CPU
    // arm's factors-only parity). Everything else is op-order-identical.
    "@fragment fn fs_mesh_alpha_uv1(i: VsOut) -> @location(0) vec4f {\n"
    "    var btex = vec4f(1.0, 1.0, 1.0, 1.0);\n"
    "    if (uvc.base_uv1 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv1);\n"
    "    } else if (uvc.base_tex0 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv);\n"
    "    }\n"
    "    let alb = vec3f(matu.ar, matu.ag, matu.ab) * btex.rgb;\n"
    "    let emt = textureSample(emi_tex, emi_samp, i.uv);\n"
    "    let emv = vec3f(matu.er, matu.eg, matu.eb) * emt.rgb;\n"
    "    let ea = clamp(matu.alpha * btex.a, 0.0, 1.0);\n"
    "    if (matu.unlit > 0.5) {\n"
    "        return vec4f(alb + emv, ea);\n"
    "    }\n"
    "    let oct = textureSample(occ_tex, occ_samp, i.uv);\n"
    "    let ao = 1.0 + (oct.r - 1.0) * matu.occ_strength;\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vp.light), 0.0);\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, su, i.lsp.z - biasu.bias);\n"
    "    let c = alb * (ao * vp.ambient + (1.0 - vp.ambient) * lam) * sh + emv;\n"
    "    return vec4f(c, ea);\n"
    "}\n";

// MRT-uv1 WGSL: the SAME stride-60 declarations + 16-binding table as
// kMesh3dAlphaUv1Wgsl (MatU DECLARED-UNUSED here - the fs_mrt body reads no
// material fields) with the kMrtFsWgsl fragment body substituted: the struct-
// return FragOut shape (the naga-v29-verified MRT form) with target 0's albedo
// sample becoming the gated var-btex shape. PRE-VERIFIED end-to-end on real
// Metal / vendored wgpu-native v29 by the part-18 P0 probe: module parse + the
// stride-60 vertex state + the TWO-target pipeline + the two-attachment pass +
// the pixel oracles (c0 = BLUE-via-uv1 EXACT at ambient 1.0 over an all-lit
// shadow map; c1 normal-debug INVARIANT across the base flag; inert white c0).
static const char kMesh3dMrtUv1Wgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f, @location(3) tan: vec4f, @location(4) uv1: vec2f, @location(5) uv1f: f32 };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f, @location(3) uv1: vec2f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "struct UvcU { mr_uv1: f32, occ_uv1: f32, emi_uv1: f32, base_tex0: f32, base_uv1: f32 };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    "@group(0) @binding(5) var<uniform> matu: MatU;\n"
    "@group(0) @binding(6) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(7) var mr_tex: texture_2d<f32>;\n"
    "@group(0) @binding(8) var occ_tex: texture_2d<f32>;\n"
    "@group(0) @binding(9) var emi_tex: texture_2d<f32>;\n"
    "@group(0) @binding(10) var nrm_tex: texture_2d<f32>;\n"
    "@group(0) @binding(11) var mr_samp: sampler;\n"
    "@group(0) @binding(12) var occ_samp: sampler;\n"
    "@group(0) @binding(13) var emi_samp: sampler;\n"
    "@group(0) @binding(14) var nrm_samp: sampler;\n"
    "@group(0) @binding(15) var<uniform> uvc: UvcU;\n"
    "struct FragOut { @location(0) c0: vec4f, @location(1) c1: vec4f };\n"
    "@vertex fn vs_mesh_mrt_uv1(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    o.uv1 = i.uv1;\n"
    "    return o;\n"
    "}\n"
    // fs_mrt_uv1: the kMrtFsWgsl fs_mrt body VERBATIM with ONE substitution -
    // target 0's albedo sample becomes the R142 gated var-btex shape. Target 1
    // (the normal-debug auxiliary view) is UNTOUCHED by the routing (the aux-
    // invariance witness pins it). At ambient 1.0 over an all-lit shadow map
    // target 0 reduces to btex IEEE-exactly (x * 1.0 commutes only with the
    // identical op order - kept verbatim).
    "@fragment fn fs_mrt_uv1(i: VsOut) -> FragOut {\n"
    "    var o: FragOut;\n"
    "    var btex = vec4f(1.0, 1.0, 1.0, 1.0);\n"
    "    if (uvc.base_uv1 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv1);\n"
    "    } else if (uvc.base_tex0 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv);\n"
    "    }\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vp.light), 0.0);\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, su, i.lsp.z - biasu.bias);\n"
    "    let c = btex.rgb * (vp.ambient + (1.0 - vp.ambient) * lam) * sh;\n"
    "    o.c0 = vec4f(c, 1.0);\n"
    "    o.c1 = vec4f(i.nrm, 1.0);\n"
    "    return o;\n"
    "}\n";

/// Arc C part 18: lazy creation of the ALPHA-uv1 pipeline variant. SHARES the
/// part-14 multi-UV variant's resources by routing through nh3d_uv1_ensure (the
/// R143 DRY precedent) - so the variant JOINS the resize rebuild via site 15
/// with ZERO new capture sites. The pipeline carries the R135 TRANSPARENCY
/// conventions VERBATIM (blend SrcAlpha / OneMinusSrcAlpha / Add on BOTH the
/// color and alpha components + depth WRITE DISABLED with the Less test
/// RETAINED) over the stride-60 six-attribute vertex state. Every creation
/// gated on the engine-wide error counter (the R117 Phase-0 contract).
/// Idempotent; g_3d_alpha_uv1_ready set LAST. Called ONLY from
/// nh3d_draw_mesh_alpha_uv1.
static int nh3d_alpha_uv1_ensure(const Nh3dHost *h) {
    if (g_3d_alpha_uv1_ready) return 1;
    if (!nh3d_uv1_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_uv1_blay == NULL || g_3d_uvbg == NULL) return 0;
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dAlphaUv1Wgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-pipeline-alpha-uv1");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    // The WGSL parse class panics natively on invalid source (the house abort
    // trap); the P0 probe pre-verified this module's shape on real Metal/v29.
    if (mod == NULL || nh3d_error_gen() != gen0) return 0;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &g_3d_uv1_blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    if (play == NULL || nh3d_error_gen() != gen0) return 0;
    WGPUVertexAttribute va[6];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0,  .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    va[3] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x4, .offset = 32, .shaderLocation = 3 };
    va[4] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 48, .shaderLocation = 4 };
    va[5] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32,   .offset = 56, .shaderLocation = 5 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 60; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 6; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh_alpha_uv1");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    // THE BLEND STATE (the R135 transparency conventions verbatim): STRAIGHT-
    // alpha src-over - src scales by the fragment's output alpha (the coverage
    // ea), dst by one-minus-it; the fragment emits straight (non-premultiplied)
    // color, so SrcAlpha (NOT One) is the correct src factor.
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUBlendComponent bc = WGPU_BLEND_COMPONENT_INIT;
    bc.srcFactor = WGPUBlendFactor_SrcAlpha;
    bc.dstFactor = WGPUBlendFactor_OneMinusSrcAlpha;
    bc.operation = WGPUBlendOperation_Add;
    WGPUBlendState bs = WGPU_BLEND_STATE_INIT;
    bs.color = bc;
    bs.alpha = bc;
    cts.blend = &bs;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mesh_alpha_uv1");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-alpha-uv1");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: the R135 TRANSPARENCY convention - depth WRITE
    // DISABLED, the Less test RETAINED (transparent-does-not-write-depth; the
    // sw3d lane's convention the R135 variant carries).
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_False;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    g_3d_pipe_alpha_uv1 = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pipe_alpha_uv1 == NULL || nh3d_error_gen() != gen1) return 0;
    g_3d_alpha_uv1_ready = 1;
    return 1;
}

/// Arc C part 18: lazy creation of the MRT-uv1 pipeline variant. Routes
/// through nh3d_mrt_ensure FIRST (the auxiliary target-1 texture lifecycle
/// stays single-sourced; the stride-32 MRT pipeline is created alongside as the
/// accepted one-time lazy waste - the binuv1 DRY precedent) and through
/// nh3d_uv1_ensure for the shared stride-60 resources (site 15, zero new capture
/// sites). The pipeline carries TWO color targets (both BGRA8Unorm, NO blend -
/// store-only like every existing variant) over the stride-60 vertex state with
/// the STANDARD depth convention (write ENABLED - the MRT stage is opaque like
/// the binary stage). Every creation gated on the engine-wide error counter.
/// Idempotent; g_3d_mrt_uv1_ready set LAST. Called ONLY from
/// nh3d_draw_mesh_mrt_uv1.
static int nh3d_mrt_uv1_ensure(const Nh3dHost *h) {
    if (g_3d_mrt_uv1_ready) return 1;
    if (!nh3d_mrt_ensure(h)) return 0;
    if (g_3d_mrt_view == NULL) return 0;
    if (!nh3d_uv1_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_uv1_blay == NULL || g_3d_uvbg == NULL) return 0;
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dMrtUv1Wgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-pipeline-mrt-uv1");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) return 0;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &g_3d_uv1_blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    if (play == NULL || nh3d_error_gen() != gen0) return 0;
    WGPUVertexAttribute va[6];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0,  .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    va[3] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x4, .offset = 32, .shaderLocation = 3 };
    va[4] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 48, .shaderLocation = 4 };
    va[5] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32,   .offset = 56, .shaderLocation = 5 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 60; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 6; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh_mrt_uv1");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    // TWO color targets (the MRT lane's shape verbatim): scene (target 0) +
    // the auxiliary normal-debug view (target 1); both BGRA8Unorm, NO blend
    // state (store-only - the Phase-0 probe verified per-attachment blend
    // independently).
    WGPUColorTargetState cts[2];
    cts[0] = WGPU_COLOR_TARGET_STATE_INIT;
    cts[0].format = WGPUTextureFormat_BGRA8Unorm;
    cts[1] = WGPU_COLOR_TARGET_STATE_INIT;
    cts[1].format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mrt_uv1");
    fstate.targetCount = 2; fstate.targets = cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-mrt-uv1");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: the STANDARD convention (write ENABLED - the MRT
    // stage is opaque like the binary stage; the stride-32 MRT variant's shape
    // verbatim).
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    g_3d_pipe_mrt_uv1 = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pipe_mrt_uv1 == NULL || nh3d_error_gen() != gen1) return 0;
    g_3d_mrt_uv1_ready = 1;
    return 1;
}

/// Arc C part 18: the ALPHA-uv1 draw helper (internal; reached ONLY from
/// nh3d_draw_mesh_uv1's base-only routing branch when the alpha selection rule
/// fires). Mirrors nh3d_draw_mesh_binuv1's shapes EXACTLY (the VP/BiasU/MatU/
/// UvcU uploads, the clear_first light-target black clear, the depth-carrying
/// single-target pass) with ONE delta: the pipeline is g_3d_pipe_alpha_uv1
/// (the transparent fragment stage + blend state + depth-write OFF). `verts`
/// is the stride-60 stream; `base_on` is the per-draw base-uv1 field value
/// (computed ONCE by the routing rule). Returns 0 on success, 1 on
/// refusal/failure. Single-threaded-main assumption matches the lane.
static int nh3d_draw_mesh_alpha_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                    const uint16_t *idx, uint64_t ni, const float *view_proj,
                                    const float *light, float ambient, int clear_first, int base_on) {
    if (!nh3d_alpha_uv1_ensure(h)) return 1;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvbuf, 0, verts, (size_t)(nv * 60));
    wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx, (size_t)(ni * 2));
    // VP uniform (the 144B lane layout - identical to nh3d_draw_mesh_binuv1).
    float ub[36];
    memcpy(ub, view_proj, 64u);
    float lvp[16];
    nh3d_shadow_viewproj_at(0, lvp);
    memcpy(ub + 16, lvp, 64u);
    ub[32] = light[0]; ub[33] = light[1]; ub[34] = light[2];
    ub[35] = ambient;
    wgpuQueueWriteBuffer(h->queue, g_3d_ubuf, 0, ub, 144u);
    // BiasU (slot 0's bias - the uv1 entry is slot-0 only).
    float bu[2];
    bu[0] = g_3d_shl_bias[0];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    // MatU (the shared 64B upload - the SAME order as every other variant; the
    // cam* fields ride ZERO - the binary stage ignores them, no vp_cam solve).
    float mu[16];
    mu[0] = g_3d_mat_alb[0]; mu[1] = g_3d_mat_alb[1]; mu[2] = g_3d_mat_alb[2]; mu[3] = g_3d_mat_alpha;
    mu[4] = g_3d_mat_m;      mu[5] = g_3d_mat_r;      mu[6] = g_3d_mat_occ_strength; mu[7] = g_3d_mat_nrm_scale;
    mu[8] = 0.0f;            mu[9] = 0.0f;            mu[10] = 0.0f;          mu[11] = 0.0f;
    mu[12] = g_3d_mat_em[0]; mu[13] = g_3d_mat_em[1]; mu[14] = g_3d_mat_em[2];   mu[15] = (float)g_3d_mat_unlit;
    wgpuQueueWriteBuffer(h->queue, g_3d_matub, 0, mu, 64u);
    // UvcU (the routing flags - uploaded PER DRAW; the THREE slot flags
    // (mr/occ/emi) ride 0 - slot routing is refused upstream when PBR is OFF;
    // the FIFTH field (@16) carries the base-uv1 signal and the FOURTH field
    // (@12 - the former pad slot RENAMED base_tex0, Arc C deepening part 22 W3
    // closure) carries the texCoord-0 base-presence third state consumed by the
    // gated sample's else-if arm).
    float uvc[5];
    uvc[0] = 0.0f;
    uvc[1] = 0.0f;
    uvc[2] = 0.0f;
    uvc[3] = (g_3d_base_tex0 != 0) ? 1.0f : 0.0f;
    uvc[4] = (base_on != 0) ? 1.0f : 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvcub, 0, uvc, 20u);
    if (clear_first) {
        // The light-target black clear (the nh3d_draw_mesh_binuv1 shape verbatim).
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = g_3d_dview;
    dsa.depthLoadOp = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    // THE PASS CARRIES THE DEPTH ATTACHMENT (the probe's panic class: a
    // depth-stated pipeline without the matching attachment aborts at submit).
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe_alpha_uv1);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_uvbg, 0, NULL);
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(ni * 2));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_uvbuf, 0, (size_t)(nv * 60));
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

/// Arc C part 18: the MRT-uv1 draw helper (internal; reached ONLY from
/// nh3d_draw_mesh_uv1's base-only routing branch when the MRT knob is ON).
/// Mirrors nh3d_draw_mesh_binuv1's shapes EXACTLY (the VP/BiasU/MatU/UvcU
/// uploads, the clear_first light-target black clear) with TWO deltas:
/// (1) the pipeline is g_3d_pipe_mrt_uv1 (the two-target fragment stage);
/// (2) the pass carries the SECOND color attachment (g_3d_mrt_view - the
/// auxiliary normal-debug target; clears to black opaque on clear_first, loads
/// otherwise - the nh3d_draw_mesh_slot MRT branch's convention verbatim).
/// `verts` is the stride-60 stream; `base_on` is the per-draw base-uv1 field
/// value. Returns 0 on success, 1 on refusal/failure. Single-threaded-main
/// assumption matches the lane.
static int nh3d_draw_mesh_mrt_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                  const uint16_t *idx, uint64_t ni, const float *view_proj,
                                  const float *light, float ambient, int clear_first, int base_on) {
    if (!nh3d_mrt_uv1_ensure(h)) return 1;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvbuf, 0, verts, (size_t)(nv * 60));
    wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx, (size_t)(ni * 2));
    // VP uniform (the 144B lane layout - identical to nh3d_draw_mesh_binuv1).
    float ub[36];
    memcpy(ub, view_proj, 64u);
    float lvp[16];
    nh3d_shadow_viewproj_at(0, lvp);
    memcpy(ub + 16, lvp, 64u);
    ub[32] = light[0]; ub[33] = light[1]; ub[34] = light[2];
    ub[35] = ambient;
    wgpuQueueWriteBuffer(h->queue, g_3d_ubuf, 0, ub, 144u);
    // BiasU (slot 0's bias - the uv1 entry is slot-0 only).
    float bu[2];
    bu[0] = g_3d_shl_bias[0];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    // MatU (the shared 64B upload - the fs_mrt_uv1 stage reads NO material
    // fields; the upload mirrors the uv1 path verbatim - one source of truth).
    float mu[16];
    mu[0] = g_3d_mat_alb[0]; mu[1] = g_3d_mat_alb[1]; mu[2] = g_3d_mat_alb[2]; mu[3] = g_3d_mat_alpha;
    mu[4] = g_3d_mat_m;      mu[5] = g_3d_mat_r;      mu[6] = g_3d_mat_occ_strength; mu[7] = g_3d_mat_nrm_scale;
    mu[8] = 0.0f;            mu[9] = 0.0f;            mu[10] = 0.0f;          mu[11] = 0.0f;
    mu[12] = g_3d_mat_em[0]; mu[13] = g_3d_mat_em[1]; mu[14] = g_3d_mat_em[2];   mu[15] = (float)g_3d_mat_unlit;
    wgpuQueueWriteBuffer(h->queue, g_3d_matub, 0, mu, 64u);
    // UvcU (the routing flags - uploaded PER DRAW; the FIFTH field (@16)
    // carries the base-uv1 signal and the FOURTH field (@12 - the former pad
    // slot RENAMED base_tex0, Arc C deepening part 22 W3 closure) carries the
    // texCoord-0 base-presence third state consumed by the gated sample's
    // else-if arm).
    float uvc[5];
    uvc[0] = 0.0f;
    uvc[1] = 0.0f;
    uvc[2] = 0.0f;
    uvc[3] = (g_3d_base_tex0 != 0) ? 1.0f : 0.0f;
    uvc[4] = (base_on != 0) ? 1.0f : 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvcub, 0, uvc, 20u);
    if (clear_first) {
        // The light-target black clear (the nh3d_draw_mesh_binuv1 shape verbatim).
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    // THE SECOND COLOR ATTACHMENT (the MRT lane's convention verbatim): the
    // auxiliary normal-debug target; clears to black opaque on clear_first,
    // loads otherwise.
    WGPURenderPassColorAttachment cad1 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad1.view = g_3d_mrt_view;
    cad1.loadOp = lop;
    cad1.storeOp = WGPUStoreOp_Store;
    cad1.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
    WGPURenderPassColorAttachment cams[2] = { cad, cad1 };
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = g_3d_dview;
    dsa.depthLoadOp = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 2;
    rpd.colorAttachments = cams;
    // THE PASS CARRIES THE DEPTH ATTACHMENT (the probe's panic class: a
    // depth-stated pipeline without the matching attachment aborts at submit).
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe_mrt_uv1);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_uvbg, 0, NULL);
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(ni * 2));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_uvbuf, 0, (size_t)(nv * 60));
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

// ---- Arc C part 19: PCF+uv1 composition (the shader arc's TIER-1 item
// post-R144: "PCF+uv1 composition - probe-verified mechanically feasible;
// blocked by dedicated layout + new resize capture sites") -------------------
// See render3d_common.h's ARC-C-PART-19 section for the full sign-off record.
// The design in one paragraph: R144 landed the ALPHA+uv1 and MRT+uv1
// compositions (zero-new-capture-site via the shared 16-entry uv1 layout) but
// DEFERRED PCF+uv1 as labor-blocked: the PCFP uniform has NO home in the
// shared layout (binding 15 is the last entry; g_3d_uvbg fixes it), and the
// dedicated-shape alternative the R144 probe verified end-to-end needs a NEW
// resize capture site across the three rebuild paths. THIS part lands that
// dedicated shape: the variant carries the kMesh3dPcfWgsl fragment body
// VERBATIM (op order included) with ONE substitution - the base-color atlas
// sample becomes the R142 gated var-btex shape (white-literal INERT default;
// uniform-dependent branch) - over a DEDICATED 8-entry bind-group layout (the
// PCF variant's 7 bindings + UvcU@7), its OWN bind group + 8-byte PCFP
// uniform buffer, and the stride-60 vertex state sharing the part-14 uv1
// resources via nh3d_uv1_ensure (the binuv1 DRY precedent). SEPARATE source
// string (the kMesh3dPcfWgsl/kMesh3dBinUv1Wgsl isolation precedent): the PCF
// DEFAULT stage string is NEVER touched, so every opaque consumer is
// byte-identical by construction. The dedicated bind group captures the
// atlas view (binding 1) + the shadow view (binding 3) + the effective atlas
// sampler (binding 2), so it JOINS the resize rebuild list across the three
// rebuild paths (scene-resize nb[] site 16 + the slot-rebuild + the atlas-
// sampler-rebuild helpers) as a NEW counter-gated capture site. P0 re-verified
// the exact shape on real Metal / vendored wgpu-native v29 BEFORE landing
// (standalone probe, deleted after the verdict): module parse + the 8-entry
// layout + the stride-60 six-attribute vertex state + the depth-stated
// pipeline + the pixel oracles GREEN (discrimination: BLUE-via-uv1 EXACT over
// the all-lit map at ambient 1.0; inert: white-literal EXACT; tap aggregation:
// split map r=2 -> 15/25 taps -> sh=0.6 -> B=153 EXACT vs r=0 center-tap
// B=255 - C != D proves multi-tap aggregation); error classes re-verified
// (usage-mismatched + sampleType-mismatched bind groups and bad-entry-point
// pipelines ALL return NON-NULL handles with the counter dirty - the R117
// Phase-0 contract generalized to the new layout; the counter is the ONLY
// defense). P0 findings recorded: wgpuQueueWriteTexture REFUSES Depth32Float
// writes (validation class, non-fatal); wgpu-metal v29 does NOT rasterize
// negative clip-z geometry (the engine's matrices avoid the class - WebGPU-
// style ortho + the perspective visible range ride positive z).

// PCF-uv1 WGSL: the kMesh3dBinUv1Wgsl stride-60 declarations VERBATIM
// (VsIn/VsOut) with the kMesh3dPcfWgsl binding table (bindings 0-6 MIRROR the
// PCF variant's entries exactly - vp/tex/samp/shadow_tex/csamp/PCFP/BiasU)
// PLUS binding 7 (the UvcU routing-flag uniform - the R144 probe's dedicated
// 8-entry shape). The fragment stage is the fs_mesh_pcf body VERBATIM with
// ONE substitution: the base-color atlas sample becomes the R142 gated
// var-btex shape (the R143 semantics verbatim). PRE-VERIFIED end-to-end on
// real Metal / vendored wgpu-native v29 by the part-19 P0 probe BEFORE wiring
// (the house abort-trap discipline): module parse + the 8-entry layout + the
// stride-60 vertex state + the tap loop + the gated sample + the pixel
// oracles (see the section note above).
static const char kMesh3dPcfUv1Wgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f, @location(3) tan: vec4f, @location(4) uv1: vec2f, @location(5) uv1f: f32 };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f, @location(3) uv1: vec2f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    "struct PCFP { radius: f32, texel: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    // UvcU: the SAME 20B five-field layout as the part-14/16/17/18 variants.
    // This stage consumes ONLY the FIFTH field base_uv1 (@16) - the slot flags
    // ride unused (the binary family has NO slot select() routing; slot
    // requests are refused upstream when PBR is OFF).
    "struct UvcU { mr_uv1: f32, occ_uv1: f32, emi_uv1: f32, base_tex0: f32, base_uv1: f32 };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    "@group(0) @binding(5) var<uniform> pcf: PCFP;\n"
    "@group(0) @binding(6) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(7) var<uniform> uvc: UvcU;\n"
    // vs_mesh_pcf_uv1: the stride-60 vertex stage - IDENTICAL to
    // vs_mesh_alpha_uv1/vs_mesh_binuv1 (tangent/presence declared-not-
    // forwarded; uv1 @4 -> VsOut @3). A distinct entry name keeps the module
    // source self-describing; each module is standalone.
    "@vertex fn vs_mesh_pcf_uv1(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    o.uv1 = i.uv1;\n"
    "    return o;\n"
    "}\n"
    // fs_mesh_pcf_uv1: the kMesh3dPcfWgsl fs_mesh_pcf body VERBATIM with ONE
    // substitution - the base-color atlas sample becomes the R142 gated
    // var-btex shape (the R143 semantics verbatim). The tap loop, the biased
    // reference per tap, the clamped box average, and the lighting composition
    // are op-order-identical to the parent (IEEE rounding commutes only with
    // identical order). The white-literal default makes the INERT outcome
    // btex = white (the factors-only parity; NEVER a uv0 landing).
    "@fragment fn fs_mesh_pcf_uv1(i: VsOut) -> @location(0) vec4f {\n"
    "    var btex = vec4f(1.0, 1.0, 1.0, 1.0);\n"
    "    if (uvc.base_uv1 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv1);\n"
    "    } else if (uvc.base_tex0 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv);\n"
    "    }\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vp.light), 0.0);\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let cref = i.lsp.z - biasu.bias;\n"
    "    var acc = 0.0;\n"
    "    var cnt = 0.0;\n"
    "    for (var j = 0i; j < 5i; j = j + 1i) {\n"
    "        let dy = j - 2i;\n"
    "        for (var k = 0i; k < 5i; k = k + 1i) {\n"
    "            let dx = k - 2i;\n"
    "            if (abs(f32(dx)) <= pcf.radius && abs(f32(dy)) <= pcf.radius) {\n"
    "                let su2 = su + vec2f(f32(dx), f32(dy)) * pcf.texel;\n"
    "                acc = acc + textureSampleCompare(shadow_tex, csamp, su2, cref);\n"
    "                cnt = cnt + 1.0;\n"
    "            }\n"
    "        }\n"
    "    }\n"
    "    let sh = acc / cnt;\n"
    "    let c = btex.rgb * (vp.ambient + (1.0 - vp.ambient) * lam) * sh;\n"
    "    return vec4f(c, 1.0);\n"
    "}\n";

/// Arc C part 19: lazy creation of the PCF-uv1 pipeline variant. SHARES the
/// part-14 multi-UV variant's stride-60 vertex buffer + UvcU uniform by
/// routing through nh3d_uv1_ensure (the binuv1 DRY precedent - the one-time
/// lazy waste of the sibling PBR-uv1 pipeline is the accepted class), but
/// carries its OWN 8-entry bind-group layout (the PCF variant's 7 bindings +
/// UvcU@7 - the R144 probe's dedicated shape), its OWN bind group, and its
/// OWN 8-byte PCFP uniform buffer (the stride-32 PCF lane's resources stay
/// untouched - nh3d_pcf_ensure is NEVER called from this path). The pipeline
/// carries the STANDARD depth convention (write ENABLED - the PCF stage is
/// opaque like its parent) over the stride-60 six-attribute vertex state.
/// Every creation gated on the engine-wide error counter (the R117 Phase-0
/// contract). Idempotent; g_3d_pcf_uv1_ready set LAST so a partial failure
/// can never expose a half-built state. PRECONDITION: nh3d_ensure(h)
/// succeeded (via nh3d_uv1_ensure). Called ONLY from
/// nh3d_draw_mesh_pcf_uv1.
static int nh3d_pcf_uv1_ensure(const Nh3dHost *h) {
    if (g_3d_pcf_uv1_ready) return 1;
    if (!nh3d_uv1_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_ubuf == NULL || g_3d_shview == NULL || g_3d_svsamp == NULL) return 0;
    if (g_3d_uvcub == NULL) return 0;
    int gen0 = nh3d_error_gen();
    // The DEDICATED PCFP uniform buffer (8B: radius + texel, two plain f32
    // fields - no padding trap; the C-side upload order matches exactly - the
    // g_3d_pcfub shape verbatim, counter-gated).
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = 8;
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_pcfuv1_ub = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_pcfuv1_ub == NULL || nh3d_error_gen() != gen0) return 0;
    // The DEDICATED 8-entry layout: bindings 0-6 MIRROR nh3d_pcf_ensure's
    // entries exactly (same types/visibility/order - binding 0 keeps
    // Vertex|Fragment because vs_mesh_pcf_uv1 AND fs_mesh_pcf_uv1 both read
    // the VP uniform), binding 7 adds the UvcU uniform (the binding-5/6 entry
    // shape verbatim). The R144 probe's dedicated shape, re-verified by the
    // part-19 P0 probe on real Metal/v29.
    WGPUBindGroupLayoutEntry be[8];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[4] = (WGPUBindGroupLayoutEntry){ .binding = 4, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    be[5] = (WGPUBindGroupLayoutEntry){ .binding = 5, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[6] = (WGPUBindGroupLayoutEntry){ .binding = 6, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[7] = (WGPUBindGroupLayoutEntry){ .binding = 7, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 8;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    if (blay == NULL || nh3d_error_gen() != gen0) return 0;
    // Store the layout for the resize path's bind-group rebuild (g_3d_pcfuv1_bg
    // captures g_3d_shview at binding 3 - the part-19 resize audit site).
    g_3d_pcfuv1_blay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    if (play == NULL || nh3d_error_gen() != gen0) return 0;
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dPcfUv1Wgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-pipeline-pcf-uv1");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    // The WGSL parse class panics natively on invalid source (the house abort
    // trap); the P0 probe pre-verified this module's shape on real Metal/v29.
    if (mod == NULL || nh3d_error_gen() != gen0) return 0;
    // Stride-60 vertex state: SIX attributes (the mesh_flatten_uv1 layout -
    // IDENTICAL to the part-17/18 variants' states; vs_mesh_pcf_uv1 is
    // verbatim from their vertex stages).
    WGPUVertexAttribute va[6];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0,  .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    va[3] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x4, .offset = 32, .shaderLocation = 3 };
    va[4] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 48, .shaderLocation = 4 };
    va[5] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32,   .offset = 56, .shaderLocation = 5 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 60; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 6; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh_pcf_uv1");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    // BGRA8Unorm matches the scene target on all current hosts (same
    // convention as the PCF variant's color target state).
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mesh_pcf_uv1");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-pcf-uv1");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: IDENTICAL to the PCF variant (the same pass shape
    // with the SAME depth attachment - a mismatch would sit on a validation
    // edge; v29 requires the format declared, and stencil stays explicitly
    // disabled per the main pipeline's documented pattern).
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    g_3d_pipe_pcf_uv1 = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pipe_pcf_uv1 == NULL || nh3d_error_gen() != gen1) return 0;
    // The DEDICATED bind group: bindings 0-4 bind the SAME core resources as
    // the PCF variant's g_3d_pcfbg (same offsets/sizes), binding 5 the
    // DEDICATED PCFP uniform, binding 6 the shared BiasU uniform, binding 7
    // the shared UvcU uniform. The ENTRY ORDER MIRRORS THE LAYOUT EXACTLY
    // (the R143 MatU@5/BiasU@6 silent-wrong class: the layout above is the
    // single source of truth).
    WGPUBindGroupEntry ge[8];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };  // part 13: effective atlas sampler
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = g_3d_shview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_pcfuv1_ub, .offset = 0, .size = 8 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .buffer = g_3d_uvcub, .offset = 0, .size = 20 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 8;
    int gen2 = nh3d_error_gen();
    g_3d_pcfuv1_bg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_pcfuv1_bg == NULL || nh3d_error_gen() != gen2) return 0;
    g_3d_pcf_uv1_ready = 1;
    return 1;
}

/// Arc C part 19: rebuild the PCF-uv1 variant's DEDICATED bind group against
/// the NEW shadow view (the resize path's step-2 shape; mirrors
/// nh3d_rebind_pcf plus binding 7 = the shared STATIC UvcU buffer - the
/// contents ride the per-draw upload, so no recapture concern beyond the
/// entry itself). Returns NULL on any precondition failure (the caller's skip
/// condition: a non-live lane keeps its NULL group).
static WGPUBindGroup nh3d_rebind_pcf_uv1(const Nh3dHost *h, WGPUTextureView nview) {
    if (!g_3d_pcf_uv1_ready || g_3d_pcfuv1_blay == NULL) return NULL;
    if (g_3d_ubuf == NULL || h->atlas_view == NULL || h->sampler == NULL) return NULL;
    if (nview == NULL || g_3d_svsamp == NULL || g_3d_pcfuv1_ub == NULL || g_3d_biasub == NULL) return NULL;
    if (g_3d_uvcub == NULL) return NULL;
    WGPUBindGroupEntry ge[8];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };  // part 13: effective atlas sampler
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = nview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_pcfuv1_ub, .offset = 0, .size = 8 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .buffer = g_3d_uvcub, .offset = 0, .size = 20 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_pcfuv1_blay; bgd.entries = ge; bgd.entryCount = 8;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Arc C part 19: the PCF-uv1 draw helper (internal; reached ONLY from
/// nh3d_draw_mesh_uv1's base-only routing branch when the PCF knob is ON and
/// no higher knob runs). Mirrors nh3d_draw_mesh_alpha_uv1's shapes EXACTLY
/// (the VP/BiasU/UvcU uploads, the clear_first light-target black clear, the
/// depth-carrying single-target pass) with THREE deltas: (1) the PCFP upload
/// (the stride-32 PCF path's shape verbatim - radius from the module state,
/// texel = 1/shadow-resolution - into the DEDICATED g_3d_pcfuv1_ub); (2) NO
/// MatU upload (fs_mesh_pcf_uv1 reads NO material fields - the parent stage
/// composes no material vocabulary); (3) the pipeline/bind group are the
/// DEDICATED objects (g_3d_pipe_pcf_uv1 / g_3d_pcfuv1_bg - NOT the shared
/// g_3d_uvbg). `verts` is the stride-60 stream; `base_on` is the per-draw
/// base-uv1 field value (computed ONCE by the routing rule). Returns 0 on
/// success, 1 on refusal/failure. Single-threaded-main assumption matches the
/// lane.
static int nh3d_draw_mesh_pcf_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                  const uint16_t *idx, uint64_t ni, const float *view_proj,
                                  const float *light, float ambient, int clear_first, int base_on) {
    if (!nh3d_pcf_uv1_ensure(h)) return 1;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvbuf, 0, verts, (size_t)(nv * 60));
    wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx, (size_t)(ni * 2));
    // VP uniform (the 144B lane layout - identical to nh3d_draw_mesh_binuv1).
    float ub[36];
    memcpy(ub, view_proj, 64u);
    float lvp[16];
    nh3d_shadow_viewproj_at(0, lvp);
    memcpy(ub + 16, lvp, 64u);
    ub[32] = light[0]; ub[33] = light[1]; ub[34] = light[2];
    ub[35] = ambient;
    wgpuQueueWriteBuffer(h->queue, g_3d_ubuf, 0, ub, 144u);
    // BiasU (slot 0's bias - the uv1 entry is slot-0 only).
    float bu[2];
    bu[0] = g_3d_shl_bias[0];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    // PCFP (the stride-32 PCF path's upload shape verbatim: radius from the
    // module state, texel = 1/shadow-resolution - into the DEDICATED buffer).
    float pub[2];
    pub[0] = g_3d_pcf_r;
    pub[1] = 1.0f / (float)g_3d_sh_res;
    wgpuQueueWriteBuffer(h->queue, g_3d_pcfuv1_ub, 0, pub, 8u);
    // UvcU (the routing flags - uploaded PER DRAW; the THREE slot flags
    // (mr/occ/emi) ride 0 - slot routing is refused upstream when PBR is OFF;
    // the FIFTH field (@16) carries the base-uv1 signal and the FOURTH field
    // (@12 - the former pad slot RENAMED base_tex0, Arc C deepening part 22 W3
    // closure) carries the texCoord-0 base-presence third state consumed by the
    // gated sample's else-if arm).
    float uvc[5];
    uvc[0] = 0.0f;
    uvc[1] = 0.0f;
    uvc[2] = 0.0f;
    uvc[3] = (g_3d_base_tex0 != 0) ? 1.0f : 0.0f;
    uvc[4] = (base_on != 0) ? 1.0f : 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvcub, 0, uvc, 20u);
    if (clear_first) {
        // The light-target black clear (the nh3d_draw_mesh_binuv1 shape verbatim).
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = g_3d_dview;
    dsa.depthLoadOp = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    // THE PASS CARRIES THE DEPTH ATTACHMENT (the probe's panic class: a
    // depth-stated pipeline without the matching attachment aborts at submit).
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe_pcf_uv1);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_pcfuv1_bg, 0, NULL);
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(ni * 2));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_uvbuf, 0, (size_t)(nv * 60));
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

// ---- Arc C part 20: CASCADE+uv1 composition (the shader arc's TIER-1 item
// post-R145: "CASCADE+uv1 [heaviest] - probe-verified mechanically feasible
// (R144 matrix (d)); the dedicated bind group captures BOTH slot-0 cascade
// views -> the new capture site mirrors the cascade rebind shape across
// resize sites 11/12 family; the part-19 PCF landing is the proven re-entry
// path extended to the cascade rebind") --------------------------------------
// See render3d_common.h's ARC-C-PART-20 section for the full sign-off record.
// The design in one paragraph: R145 landed PCF+uv1 via the dedicated-layout
// approach (the 8-entry layout + the three-path resize participation); THIS
// part extends that proven re-entry path to the HEAVIEST remaining composition:
// the CASCADE stage needs TWO depth textures (the per-range cascade maps) +
// CascU + BiasU + UvcU = a 9-entry dedicated layout (the cascade variant's 8
// bindings + UvcU@8). The variant carries the kMesh3dCascadeWgsl fragment body
// VERBATIM (op order included - the range selection + the boundary crossfade)
// with ONE substitution - the base-color atlas sample becomes the R142 gated
// var-btex shape (white-literal INERT default; uniform-dependent branch) - over
// a DEDICATED 9-entry bind-group layout, its OWN bind group + 16-byte CascU
// uniform buffer, and the stride-60 vertex state sharing the part-14 uv1
// resources via nh3d_uv1_ensure (the binuv1/pcfuv1 DRY precedent). SEPARATE
// source string (the kMesh3dPcfUv1Wgsl isolation precedent): the CASCADE
// DEFAULT stage string (kMesh3dCascadeWgsl) is NEVER touched, so every opaque
// consumer is byte-identical by construction. THE CRUX - the dual-cascade-view
// resize capture: the dedicated bind group captures BOTH slot-0 cascade views
// (bindings 3/4), so its rebuild mirrors the sites 11/12 cascade rebind shape
// (each view passed EXPLICITLY from the freshly recreated set - the R105
// stale-handle discipline) and JOINS all three rebuild paths as a NEW
// counter-gated capture site: scene-resize nb[] site 18 + the slot-rebuild
// ninth pointer + the atlas-sampler-rebuild fourteenth entry. P0 re-verified
// the exact shape on real Metal / vendored wgpu-native v29 BEFORE landing
// (standalone probe, deleted after the verdict): module parse + the 9-entry
// layout + the stride-60 six-attribute vertex state + the depth-stated pipeline
// + the bind group capturing BOTH cascade views + the pixel oracles GREEN
// (discrimination: BLUE-via-uv1 EXACT at three probes over the all-lit maps at
// ambient 1.0-equivalent lighting; inert: white-literal EXACT - never a uv0
// landing; aggregation: deep-shadow B=0 EXACT + deep-lit BLUE EXACT through a
// RENDERED caster map; per-view sampling teeth: map-0-only content cannot reach
// a range-1 fragment AND map-1-only content cannot reach the band fragment;
// crossfade consumption: the band-quad probe lands STRICTLY INTERMEDIATE B=138
// matching the closed-form mix oracle t=0.5431 EXACTLY (+-1 UNORM) - a dead
// mix branch OR a single-texture sampling collapses it); error classes
// re-verified on the NEW layout (comparison-sampler-into-Filtering,
// depth-view-into-Float, bad-entry-point pipelines ALL return NON-NULL handles
// with the counter dirty - the R117 Phase-0 contract generalized; the counter
// is the ONLY defense).

// CASCADE-uv1 WGSL: the kMesh3dPcfUv1Wgsl stride-60 declarations VERBATIM
// (VsIn/VsOut) with the kMesh3dCascadeWgsl binding table (bindings 0-7 MIRROR
// the cascade variant's entries exactly - vp/tex/samp/shadow_tex0/shadow_tex1/
// csamp/CascU/BiasU) PLUS binding 8 (the UvcU routing-flag uniform - the R144
// probe's dedicated 9-entry shape). The fragment stage is the fs_mesh_cascade
// body VERBATIM with ONE substitution: the base-color atlas sample becomes the
// R142 gated var-btex shape (the R143 semantics verbatim). PRE-VERIFIED
// end-to-end on real Metal / vendored wgpu-native v29 by the part-20 P0 probe
// BEFORE wiring (the house abort-trap discipline): module parse + the 9-entry
// layout + the stride-60 vertex state + the range selection + the crossfade +
// the gated sample + the pixel oracles (see the section note above).
static const char kMesh3dCascUv1Wgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f, @location(3) tan: vec4f, @location(4) uv1: vec2f, @location(5) uv1f: f32 };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f, @location(3) uv1: vec2f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    // CascU: four plain f32 fields (the FogP/MatU no-padding-trap pattern;
    // offsets 0..12, size 16 - the C-side upload order matches exactly):
    // near/far = the slot's FULL-RANGE view distances (the routing
    // linearization), mid = the split distance, band = the blend-band
    // half-width (all derived from the slot's CURRENT state at upload time).
    "struct CascU { near: f32, far: f32, mid: f32, band: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    // UvcU: the SAME 20B five-field layout as the part-14/16/17/18/19 variants.
    // This stage consumes ONLY the FIFTH field base_uv1 (@16) - the slot flags
    // ride unused (the binary family has NO slot select() routing; slot
    // requests are refused upstream when PBR is OFF).
    "struct UvcU { mr_uv1: f32, occ_uv1: f32, emi_uv1: f32, base_tex0: f32, base_uv1: f32 };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex0: texture_depth_2d;\n"
    "@group(0) @binding(4) var shadow_tex1: texture_depth_2d;\n"
    "@group(0) @binding(5) var csamp: sampler_comparison;\n"
    "@group(0) @binding(6) var<uniform> casc: CascU;\n"
    "@group(0) @binding(7) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(8) var<uniform> uvc: UvcU;\n"
    // vs_mesh_casc_uv1: the stride-60 vertex stage - IDENTICAL to
    // vs_mesh_pcf_uv1/vs_mesh_alpha_uv1/vs_mesh_binuv1 (tangent/presence
    // declared-not-forwarded; uv1 @4 -> VsOut @3). A distinct entry name keeps
    // the module source self-describing; each module is standalone.
    "@vertex fn vs_mesh_casc_uv1(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    o.uv1 = i.uv1;\n"
    "    return o;\n"
    "}\n"
    // fs_mesh_casc_uv1: the kMesh3dCascadeWgsl fs_mesh_cascade body VERBATIM
    // with ONE substitution - the base-color atlas sample becomes the R142
    // gated var-btex shape (the R143 semantics verbatim). The range selection,
    // the per-range rz mappings, the biased reference per range, the boundary
    // crossfade and the lighting composition are op-order-identical to the
    // parent (IEEE rounding commutes only with identical order). The white-
    // literal default makes the INERT outcome btex = white (the factors-only
    // parity; NEVER a uv0 landing).
    "@fragment fn fs_mesh_casc_uv1(i: VsOut) -> @location(0) vec4f {\n"
    "    var btex = vec4f(1.0, 1.0, 1.0, 1.0);\n"
    "    if (uvc.base_uv1 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv1);\n"
    "    } else if (uvc.base_tex0 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv);\n"
    "    }\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vp.light), 0.0);\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let vd = casc.near + i.lsp.z * (casc.far - casc.near);\n"
    "    var sh = 0.0;\n"
    "    if (vd < casc.mid - casc.band) {\n"
    "        let rz = (vd - casc.near) / (casc.mid + casc.band - casc.near);\n"
    "        sh = textureSampleCompare(shadow_tex0, csamp, su, rz - biasu.bias);\n"
    "    } else if (vd > casc.mid + casc.band) {\n"
    "        let rz = (vd - (casc.mid - casc.band)) / (casc.far - (casc.mid - casc.band));\n"
    "        sh = textureSampleCompare(shadow_tex1, csamp, su, rz - biasu.bias);\n"
    "    } else {\n"
    "        let t = clamp((vd - (casc.mid - casc.band)) / (2.0 * casc.band), 0.0, 1.0);\n"
    "        let rz0 = (vd - casc.near) / (casc.mid + casc.band - casc.near);\n"
    "        let rz1 = (vd - (casc.mid - casc.band)) / (casc.far - (casc.mid - casc.band));\n"
    "        let s0 = textureSampleCompare(shadow_tex0, csamp, su, rz0 - biasu.bias);\n"
    "        let s1 = textureSampleCompare(shadow_tex1, csamp, su, rz1 - biasu.bias);\n"
    "        sh = s0 + (s1 - s0) * t;\n"
    "    }\n"
    "    let c = btex.rgb * (vp.ambient + (1.0 - vp.ambient) * lam) * sh;\n"
    "    return vec4f(c, 1.0);\n"
    "}\n";

/// Arc C part 20: lazy creation of the CASCADE-uv1 pipeline variant. SHARES
/// the part-14 multi-UV variant's stride-60 vertex buffer + UvcU uniform by
/// routing through nh3d_uv1_ensure (the binuv1/pcfuv1 DRY precedent - the
/// one-time lazy waste of the sibling pipelines is the accepted class), but
/// carries its OWN 9-entry bind-group layout (the cascade variant's 8 bindings
/// - TWO depth textures + CascU - + UvcU@8 - the R144 probe's dedicated shape,
/// re-verified by the part-20 P0 probe), its OWN bind group, and its OWN 16-byte
/// CascU uniform buffer (the stride-32 cascade lane's g_3d_cascub stays
/// untouched - nh3d_casc_ensure is NEVER called from this path). The pipeline
/// carries the STANDARD depth convention (write ENABLED - the cascade stage is
/// opaque like its parent) over the stride-60 six-attribute vertex state.
/// Every creation gated on the engine-wide error counter (the R117 Phase-0
/// contract). Idempotent; g_3d_casc_uv1_ready set LAST so a partial failure can
/// never expose a half-built state. PRECONDITION: nh3d_ensure(h) succeeded
/// (via nh3d_uv1_ensure) AND slot 0's cascade resources exist (the bind group
/// binds BOTH views - the same precondition shape as nh3d_casc_ensure). Called
/// ONLY from nh3d_draw_mesh_casc_uv1.
static int nh3d_casc_uv1_ensure(const Nh3dHost *h) {
    if (g_3d_casc_uv1_ready) return 1;
    if (!nh3d_uv1_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_ubuf == NULL || g_3d_svsamp == NULL || g_3d_biasub == NULL) return 0;
    if (g_3d_uvcub == NULL) return 0;
    // Slot 0's cascade resource set must exist (the bind group captures BOTH
    // views - the nh3d_casc_ensure precondition verbatim).
    if (!nh3d_shadow_ensure_cascade(h, 0)) return 0;
    if (g_3d_shviewc[0][0] == NULL || g_3d_shviewc[0][1] == NULL) return 0;
    int gen0 = nh3d_error_gen();
    // The DEDICATED CascU uniform buffer (16B: four plain f32 fields - no
    // padding trap; the C-side upload order matches exactly - the g_3d_cascub
    // shape verbatim, counter-gated).
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = 16;
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_cascuv1_cb = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_cascuv1_cb == NULL || nh3d_error_gen() != gen0) return 0;
    // The DEDICATED 9-entry layout: bindings 0-7 MIRROR nh3d_casc_ensure's
    // entries exactly (same types/visibility/order - binding 0 keeps
    // Vertex|Fragment because vs_mesh_casc_uv1 AND fs_mesh_casc_uv1 both read
    // the VP uniform), binding 8 adds the UvcU uniform (the binding-6/7 entry
    // shape verbatim). The R144 probe's dedicated shape, re-verified by the
    // part-20 P0 probe on real Metal/v29.
    WGPUBindGroupLayoutEntry be[9];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[4] = (WGPUBindGroupLayoutEntry){ .binding = 4, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[5] = (WGPUBindGroupLayoutEntry){ .binding = 5, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    be[6] = (WGPUBindGroupLayoutEntry){ .binding = 6, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[7] = (WGPUBindGroupLayoutEntry){ .binding = 7, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[8] = (WGPUBindGroupLayoutEntry){ .binding = 8, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 9;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    if (blay == NULL || nh3d_error_gen() != gen0) return 0;
    // Store the layout for the resize path's bind-group rebuild (g_3d_cascuv1_bg
    // captures BOTH slot-0 cascade views - the part-20 resize audit site 18).
    g_3d_cascuv1_blay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    if (play == NULL || nh3d_error_gen() != gen0) return 0;
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dCascUv1Wgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-pipeline-casc-uv1");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    // The WGSL parse class panics natively on invalid source (the house abort
    // trap); the P0 probe pre-verified this module's shape on real Metal/v29.
    if (mod == NULL || nh3d_error_gen() != gen0) return 0;
    // Stride-60 vertex state: SIX attributes (the mesh_flatten_uv1 layout -
    // IDENTICAL to the part-17/18/19 variants' states; vs_mesh_casc_uv1 is
    // verbatim from their vertex stages).
    WGPUVertexAttribute va[6];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0,  .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    va[3] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x4, .offset = 32, .shaderLocation = 3 };
    va[4] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 48, .shaderLocation = 4 };
    va[5] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32,   .offset = 56, .shaderLocation = 5 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 60; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 6; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh_casc_uv1");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    // BGRA8Unorm matches the scene target on all current hosts (same
    // convention as the cascade variant's color target state).
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mesh_casc_uv1");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-casc-uv1");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: IDENTICAL to the cascade variant (the same pass
    // shape with the SAME depth attachment - a mismatch would sit on a
    // validation edge; v29 requires the format declared, and stencil stays
    // explicitly disabled per the main pipeline's documented pattern).
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    g_3d_pipe_casc_uv1 = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pipe_casc_uv1 == NULL || nh3d_error_gen() != gen1) return 0;
    // The DEDICATED bind group: bindings 0-2 bind the SAME core resources as
    // the cascade variant's g_3d_cbgb (same offsets/sizes), bindings 3/4 slot
    // 0's two cascade views, binding 5 the shared comparison sampler, binding
    // 6 the DEDICATED CascU uniform, binding 7 the shared BiasU uniform,
    // binding 8 the shared UvcU uniform. The ENTRY ORDER MIRRORS THE LAYOUT
    // EXACTLY (the R143 MatU@5/BiasU@6 silent-wrong class: the layout above is
    // the single source of truth).
    WGPUBindGroupEntry ge[9];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };  // part 13: effective atlas sampler
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = g_3d_shviewc[0][0] };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .textureView = g_3d_shviewc[0][1] };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .sampler = g_3d_svsamp };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_cascuv1_cb, .offset = 0, .size = 16 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .buffer = g_3d_uvcub, .offset = 0, .size = 20 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 9;
    int gen2 = nh3d_error_gen();
    g_3d_cascuv1_bg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_cascuv1_bg == NULL || nh3d_error_gen() != gen2) return 0;
    g_3d_casc_uv1_ready = 1;
    return 1;
}

/// Arc C part 20: rebuild the CASCADE-uv1 variant's DEDICATED bind group
/// against the NEW cascade views (the resize path's step-2 shape; mirrors
/// nh3d_rebind_casc's dual-view explicit-pass form - the sites 11/12 family -
/// plus binding 8 = the shared STATIC UvcU buffer; the contents ride the
/// per-draw upload, so no recapture concern beyond the entry itself). Returns
/// NULL on any precondition failure (the caller's skip condition: a non-live
/// lane keeps its NULL group).
static WGPUBindGroup nh3d_rebind_casc_uv1(const Nh3dHost *h, WGPUTextureView v0, WGPUTextureView v1) {
    if (!g_3d_casc_uv1_ready || g_3d_cascuv1_blay == NULL) return NULL;
    if (g_3d_ubuf == NULL || h->atlas_view == NULL || h->sampler == NULL) return NULL;
    if (v0 == NULL || v1 == NULL || g_3d_svsamp == NULL || g_3d_cascuv1_cb == NULL || g_3d_biasub == NULL) return NULL;
    if (g_3d_uvcub == NULL) return NULL;
    WGPUBindGroupEntry ge[9];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };  // part 13: effective atlas sampler
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = v0 };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .textureView = v1 };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .sampler = g_3d_svsamp };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_cascuv1_cb, .offset = 0, .size = 16 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .buffer = g_3d_uvcub, .offset = 0, .size = 20 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_cascuv1_blay; bgd.entries = ge; bgd.entryCount = 9;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Arc C part 20: the CASCADE-uv1 draw helper (internal; reached ONLY from
/// nh3d_draw_mesh_uv1's base-only routing branch when the cascade knob is ON
/// and no higher knob runs). Mirrors nh3d_draw_mesh_pcf_uv1's shapes EXACTLY
/// (the VP/BiasU/UvcU uploads, the clear_first light-target black clear, the
/// depth-carrying single-target pass) with THREE deltas: (1) the CascU upload
/// (the stride-32 cascade path's shape verbatim - nh3d_cascade_params_at(0)
/// derives the split from the slot's CURRENT near/far + blend at call time -
/// into the DEDICATED g_3d_cascuv1_cb); (2) NO PCFP/MatU upload
/// (fs_mesh_casc_uv1 reads NO material fields - the parent stage composes no
/// material vocabulary); (3) the pipeline/bind group are the DEDICATED objects
/// (g_3d_pipe_casc_uv1 / g_3d_cascuv1_bg - NOT the shared g_3d_uvbg). `verts`
/// is the stride-60 stream; `base_on` is the per-draw base-uv1 field value
/// (computed ONCE by the routing rule). Returns 0 on success, 1 on
/// refusal/failure. Single-threaded-main assumption matches the lane.
static int nh3d_draw_mesh_casc_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                   const uint16_t *idx, uint64_t ni, const float *view_proj,
                                   const float *light, float ambient, int clear_first, int base_on) {
    if (!nh3d_casc_uv1_ensure(h)) return 1;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvbuf, 0, verts, (size_t)(nv * 60));
    wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx, (size_t)(ni * 2));
    // VP uniform (the 144B lane layout - identical to nh3d_draw_mesh_pcf_uv1;
    // the lvp stays the slot's FULL-RANGE view-proj - the fragment's vd
    // linearization rides it affine-exactly, the round-109 cascade contract).
    float ub[36];
    memcpy(ub, view_proj, 64u);
    float lvp[16];
    nh3d_shadow_viewproj_at(0, lvp);
    memcpy(ub + 16, lvp, 64u);
    ub[32] = light[0]; ub[33] = light[1]; ub[34] = light[2];
    ub[35] = ambient;
    wgpuQueueWriteBuffer(h->queue, g_3d_ubuf, 0, ub, 144u);
    // BiasU (slot 0's bias - the uv1 entry is slot-0 only).
    float bu[2];
    bu[0] = g_3d_shl_bias[0];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    // CascU (the stride-32 cascade path's upload shape verbatim: the split
    // DERIVED from the slot's CURRENT near/far + blend at call time - one
    // source of truth - into the DEDICATED buffer).
    float cu[4];
    nh3d_cascade_params_at(0, cu);
    wgpuQueueWriteBuffer(h->queue, g_3d_cascuv1_cb, 0, cu, 16u);
    // UvcU (the routing flags - uploaded PER DRAW; the THREE slot flags
    // (mr/occ/emi) ride 0 - slot routing is refused upstream when PBR is OFF;
    // the FIFTH field (@16) carries the base-uv1 signal and the FOURTH field
    // (@12 - the former pad slot RENAMED base_tex0, Arc C deepening part 22 W3
    // closure) carries the texCoord-0 base-presence third state consumed by the
    // gated sample's else-if arm).
    float uvc[5];
    uvc[0] = 0.0f;
    uvc[1] = 0.0f;
    uvc[2] = 0.0f;
    uvc[3] = (g_3d_base_tex0 != 0) ? 1.0f : 0.0f;
    uvc[4] = (base_on != 0) ? 1.0f : 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvcub, 0, uvc, 20u);
    if (clear_first) {
        // The light-target black clear (the nh3d_draw_mesh_pcf_uv1 shape verbatim).
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = g_3d_dview;
    dsa.depthLoadOp = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    // THE PASS CARRIES THE DEPTH ATTACHMENT (the probe's panic class: a
    // depth-stated pipeline without the matching attachment aborts at submit).
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe_casc_uv1);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_cascuv1_bg, 0, NULL);
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(ni * 2));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_uvbuf, 0, (size_t)(nv * 60));
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

// ---- Arc C part 21: USER+uv1 PRELUDE-CONTRACT EXTENSION (the shader arc's
// LAST deferred stage-knob composition post-R146) ----------------------------
// See render3d_common.h's ARC-C-PART-21 section for the full sign-off record.
// THE R144 FINDING THIS PART REALIZES (feasibility matrix (e)): the engine
// CANNOT inject the gated-base-sample semantics into user-authored fragment
// code - the composition could only PROVIDE the uv1 interpolant + the UvcU
// flags for the user shader to CONSUME itself (a prelude-contract EXTENSION,
// not a composition); and the naive composition over the shared uv1 layout
// hits the binding-order silent-wrong class (the uv1 layout swaps MatU@5/
// BiasU@6 vs the user prelude's documented main order - a user reading
// biasu@5 would read MatU bytes). The P0 probe (real Metal / vendored v29,
// throwaway standalone, deleted after landing) witnessed BOTH halves of the
// hazard: a biasu-only user source bound through the uv1-ORDER mapping renders
// SILENTLY WRONG bytes (biasu.bias <- matu.ar; NO validation error fires - the
// 64B bound buffer covers the 4B expectation), while the 64B-expectation side
// (matu@6 over an 8B BiasU buffer) IS caught at encoder finish via the counter
// gate (NON-NULL handle - the R117 discipline load-bearing; submitting the
// dirty command buffer is the Path-B abort class the probe re-hit during
// development). The RESOLUTION is structural: the DEDICATED 14-entry layout
// below preserves the MAIN binding order (BiasU@5/MatU@6) exactly, so the
// user prelude's documented contract holds by construction - the contract
// fixes the bind-group mapping, NOT validation luck.
// THE CONTRACT (documented for user-shader authors):
//   - The extended prelude (below) = kUserShaderPrelude's declarations
//     VERBATIM (bindings 0-5: vp/tex/samp/shadow_tex/csamp/biasu - the MAIN
//     order) + the UvcU struct + the binding-15 declaration + the stride-60
//     VsIn additions (tan@3/uv1@4/flag@5 - DECLARED; tan/flag NOT forwarded,
//     the part-14 precedent - the gate runs C-SIDE at mesh granularity) + the
//     uv1 VsOut interpolant (@location(3)) + vs_mesh_user_uv1 (forwards uv1).
//   - The user's registered source STILL supplies @fragment fn fs_user(i:
//     VsOut) -> @location(0) vec4f. The extended VsOut's NEW uv1 field is
//     ADDITIVE: pre-existing user sources compile UNCHANGED (they simply do
//     not read i.uv1) - the backward-compatibility the contract promises.
//   - The user CONSUMES the provision per the documented shape: the gated-base
//     sampling is the USER's own code - `var btex = white; if (uvc.base_uv1 >
//     0.5) { btex = textureSample(tex, samp, i.uv1); }` - the engine PROVIDES
//     the interpolant + the flag, the user OWNS the gate (R144's framing
//     realized; the INERT guarantee holds for shaders following the documented
//     shape - the flag exists precisely so consumers CAN express it).
//   - Available bindings beyond the prelude's declarations (the subset-binding
//     precedent): MatU@6 (self-declare the struct + the binding - the probe's
//     witness source does exactly this), the MR/OCC/EMI slot textures @7/8/9 +
//     their samplers @11/12/13 (the main layout's entry set rides along for
//     contract parity between the two USER lanes). Bindings 10/14 stay ABSENT
//     exactly like the main layout (nrm_tex/nrm_samp remain the composed tan+
//     uv1 variant's family) - a user source declaring them REFUSES fail-closed
//     (the probe's E1 class: counter-gated pipeline-creation refusal, NON-NULL
//     handle released, never used).
//   - The draw entry's routing rule guarantees the structural gate: base-only
//     requests with a FAILED mesh gate PROCEED INERT (the UvcU base field
//     rides 0.0 - the user shader's documented gate skips the sample -> the
//     white literal, NEVER a uv0 landing); slot requests with PBR OFF refuse
//     upstream (unchanged R140/R141 discipline).
// RESOURCE SHARING: the stride-60 vertex buffer (g_3d_uvbuf) + the UvcU
// uniform (g_3d_uvcub) ride nh3d_uv1_ensure (the binuv1 DRY precedent - the
// one-time lazy waste of the sibling pipelines is the accepted class). The
// DEDICATED bind group joins the resize rebuild list across the three paths
// (scene-resize site 19 + the slot-rebuild tenth pointer + the atlas-sampler-
// rebuild fifteenth entry - the part-19/20 re-entry pattern). SEPARATE source
// string (the kMesh3dBinUv1Wgsl isolation precedent): kUserShaderPrelude and
// every built-in module string are NEVER touched, so every pre-existing
// consumer is byte-identical by construction. NO public symbol or signature
// changes (the routing is internal to nh3d_draw_mesh_uv1; the new functions
// are static) - NO per-host replication and NO ffi.symbols allowlist change
// (the R102/R104 audits vacuous here, the part-17/18 finding generalized).
// DEVICE LIMITS re-measured by the probe: maxInterStageShaderVariables 16 >=
// the extended VsOut's 11 user-defined components (nrm3 + uv2 + lsp4 + uv1_2
// - identical to the binary shape's); maxVertexAttributes 16 >= 6;
// maxVertexBufferArrayStride 2048 >= 60; maxBindGroups 4 >= 1.

// The EXTENDED user prelude (the contract above). kUserShaderPrelude's
// declarations VERBATIM (bindings 0-5 + the VP/BiasU structs) + the stride-60
// VsIn additions + the uv1 VsOut interpolant + the UvcU struct/@15 declaration
// + the uv1-forwarding vertex stage (vs_mesh_user_uv1 - the kUserShaderPrelude
// vs_mesh body with ONE addition: o.uv1 = i.uv1). The user's registered source
// appends after this (nh3d_user_uv1_ensure concatenates with a newline
// separator, exactly like nh3d_user_ensure).
static const char kUserUv1Prelude[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f, @location(3) tan: vec4f, @location(4) uv1: vec2f, @location(5) uv1f: f32 };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f, @location(3) uv1: vec2f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    // UvcU: the SAME 20B five-field layout as the part-14/16 variants (the
    // C-side upload order matches exactly). The user shader consumes the
    // fields per the documented contract (the base_uv1 gate above; the slot
    // flags ride 0 on this lane - slot requests refuse upstream when PBR is
    // OFF, so they carry no information here).
    "struct UvcU { mr_uv1: f32, occ_uv1: f32, emi_uv1: f32, base_tex0: f32, base_uv1: f32 };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    // THE BINDING ORDER IS THE MAIN PIPELINE'S (BiasU@5) - the user prelude's
    // documented contract, PRESERVED by the dedicated layout below (the
    // binding-order hazard resolved by construction; the probe's F3a pair is
    // the defense witness).
    "@group(0) @binding(5) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(15) var<uniform> uvc: UvcU;\n"
    "@vertex fn vs_mesh_user_uv1(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    o.uv1 = i.uv1;\n"
    "    return o;\n"
    "}\n";

/// Arc C part 21: the gated lazy compile of the USER+uv1 variant (INTERNAL).
/// Builds the combined source (extended prelude + the REGISTERED user fragment
/// - the same g_3d_user_src the plain USER lane compiles), creates the shader
/// module + the DEDICATED 14-entry layout + the render pipeline + the DEDICATED
/// bind group through the error-counter gate, and stores the result. Idempotent;
/// returns 0 on refusal/failure (caller fails closed - the draw refuses, rc 1)
/// or when the lane is latched-failed for the current registration.
/// g_3d_user_uv1_ready is set LAST so a partial failure can never expose a
/// half-built state (the invariant "bg != NULL implies ready" survives: the
/// group is created BEFORE the flag, and nh3d_set_user_shader releases the
/// group + resets the flag together). The MODULE/PIPELINE failures LATCH (the
/// plain USER lane's per-registration policy - one diagnostic per bad source,
/// the flood-bounding); the layout/group failures do NOT (device-loss class -
/// the plain USER lane's pipeline-layout precedent; the layout object is
/// NULL-guarded so a retry never leaks a second one). PRECONDITION:
/// nh3d_ensure(h) succeeded (via the nh3d_uv1_ensure route). Called ONLY from
/// nh3d_draw_mesh_user_uv1 when the USER knob is ON with a base-only uv1
/// request - the default path never reaches it.
static int nh3d_user_uv1_ensure(const Nh3dHost *h) {
    if (g_3d_user_uv1_ready) return 1;
    if (g_3d_user_uv1_failed) return 0;   // latch: one diagnostic per registration
    // The shared stride-60 vertex buffer + UvcU uniform (+ the site-15 resize
    // rebuild for the shared uv1 group - the binuv1 DRY route).
    if (!nh3d_uv1_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_ubuf == NULL || g_3d_shview == NULL || g_3d_svsamp == NULL) return 0;
    if (g_3d_biasub == NULL || g_3d_matub == NULL) return 0;
    // Defense-in-depth (never NULL after nh3d_ensure's white ensure).
    if (g_3d_slot_mr_view == NULL || g_3d_slot_occ_view == NULL || g_3d_slot_emi_view == NULL) return 0;
    if (g_3d_uvcub == NULL) return 0;
    if (g_3d_user_src == NULL || g_3d_user_src_len == 0) return 0;
    // Combined source: extended prelude + '\n' + user fragment (the heap
    // buffer + the FFI length form exactly like nh3d_user_ensure).
    size_t plen = strlen(kUserUv1Prelude);
    size_t clen = plen + 1 + (size_t)g_3d_user_src_len;
    char *combined = (char *)malloc(clen + 1);
    if (combined == NULL) return 0;
    memcpy(combined, kUserUv1Prelude, plen);
    combined[plen] = '\n';
    memcpy(combined + plen + 1, g_3d_user_src, (size_t)g_3d_user_src_len);
    combined[clen] = '\0';
    // GATED module creation (the Phase-0 contract: v29 may return NON-NULL
    // even on failure - the counter delta is the fail-closed signal; a dirty
    // window releases the handle - probe-verified safe - and fails closed).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = combined;
    wsl.code.length = clen;
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-user-shader-uv1");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        free(combined);
        // LATCH (the plain USER lane's policy verbatim): the compile of THIS
        // registration failed - no per-frame retry churn; a successful
        // set_user_shader resets it.
        g_3d_user_uv1_failed = 1;
        return 0;
    }
    // The DEDICATED 14-entry layout: the MAIN layout's entry set VERBATIM
    // (nh3d_ensure's be[] shapes - same types/visibility/order; binding 0
    // keeps Vertex|Fragment because vs_mesh_user_uv1 AND fs_user both read the
    // VP uniform) + UvcU@15 (the multi-UV family convention; the binding-5/6
    // entry shape verbatim). THE MAIN ORDER IS PRESERVED (BiasU@5/MatU@6) -
    // the binding-order hazard resolved by construction. Bindings 10/14 stay
    // ABSENT exactly like the main layout. NULL-guarded (a retry after a
    // device-loss-class failure never leaks a second layout object). Layout
    // creation is CPU-side descriptor validation (fixed valid entries): the
    // counter gate still runs (the house pattern), a NULL return fails closed.
    if (g_3d_useruv1_blay == NULL) {
        WGPUBindGroupLayoutEntry be[14];
        be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
            .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
        be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
            .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
        be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
            .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
        be[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
            .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
        be[4] = (WGPUBindGroupLayoutEntry){ .binding = 4, .visibility = WGPUShaderStage_Fragment,
            .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
        be[5] = (WGPUBindGroupLayoutEntry){ .binding = 5, .visibility = WGPUShaderStage_Fragment,
            .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
        be[6] = (WGPUBindGroupLayoutEntry){ .binding = 6, .visibility = WGPUShaderStage_Fragment,
            .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
        be[7] = (WGPUBindGroupLayoutEntry){ .binding = 7, .visibility = WGPUShaderStage_Fragment,
            .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
        be[8] = (WGPUBindGroupLayoutEntry){ .binding = 8, .visibility = WGPUShaderStage_Fragment,
            .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
        be[9] = (WGPUBindGroupLayoutEntry){ .binding = 9, .visibility = WGPUShaderStage_Fragment,
            .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
        be[10] = (WGPUBindGroupLayoutEntry){ .binding = 11, .visibility = WGPUShaderStage_Fragment,
            .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
        be[11] = (WGPUBindGroupLayoutEntry){ .binding = 12, .visibility = WGPUShaderStage_Fragment,
            .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
        be[12] = (WGPUBindGroupLayoutEntry){ .binding = 13, .visibility = WGPUShaderStage_Fragment,
            .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
        be[13] = (WGPUBindGroupLayoutEntry){ .binding = 15, .visibility = WGPUShaderStage_Fragment,
            .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
        WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
        bld.entries = be; bld.entryCount = 14;
        WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
        if (blay == NULL || nh3d_error_gen() != gen0) return 0;
        // Store the layout for the resize path's bind-group rebuild
        // (g_3d_useruv1_bg captures g_3d_shview at binding 3 - the part-21
        // resize audit site 19).
        g_3d_useruv1_blay = blay;
    }
    // A pipeline layout over the DEDICATED layout (a fresh object per ensure -
    // the binuv1 shape; multiple pipeline layouts over one bind-group layout
    // are legal; the pipeline holds its own reference).
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &g_3d_useruv1_blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    if (play == NULL || nh3d_error_gen() != gen0) {
        wgpuShaderModuleRelease(mod);
        free(combined);
        return 0;
    }
    // Stride-60 vertex state: SIX attributes (the mesh_flatten_uv1 layout -
    // IDENTICAL to the part-17/18/19/20 variants' states; every declared
    // location covered by the vertex state, the uncovered-location refusal
    // class honored - the probe's E2 re-confirmed it for the extended VsIn).
    WGPUVertexAttribute va[6];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0,  .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    va[3] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x4, .offset = 32, .shaderLocation = 3 };
    va[4] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 48, .shaderLocation = 4 };
    va[5] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32,   .offset = 56, .shaderLocation = 5 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 60; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 6; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh_user_uv1");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3(NH3D_USER_FS_ENTRY);
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-user-uv1");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: IDENTICAL to the plain USER variant (the same pass
    // shape with the SAME attachments - a mismatch would sit on a validation
    // edge; v29 requires the format declared, stencil stays explicitly
    // disabled per the main pipeline's documented pattern).
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod);
        free(combined);
        // LATCH (same policy as the module gate above).
        g_3d_user_uv1_failed = 1;
        return 0;
    }
    // Clean window: the pipeline holds its own module reference - release our
    // handle (the module stays alive through the pipeline).
    wgpuShaderModuleRelease(mod);
    free(combined);
    // The DEDICATED bind group: nh3d_rebind_main's entry shape VERBATIM (the
    // MAIN mapping - BiasU@5 = g_3d_biasub, MatU@6 = g_3d_matub, the slot
    // views read LIVE) + binding 15 = the shared STATIC UvcU buffer (the
    // contents ride the per-draw upload). THE ENTRY ORDER MIRRORS THE LAYOUT
    // EXACTLY (the R143 MatU@5/BiasU@6 silent-wrong class: the layout above is
    // the single source of truth; the probe's F3a pair witnesses the swap).
    // Failure here is the device-loss class (NOT latched - the plain USER
    // lane's pipeline-layout precedent): release the pipeline, fail closed.
    WGPUBindGroupEntry ge[14];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = g_3d_shview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .textureView = g_3d_slot_mr_view };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .textureView = g_3d_slot_occ_view };
    ge[9] = (WGPUBindGroupEntry){ .binding = 9, .textureView = g_3d_slot_emi_view };
    ge[10] = (WGPUBindGroupEntry){ .binding = 11, .sampler = nh3d_eff_slot_samp(h, 0) };
    ge[11] = (WGPUBindGroupEntry){ .binding = 12, .sampler = nh3d_eff_slot_samp(h, 2) };
    ge[12] = (WGPUBindGroupEntry){ .binding = 13, .sampler = nh3d_eff_slot_samp(h, 3) };
    ge[13] = (WGPUBindGroupEntry){ .binding = 15, .buffer = g_3d_uvcub, .offset = 0, .size = 20 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_useruv1_blay; bgd.entries = ge; bgd.entryCount = 14;
    int gen2 = nh3d_error_gen();
    g_3d_useruv1_bg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_useruv1_bg == NULL || nh3d_error_gen() != gen2) {
        if (g_3d_useruv1_bg != NULL) { wgpuBindGroupRelease(g_3d_useruv1_bg); g_3d_useruv1_bg = NULL; }
        wgpuRenderPipelineRelease(pipe);
        return 0;
    }
    g_3d_pipe_user_uv1 = pipe;
    g_3d_user_uv1_ready = 1;   // set LAST (the half-built-state discipline)
    return 1;
}

/// Arc C part 21: rebuild the USER+uv1 variant's DEDICATED bind group (the
/// resize path's step-2 shape; mirrors nh3d_rebind_main's entries EXACTLY -
/// the MAIN mapping preserved - plus binding 15 = the shared STATIC UvcU
/// buffer; the contents ride the per-draw upload, so no recapture concern
/// beyond the entry itself). Returns NULL on any precondition failure (the
/// caller's skip condition: a non-live lane keeps its NULL group).
static WGPUBindGroup nh3d_rebind_useruv1(const Nh3dHost *h, WGPUTextureView nview) {
    if (!g_3d_user_uv1_ready || g_3d_useruv1_blay == NULL) return NULL;
    if (g_3d_ubuf == NULL || h->atlas_view == NULL || h->sampler == NULL) return NULL;
    if (nview == NULL || g_3d_svsamp == NULL || g_3d_biasub == NULL || g_3d_matub == NULL) return NULL;
    if (g_3d_slot_mr_view == NULL || g_3d_slot_occ_view == NULL || g_3d_slot_emi_view == NULL) return NULL;
    if (g_3d_uvcub == NULL) return NULL;
    WGPUBindGroupEntry ge[14];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = nview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .textureView = g_3d_slot_mr_view };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .textureView = g_3d_slot_occ_view };
    ge[9] = (WGPUBindGroupEntry){ .binding = 9, .textureView = g_3d_slot_emi_view };
    ge[10] = (WGPUBindGroupEntry){ .binding = 11, .sampler = nh3d_eff_slot_samp(h, 0) };
    ge[11] = (WGPUBindGroupEntry){ .binding = 12, .sampler = nh3d_eff_slot_samp(h, 2) };
    ge[12] = (WGPUBindGroupEntry){ .binding = 13, .sampler = nh3d_eff_slot_samp(h, 3) };
    ge[13] = (WGPUBindGroupEntry){ .binding = 15, .buffer = g_3d_uvcub, .offset = 0, .size = 20 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_useruv1_blay; bgd.entries = ge; bgd.entryCount = 14;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Arc C part 21: the USER+uv1 draw helper (internal; reached ONLY from
/// nh3d_draw_mesh_uv1's base-only routing branch when the USER knob is ON and
/// no higher knob runs). Mirrors nh3d_draw_mesh_binuv1's shapes EXACTLY (the
/// VP/BiasU/MatU/UvcU uploads, the clear_first light-target black clear, the
/// depth-carrying pass) with TWO deltas: (1) the pipeline is g_3d_pipe_user_uv1
/// and the bind group is the DEDICATED g_3d_useruv1_bg (the MAIN mapping -
/// BiasU@5/MatU@6 - the binding-order contract); (2) the MatU cam* fields ride
/// ZERO like the binary stage's (the user stage's vocabulary matches the
/// binary stage's - i.nrm/i.uv/i.lsp + the PROVIDED uvc/biasu/matu; NO vp_cam
/// solve - the camera position stays out of the USER lane's reach, the plain
/// USER lane's behavior unchanged). `verts` is the stride-60 stream; `base_on`
/// is the per-draw base-uv1 field value (computed ONCE by the routing rule -
/// the user shader CONSUMES it through the documented uvc.base_uv1 gate).
/// Returns 0 on success, 1 on refusal/failure. Single-threaded-main assumption
/// matches the lane.
static int nh3d_draw_mesh_user_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                   const uint16_t *idx, uint64_t ni, const float *view_proj,
                                   const float *light, float ambient, int clear_first, int base_on) {
    if (!nh3d_user_uv1_ensure(h)) return 1;
    // Defensive (the invariant: ready implies the group exists - ensure
    // creates it before setting the flag; set_user_shader resets both).
    if (g_3d_useruv1_bg == NULL) return 1;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvbuf, 0, verts, (size_t)(nv * 60));
    wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx, (size_t)(ni * 2));
    // VP uniform (the 144B lane layout - identical to nh3d_draw_mesh_binuv1).
    float ub[36];
    memcpy(ub, view_proj, 64u);
    float lvp[16];
    nh3d_shadow_viewproj_at(0, lvp);
    memcpy(ub + 16, lvp, 64u);
    ub[32] = light[0]; ub[33] = light[1]; ub[34] = light[2];
    ub[35] = ambient;
    wgpuQueueWriteBuffer(h->queue, g_3d_ubuf, 0, ub, 144u);
    // BiasU (slot 0's bias - the uv1 entry is slot-0 only).
    float bu[2];
    bu[0] = g_3d_shl_bias[0];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    // MatU (the shared 64B upload - the SAME order as every other variant; the
    // cam* fields ride ZERO - the user stage ignores them, no vp_cam solve).
    float mu[16];
    mu[0] = g_3d_mat_alb[0]; mu[1] = g_3d_mat_alb[1]; mu[2] = g_3d_mat_alb[2]; mu[3] = g_3d_mat_alpha;
    mu[4] = g_3d_mat_m;      mu[5] = g_3d_mat_r;      mu[6] = g_3d_mat_occ_strength; mu[7] = g_3d_mat_nrm_scale;
    mu[8] = 0.0f;            mu[9] = 0.0f;            mu[10] = 0.0f;          mu[11] = 0.0f;
    mu[12] = g_3d_mat_em[0]; mu[13] = g_3d_mat_em[1]; mu[14] = g_3d_mat_em[2];   mu[15] = (float)g_3d_mat_unlit;
    wgpuQueueWriteBuffer(h->queue, g_3d_matub, 0, mu, 64u);
    // UvcU (the routing flags - uploaded PER DRAW; the 0.0/1.0 encoding matches
    // the documented contract's > 0.5 test exactly). The THREE slot flags
    // (mr/occ/emi) ride 0 (this lane carries base-only requests - slot requests
    // refuse upstream when PBR is OFF); the FIFTH field (@16) carries the
    // base-uv1 signal the user shader CONSUMES through its documented gate, and
    // the FOURTH field (@12 - the former pad slot RENAMED base_tex0, Arc C
    // deepening part 22 W3 closure) carries the texCoord-0 base-presence third
    // state - the engine PROVIDES it per the extended contract (a user shader
    // MAY sample uv0 through it; the engine cannot inject that into user code).
    float uvc[5];
    uvc[0] = 0.0f;
    uvc[1] = 0.0f;
    uvc[2] = 0.0f;
    uvc[3] = (g_3d_base_tex0 != 0) ? 1.0f : 0.0f;
    uvc[4] = (base_on != 0) ? 1.0f : 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_uvcub, 0, uvc, 20u);
    if (clear_first) {
        // The light-target black clear (the nh3d_draw_mesh_binuv1 shape verbatim).
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = g_3d_dview;
    dsa.depthLoadOp = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    // THE PASS CARRIES THE DEPTH ATTACHMENT (the probe's panic class: a
    // depth-stated pipeline without the matching attachment aborts at submit).
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe_user_uv1);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_useruv1_bg, 0, NULL);
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(ni * 2));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_uvbuf, 0, (size_t)(nv * 60));
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

// ---- Arc C part 15: COMPOSED tan+uv1 shader variant (the kind-1 re-entry
// path; the shader arc's top remaining item post-R140) --------------------------------
// See render3d_common.h's ARC-C-PART-15 section for the full sign-off record.
// The design in one paragraph: R138/R139/R140 landed tangent-NRM consumption,
// per-texture samplers, and GPU multi-UV as SEPARATE pipeline variants that do
// not COMPOSE - a draw wanting BOTH NRM (TBN via tangents) AND uv1 (tex_coord
// == 1 slot sampling) hit the kind-1 route refusal (the composed-variant
// deferral the R140 setter pinned). This section lands the composition: ONE
// variant (kMesh3dTbnUv1Wgsl) carrying the stride-60 vertex state (pos3 nrm3
// uv2 tan4 uv1_2 + flag - the mesh_flatten_uv1 layout VERBATIM), the R138 TBN
// normal-mapping prefix, the R140 select() coordinate routing on ALL FOUR slot
// sample sites (MR/OCC/EMI/NRM), and the per-slot sampler bindings - so a
// single draw consumes normal mapping AND uv1 slot discrimination together.
// The draw entry nh3d_draw_mesh_uv1's routing rule extends: NRM-consumption
// active AND uv1 routing requested -> the composed variant; kind-1 routing
// requested -> the composed variant with fail-closed refusals on any missing
// NRM-consumption condition (the R140 requested-but-failed discipline). The
// kind-1 setter refusal LIFTS (nh3d_set_slot_uv1 accepts kind 1 - the concrete
// re-entry path the deferral named). PRE-VERIFIED on macOS arm64 / vendored
// wgpu-native v29 via the standalone real-Metal probe BEFORE wiring (the house
// abort trap): the composed stride-60 six-attribute layout + the MERGED kernel
// (the R138 TBN prefix + the R140 select() routing composing VERBATIM - no
// kernel rewrite; the only structural change is the UvcU pad slot @12 renamed
// nrm_uv1, the SAME 16B layout) + the 16-entry bind-group layout validating +
// binding + sampling cleanly, with the pixel-level joint proof: frame A
// (nrm_uv1=0: NRM via uv0 = flat-blue near-identity, center B=255) vs frame B
// (nrm_uv1=1: via uv1 = red-dominant tilt, center B=181 - EXACTLY the TG4
// measured tilt oracle, the cross-lane translation confirmed) differing under
// the flag ALONE (framediff 576) - a dead TBN block OR a dead select() routing
// each collapses the pair. Device limits measured by the probe:
// maxInterStageShaderVariables 31 / maxVertexAttributes 31 /
// maxVertexBufferArrayStride 2048 / maxBindGroups 8 - the composed VsOut's 6
// location outputs + 6 attributes + stride 60 sit far inside every limit (the
// R140 record's 16-inter-stage figure was a different query path; this round
// measures 31 on the same vendored v29 - both readings leave huge headroom).
// ERROR CLASSES ENCOUNTERED BY THE PROBE (documented for the next arc): (a) a
// staging buffer used as BOTH queue-write target and copy source needs the
// usage-flag UNION CopyDst|CopySrc (each half alone panics at submit - the
// Path-B class); (b) a depth texture's DEPTH_STENCIL_WRITE usage is EXCLUSIVE
// within a pass scope - the sampled shadow map can NEVER double as the pass
// depth attachment (two textures, the engine's g_3d_dview/g_3d_shview
// separation generalized); (c) readback mapping requires the MapRead usage
// flag ("Buffer is not mapped" abort otherwise) and the map-after-submit +
// DevicePoll(wait=true) ordering (the engine's documented trap pair); (d) a
// second wgpuQueueWriteBuffer overwrites shared staging BEFORE the first
// encoder's copies run (the copies join the queue at finish/submit) - each
// pixel-set needs its own write+copies+submit pair (the probe's first
// discrimination run corrupted this way: every texture landed white, diagnosed
// by the white-NRM oracle B=149 matching exactly); (e) frame-to-frame depth
// Load + identical geometry fails the strict Less test (the second frame shows
// the clear color) - per-frame depth clear.

// Arc C part 15: the COMPOSED tan+uv1 variant WGSL - the production
// kMesh3dTanNrmWgsl (R138 TBN) with the R140 routing additions merged: (1) the
// vertex stage gains the uv1 attribute (@location(4) vec2f - FORWARDED as a
// second interpolant @location(5); the tan attribute stays @location(3)/@4)
// and the presence-flag attribute (@location(5) f32 - DECLARED but NOT
// forwarded: the gate runs C-SIDE at mesh granularity, the R138/R140 precedent);
// (2) the UvcU routing-flag uniform joins at binding 15 - its pad slot @12
// renamed nrm_uv1 (the SAME 16B layout; the C-side upload order unchanged);
// (3) fs_mesh_pbr_tbn_uv1 routes ALL FOUR slot sampling coordinates (MR/OCC/
// EMI/NRM) through select(i.uv, i.uv1, flag) - the three MR/OCC/EMI sites ride
// the R140 substitution VERBATIM and the NRM site inside the TBN block rides
// the same substitution (the two proven kernels' expressions compose without
// collision: the routing replaces the COORD argument at each textureSample
// call; the TBN block wraps the NRM sample inside its own scope). Everything
// else is byte-for-byte the two parents (op order included - IEEE rounding
// commutes only with identical order). SEPARATE source string (the
// kMesh3dPcfWgsl/kMesh3dAlphaWgsl/kMesh3dTanNrmWgsl/kMesh3dUv1Wgsl isolation
// precedent): the DEFAULT/PBR/tan/uv1 module strings are NEVER touched by this
// lane, so every pre-existing consumer is byte-identical by construction.
// UNLIT inertness: the unlit early return sits BEFORE the TBN block (no
// normal-dependent term survives - the sw3d "NRM inert under unlit" parity,
// the tan variant's contract carried verbatim).
static const char kMesh3dTbnUv1Wgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f, @location(3) tan: vec4f, @location(4) uv1: vec2f, @location(5) uv1f: f32 };\n"
    // VsOut: the tan variant's five interpolants PLUS uv1 @location(5) - six
    // inter-stage variables (the probe measured the device limit at 31).
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f, @location(3) pos: vec3f, @location(4) tan: vec4f, @location(5) uv1: vec2f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    // MatU: the SAME 64B layout as every other variant (sixteen plain f32
    // fields; the C-side upload order matches exactly). The former pad2 slot
    // (@28) carries the NRM SCALE factor (fs_mesh_pbr_tbn_uv1's TBN block
    // consumes it - the tan variant's contract carried verbatim).
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    // UvcU: the multi-UV variant's routing-flag uniform with the pad slot @12
    // RENAMED nrm_uv1 (the SAME 16B layout - the C-side upload order matches
    // exactly; the multi-UV variant's stage declares the pad slot and never
    // reads it, so the rename leaks into no other lane). Each flag is 0.0
    // (uv0) or 1.0 (uv1); the struct stays 16B-aligned.
    // Arc C part 16: the FIFTH field base_uv1 (@16) joins the struct (16B ->
    // 20B - the SAME extension the multi-UV variant carries; the P0 probe
    // verified BOTH module shapes on real Metal/v29). INDEPENDENT of the four
    // slot flags (glTF's baseColorTexture.texCoord is its OWN field); 0.0 =
    // no atlas sampling (the pre-part-16 W3 behavior - byte-neutral default),
    // 1.0 = the base lane samples through uv1 (the gated var-btex shape below,
    // identical to the multi-UV variant's). Arc C deepening part 22 (W3
    // closure): the SIXTH field base_tex0 (@20) joins - the composed variant's
    // pad slot @12 is OCCUPIED by nrm_uv1, so the texCoord-0 base-presence
    // third state rides a DEDICATED sixth field and the struct / dedicated
    // buffer / bind-group entries grow 20B -> 24B (the part-16 extension
    // pattern verbatim). The gated var-btex shape below gains the same
    // `else if (uvc.base_tex0 > 0.5)` uv0 arm as the multi-UV variant.
    "struct UvcU { mr_uv1: f32, occ_uv1: f32, emi_uv1: f32, nrm_uv1: f32, base_uv1: f32, base_tex0: f32 };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    // Bindings 1/2 (atlas/sampler) stay declared and bound for layout symmetry
    // with the PBR family (fs_mesh_pbr_tbn_uv1 reads the material albedo from
    // MatU INSTEAD - deviation W3 parity; unused entries are legal WebGPU).
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    "@group(0) @binding(5) var<uniform> matu: MatU;\n"
    "@group(0) @binding(6) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(7) var mr_tex: texture_2d<f32>;\n"
    "@group(0) @binding(8) var occ_tex: texture_2d<f32>;\n"
    "@group(0) @binding(9) var emi_tex: texture_2d<f32>;\n"
    // Binding 10: the NRM slot texture - CONSUMED here (the TBN block samples
    // it through the routed coordinate; the routing rule guarantees a USER-set
    // texture whenever the kind-1 path draws, the white-default sentinel
    // refuses instead). Bindings 11-14: the MR/OCC/EMI/NRM slot SAMPLERS (all
    // four consumed - the part-13 contract carried verbatim). Binding 15: the
    // UvcU routing-flag uniform.
    "@group(0) @binding(10) var nrm_tex: texture_2d<f32>;\n"
    "@group(0) @binding(11) var mr_samp: sampler;\n"
    "@group(0) @binding(12) var occ_samp: sampler;\n"
    "@group(0) @binding(13) var emi_samp: sampler;\n"
    "@group(0) @binding(14) var nrm_samp: sampler;\n"
    "@group(0) @binding(15) var<uniform> uvc: UvcU;\n"
    "@vertex fn vs_mesh_tbn_uv1(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    o.pos = i.pos;\n"
    "    o.tan = i.tan;\n"
    "    o.uv1 = i.uv1;\n"
    "    return o;\n"
    "}\n"
    // fs_mesh_pbr_tbn_uv1: the fs_mesh_pbr_tbn body with the FOUR slot sampling
    // coordinates routed through select(i.uv, i.uv1, flag) (the R139 CPU-arm
    // coordinate routing mirrored; the mesh gates are structural - see the
    // routing rule below). Everything else is VERBATIM (the TBN block included
    // - its NRM sample site carries the same routing substitution).
    "@fragment fn fs_mesh_pbr_tbn_uv1(i: VsOut) -> @location(0) vec4f {\n"
    "    let mrt = textureSample(mr_tex, mr_samp, select(i.uv, i.uv1, uvc.mr_uv1 > 0.5));\n"
    "    let m = clamp(matu.metallic * mrt.b, 0.0, 1.0);\n"
    "    let r = clamp(matu.roughness * mrt.g, 0.0, 1.0);\n"
    // Arc C part 16: the BASE-COLOR atlas consumption with uv1 routing - the
    // multi-UV variant's addition VERBATIM (the white-literal default = the
    // R140 CPU arm's gate-failure factors-only outcome; 1.0 samples through
    // uv1 under the structural mesh gate; the uniform-dependent branch is the
    // cascade variant's guarded-sample precedent). The TBN block below is
    // UNAFFECTED (it consumes `base` as a value - the composition point the
    // part-15 merge record documents; the probe measured the composed kernel
    // neutrally at flag 0 and discriminatively at flag 1).
    "    var btex = vec4f(1.0, 1.0, 1.0, 1.0);\n"
    "    if (uvc.base_uv1 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv1);\n"
    "    } else if (uvc.base_tex0 > 0.5) {\n"
    "        btex = textureSample(tex, samp, i.uv);\n"
    "    }\n"
    "    let base = vec3f(matu.ar, matu.ag, matu.ab) * btex.rgb;\n"
    "    let emt = textureSample(emi_tex, emi_samp, select(i.uv, i.uv1, uvc.emi_uv1 > 0.5));\n"
    "    let emv = vec3f(matu.er, matu.eg, matu.eb) * emt.rgb;\n"
    "    if (matu.unlit > 0.5) {\n"
    "        return vec4f(base + emv, 1.0);\n"
    "    }\n"
    "    let vraw = vec3f(matu.camx, matu.camy, matu.camz) - i.pos;\n"
    "    let lraw = vp.light;\n"
    "    var sn = i.nrm;\n"
    "    {\n"
    "        let nh = normalize(i.nrm);\n"
    "        let dnt = dot(nh, i.tan.xyz);\n"
    "        let tp = i.tan.xyz - nh * dnt;\n"
    "        let tt = dot(tp, tp);\n"
    "        if (tt > 1.0e-12) {\n"
    "            let th = normalize(tp);\n"
    "            let hnd = select(1.0, -1.0, i.tan.w < 0.0);\n"
    "            let bh = cross(nh, th) * hnd;\n"
    "            let nt = textureSample(nrm_tex, nrm_samp, select(i.uv, i.uv1, uvc.nrm_uv1 > 0.5));\n"
    "            let sc = matu.pad2;\n"
    "            let t = vec3f((2.0 * nt.r - 1.0) * sc, (2.0 * nt.g - 1.0) * sc, 2.0 * nt.b - 1.0);\n"
    "            let np = th * t.x + bh * t.y + nh * t.z;\n"
    "            if (dot(np, np) > 0.0) {\n"
    "                sn = normalize(np);\n"
    "            }\n"
    "        }\n"
    "    }\n"
    "    if (dot(sn, sn) <= 0.0 || dot(vraw, vraw) <= 0.0 || dot(lraw, lraw) <= 0.0) {\n"
    "        return vec4f(base + emv, 1.0);\n"
    "    }\n"
    "    let n = normalize(sn);\n"
    "    let v = normalize(vraw);\n"
    "    let l = normalize(lraw);\n"
    "    let nol = dot(n, l);\n"
    "    let nov = dot(n, v);\n"
    "    if (nol <= 0.0 || nov <= 0.0) {\n"
    "        return vec4f(emv, 1.0);\n"
    "    }\n"
    "    let hraw = v + l;\n"
    "    if (dot(hraw, hraw) == 0.0) {\n"
    "        let d = base * ((1.0 - m) * nol);\n"
    "        return vec4f(d * vp.light + emv, 1.0);\n"
    "    }\n"
    "    let h = normalize(hraw);\n"
    "    let noh = dot(n, h);\n"
    "    let voh = dot(v, h);\n"
    "    let nohc = clamp(noh, 0.0, 1.0);\n"
    "    let vohc = clamp(voh, 0.0, 1.0);\n"
    "    let nolc = clamp(nol, 0.0, 1.0);\n"
    "    let novc = clamp(nov, 0.0, 1.0);\n"
    "    let a = r * r;\n"
    "    let a2 = a * a;\n"
    "    let den = nohc * nohc * (a2 - 1.0) + 1.0;\n"
    "    if (den <= 0.0) {\n"
    "        return vec4f(base + emv, 1.0);\n"
    "    }\n"
    "    let PI: f32 = 3.14159265;\n"
    "    let d_ggx = a2 / (PI * den * den);\n"
    "    let gl = (2.0 * nolc) / (nolc + sqrt(a2 + (1.0 - a2) * nolc * nolc));\n"
    "    let gv = (2.0 * novc) / (novc + sqrt(a2 + (1.0 - a2) * novc * novc));\n"
    "    let g = gl * gv;\n"
    "    let u = 1.0 - vohc;\n"
    "    let u5 = u * u * u * u * u;\n"
    "    let f0r = 0.04 * (1.0 - m) + base.r * m;\n"
    "    let f0g = 0.04 * (1.0 - m) + base.g * m;\n"
    "    let f0b = 0.04 * (1.0 - m) + base.b * m;\n"
    "    let fr = f0r + (1.0 - f0r) * u5;\n"
    "    let fg = f0g + (1.0 - f0g) * u5;\n"
    "    let fb = f0b + (1.0 - f0b) * u5;\n"
    "    let kd = (1.0 - m) * nolc;\n"
    "    let dr = base.r * kd * vp.light.x;\n"
    "    let dg = base.g * kd * vp.light.y;\n"
    "    let db = base.b * kd * vp.light.z;\n"
    "    let inv = 1.0 / (4.0 * nolc * novc);\n"
    "    let sr = d_ggx * g * fr * inv * vp.light.x;\n"
    "    let sg = d_ggx * g * fg * inv * vp.light.y;\n"
    "    let sb = d_ggx * g * fb * inv * vp.light.z;\n"
    "    let lit = vec3f(dr + sr, dg + sg, db + sb);\n"
    "    let oct = textureSample(occ_tex, occ_samp, select(i.uv, i.uv1, uvc.occ_uv1 > 0.5));\n"
    "    let ao = 1.0 + (oct.r - 1.0) * matu.occ_strength;\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, su, i.lsp.z - biasu.bias);\n"
    "    let c = (base * (ao * vp.ambient) + lit) * sh;\n"
    "    return vec4f(c + emv, 1.0);\n"
    "}\n";

// Arc C part 15: the stride-60 COMPOSED-variant vertex buffer (LAZY - created
// by nh3d_tbnuv1_ensure on the first composed draw; consumers that never reach
// the path pay zero memory, the round-103 variant-isolation precedent). Sized
// at the mesh-lane capacity (MESH3D_MAX_VERTS * 60 bytes). DEDICATED (the R103
// cross-lane-reuse lesson: g_3d_vbuf stays stride-32, g_3d_tvbuf stride-48,
// g_3d_uvbuf stride-60 - all untouched).
static WGPUBuffer g_3d_tuvbuf = NULL;
// The composed variant's OWN UvcU routing-flag uniform (16B; LAZY with the
// variant - DEDICATED rather than sharing g_3d_uvcub: the per-draw contents
// differ (pad slot = the nrm flag vs 0.0), and the dedicated-buffer discipline
// keeps the two lanes' uploads independent. Pure contents - joins no rebuild
// recapture beyond the bind-group entries' static reference).
static WGPUBuffer g_3d_tuvcub = NULL;
// The composed pipeline variant state (lazy; the ready flag merges with the
// tentative def above - zero-initializer match, the skinning-lane pattern).
static WGPURenderPipeline g_3d_pipe_tbnuv1 = NULL;
static WGPUBindGroupLayout g_3d_tbnuv1_blay = NULL;

/// Arc C part 15: lazy one-time setup of the COMPOSED tan+uv1 pipeline variant
/// - the 16-entry bind-group layout (the multi-UV variant's entries EXACTLY -
/// same types/visibility/order, the standing R107 shape), the stride-60 vertex
/// state (pos3@0 nrm3@12 uv2@24 tan4@32 uv1_2@48 flag@56 - the
/// mesh_flatten_uv1 layout; six attributes, probe-validated), the shader module
/// from kMesh3dTbnUv1Wgsl, the render pipeline (vs_mesh_tbn_uv1 /
/// fs_mesh_pbr_tbn_uv1), the stride-60 vertex buffer, the composed UvcU uniform
/// buffer, and the bind group (multi-UV entries + binding 15 = the DEDICATED
/// UvcU buffer). Mirrors nh3d_uv1_ensure's shape; idempotent; g_3d_tbnuv1_ready
/// is set LAST so a partial failure can never expose a half-built state. Every
/// creation gated on the engine-wide error counter (the R117 Phase-0 contract:
/// v29 may return NON-NULL handles even on failure - any Path-A error inside a
/// creation window fails THIS draw closed). PRECONDITION: nh3d_ensure(h)
/// succeeded. Called ONLY from nh3d_draw_mesh_uv1's composed branch.
static int nh3d_tbnuv1_ensure(const Nh3dHost *h) {
    if (g_3d_tbnuv1_ready) return 1;
    if (!nh3d_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_ubuf == NULL || g_3d_shview == NULL || g_3d_svsamp == NULL) return 0;
    if (!nh3d_biasub_ensure(h)) return 0;
    if (!nh3d_matub_ensure(h)) return 0;
    // Defense-in-depth (never NULL after nh3d_ensure + the part-11 setters).
    if (g_3d_slot_mr_view == NULL || g_3d_slot_occ_view == NULL || g_3d_slot_emi_view == NULL) return 0;
    if (g_3d_slot_nrm_view == NULL) return 0;
    int gen0 = nh3d_error_gen();
    // 16-entry layout: bindings 0-15 MIRROR nh3d_uv1_ensure's entries exactly
    // (same types/visibility/order - the standing R107 shape).
    WGPUBindGroupLayoutEntry be[16];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[4] = (WGPUBindGroupLayoutEntry){ .binding = 4, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    be[5] = (WGPUBindGroupLayoutEntry){ .binding = 5, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[6] = (WGPUBindGroupLayoutEntry){ .binding = 6, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[7] = (WGPUBindGroupLayoutEntry){ .binding = 7, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[8] = (WGPUBindGroupLayoutEntry){ .binding = 8, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[9] = (WGPUBindGroupLayoutEntry){ .binding = 9, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[10] = (WGPUBindGroupLayoutEntry){ .binding = 10, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[11] = (WGPUBindGroupLayoutEntry){ .binding = 11, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[12] = (WGPUBindGroupLayoutEntry){ .binding = 12, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[13] = (WGPUBindGroupLayoutEntry){ .binding = 13, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[14] = (WGPUBindGroupLayoutEntry){ .binding = 14, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[15] = (WGPUBindGroupLayoutEntry){ .binding = 15, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 16;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    if (blay == NULL || nh3d_error_gen() != gen0) return 0;
    // Store the layout for the resize path's bind-group rebuild (g_3d_tbn_uvbg
    // captures g_3d_shview at binding 3 - site 16 of the resize audit).
    g_3d_tbnuv1_blay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    if (play == NULL || nh3d_error_gen() != gen0) return 0;
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dTbnUv1Wgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    // The WGSL parse class panics natively on invalid source (the house abort
    // trap); the probe pre-verified this module's shape on real Metal.
    if (mod == NULL || nh3d_error_gen() != gen0) return 0;
    // Stride-60 vertex state: SIX attributes (the mesh_flatten_uv1 layout -
    // the probe-validated shape; every declared location covered by the
    // vertex state, the R140 uncovered-location refusal class honored).
    WGPUVertexAttribute va[6];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0,  .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    va[3] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x4, .offset = 32, .shaderLocation = 3 };
    va[4] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 48, .shaderLocation = 4 };
    va[5] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32,   .offset = 56, .shaderLocation = 5 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 60; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 6; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh_tbn_uv1");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mesh_pbr_tbn_uv1");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-tbn-uv1");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: IDENTICAL to the PBR/tan/uv1 variants (the same pass
    // shape with the SAME depth attachment - the probe's panic class: a
    // depth-stated pipeline REQUIRES the matching pass attachment; this
    // lane's pass carries it).
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    g_3d_pipe_tbnuv1 = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pipe_tbnuv1 == NULL || nh3d_error_gen() != gen1) return 0;
    // The stride-60 vertex buffer (DEDICATED - g_3d_vbuf/g_3d_tvbuf/g_3d_uvbuf
    // stay untouched) + the composed UvcU uniform buffer. NOTE: the descriptor's
    // usage is RESET for the second buffer (the R140 uvcub bug: an inherited
    // Vertex|CopyDst usage fails the bind group's uniform-entry validation -
    // the counter-gate refuses the draw exactly as designed).
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = (uint64_t)MESH3D_MAX_VERTS * 60u;
    bd.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
    g_3d_tuvbuf = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_tuvbuf == NULL || nh3d_error_gen() != gen1) return 0;
    // Arc C part 16: the composed variant's OWN UvcU uniform grows 16B -> 20B
    // (the SAME fifth-field extension - dedicated buffer, the R103
    // cross-lane-reuse lesson carried verbatim). Arc C deepening part 22 (W3
    // closure): the SIXTH field base_tex0 @20 joins (the composed variant's pad
    // slot is OCCUPIED by nrm_uv1), so the buffer grows 20B -> 24B and the
    // bind-group entries below match (the part-16 extension pattern verbatim).
    bd.size = 24;
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_tuvcub = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_tuvcub == NULL || nh3d_error_gen() != gen1) return 0;
    // Bind group: the multi-UV variant's entries verbatim + binding 15 (the
    // DEDICATED composed UvcU buffer - static object, per-draw contents).
    // Bindings 2/11/12/13/14 the EFFECTIVE samplers (live reads, the part-13
    // shape).
    WGPUBindGroupEntry ge[16];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = g_3d_shview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .textureView = g_3d_slot_mr_view };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .textureView = g_3d_slot_occ_view };
    ge[9] = (WGPUBindGroupEntry){ .binding = 9, .textureView = g_3d_slot_emi_view };
    ge[10] = (WGPUBindGroupEntry){ .binding = 10, .textureView = g_3d_slot_nrm_view };
    ge[11] = (WGPUBindGroupEntry){ .binding = 11, .sampler = nh3d_eff_slot_samp(h, 0) };
    ge[12] = (WGPUBindGroupEntry){ .binding = 12, .sampler = nh3d_eff_slot_samp(h, 2) };
    ge[13] = (WGPUBindGroupEntry){ .binding = 13, .sampler = nh3d_eff_slot_samp(h, 3) };
    ge[14] = (WGPUBindGroupEntry){ .binding = 14, .sampler = nh3d_eff_slot_samp(h, 1) };
    ge[15] = (WGPUBindGroupEntry){ .binding = 15, .buffer = g_3d_tuvcub, .offset = 0, .size = 24 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 16;
    int gen2 = nh3d_error_gen();
    g_3d_tbn_uvbg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_tbn_uvbg == NULL || nh3d_error_gen() != gen2) return 0;
    g_3d_tbnuv1_ready = 1;
    return 1;
}

/// Arc C part 15: rebuild the COMPOSED variant's bind group against the NEW
/// shadow view (the resize path's step-2 shape; mirrors nh3d_rebind_uv1 plus
/// binding 15 = the DEDICATED composed UvcU buffer - the contents ride the
/// per-draw upload, so no recapture concern beyond the entry itself). Returns
/// NULL on any precondition failure (the caller's skip condition: a non-live
/// lane keeps its NULL group).
static WGPUBindGroup nh3d_rebind_tbnuv1(const Nh3dHost *h, WGPUTextureView nview) {
    if (!g_3d_tbnuv1_ready || g_3d_tbnuv1_blay == NULL) return NULL;
    if (g_3d_ubuf == NULL || h->atlas_view == NULL || h->sampler == NULL) return NULL;
    if (nview == NULL || g_3d_svsamp == NULL || g_3d_matub == NULL || g_3d_biasub == NULL) return NULL;
    if (g_3d_slot_mr_view == NULL || g_3d_slot_occ_view == NULL || g_3d_slot_emi_view == NULL) return NULL;
    if (g_3d_slot_nrm_view == NULL) return NULL;
    if (g_3d_tuvcub == NULL) return NULL;
    WGPUBindGroupEntry ge[16];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = nview };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = g_3d_svsamp };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .textureView = g_3d_slot_mr_view };
    ge[8] = (WGPUBindGroupEntry){ .binding = 8, .textureView = g_3d_slot_occ_view };
    ge[9] = (WGPUBindGroupEntry){ .binding = 9, .textureView = g_3d_slot_emi_view };
    ge[10] = (WGPUBindGroupEntry){ .binding = 10, .textureView = g_3d_slot_nrm_view };
    ge[11] = (WGPUBindGroupEntry){ .binding = 11, .sampler = nh3d_eff_slot_samp(h, 0) };
    ge[12] = (WGPUBindGroupEntry){ .binding = 12, .sampler = nh3d_eff_slot_samp(h, 2) };
    ge[13] = (WGPUBindGroupEntry){ .binding = 13, .sampler = nh3d_eff_slot_samp(h, 3) };
    ge[14] = (WGPUBindGroupEntry){ .binding = 14, .sampler = nh3d_eff_slot_samp(h, 1) };
    ge[15] = (WGPUBindGroupEntry){ .binding = 15, .buffer = g_3d_tuvcub, .offset = 0, .size = 24 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_tbnuv1_blay; bgd.entries = ge; bgd.entryCount = 16;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Arc C part 15: the COMPOSED-ACTIVE draw path (INTERNAL - reached only from
/// nh3d_draw_mesh_uv1's composed branch). Uploads the stride-60 stream into
/// the dedicated composed vertex buffer + the routing flags (INCLUDING the
/// kind-1 NRM flag in the pad slot) into the composed UvcU uniform and draws
/// through the composed variant: the VP/BiasU/MatU uploads mirror
/// nh3d_draw_mesh_uv1_pbr's shapes EXACTLY (the MatU upload carries the camera
/// extraction + the NRM scale in pad2 - the composed stage CONSUMES it, the
/// tan variant's contract), the pass carries the depth attachment (the probe's
/// panic class), and the knob chain is REPLACED (documented knob exclusion:
/// MRT/USER/cascade/PCF/alpha are IGNORED while the composed consumption runs
/// - the entry serves the material family; further compositions are additive
/// future work, the W4 deferral class the tan/uv1 entries established). Slot 0
/// ONLY (the composed entry has no indexed-slot form - documented).
static int nh3d_draw_mesh_tbn_uv1(const Nh3dHost *h, const float *verts, uint64_t nv,
                                  const uint16_t *idx, uint64_t ni, const float *view_proj,
                                  const float *light, float ambient, int clear_first, int base_on) {
    if (!nh3d_tbnuv1_ensure(h)) return 1;
    wgpuQueueWriteBuffer(h->queue, g_3d_tuvbuf, 0, verts, (size_t)(nv * 60));
    wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx, (size_t)(ni * 2));
    // VP uniform (the 144B lane layout - identical to nh3d_draw_mesh_uv1_pbr).
    float ub[36];
    memcpy(ub, view_proj, 64u);
    float lvp[16];
    nh3d_shadow_viewproj_at(0, lvp);
    memcpy(ub + 16, lvp, 64u);
    ub[32] = light[0]; ub[33] = light[1]; ub[34] = light[2];
    ub[35] = ambient;
    wgpuQueueWriteBuffer(h->queue, g_3d_ubuf, 0, ub, 144u);
    // Camera extraction (the PBR family's documented precondition - a
    // rank-deficient / non-perspective vp fails THIS draw closed).
    float mcam[3] = { 0.0f, 0.0f, 0.0f };
    if (!nh3d_vp_cam(view_proj, mcam)) return 1;
    // BiasU (slot 0's bias - the composed entry is slot-0 only).
    float bu[2];
    bu[0] = g_3d_shl_bias[0];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    // MatU (the shared 64B upload - the SAME order as every other variant;
    // field 7 (@28, the former pad2) carries the NRM scale - CONSUMED by the
    // composed stage's TBN block).
    float mu[16];
    mu[0] = g_3d_mat_alb[0]; mu[1] = g_3d_mat_alb[1]; mu[2] = g_3d_mat_alb[2]; mu[3] = g_3d_mat_alpha;
    mu[4] = g_3d_mat_m;      mu[5] = g_3d_mat_r;      mu[6] = g_3d_mat_occ_strength; mu[7] = g_3d_mat_nrm_scale;
    mu[8] = mcam[0];          mu[9] = mcam[1];          mu[10] = mcam[2];         mu[11] = 0.0f;
    mu[12] = g_3d_mat_em[0]; mu[13] = g_3d_mat_em[1]; mu[14] = g_3d_mat_em[2];   mu[15] = (float)g_3d_mat_unlit;
    wgpuQueueWriteBuffer(h->queue, g_3d_matub, 0, mu, 64u);
    // UvcU (the routing flags - module state, uploaded PER DRAW; the 0.0/1.0
    // encoding matches the WGSL's > 0.5 test exactly; the pad slot @12 carries
    // the kind-1 NRM flag - the composed stage's TBN block consumes it). Arc C
    // part 16: the FIFTH field (@16) carries the base-uv1 signal (the SAME
    // independent-field shape the multi-UV variant uploads). Arc C deepening
    // part 22 (W3 closure): the SIXTH field (@20, base_tex0) joins - the
    // composed variant's pad slot is OCCUPIED by nrm_uv1, so the third-state
    // signal rides a DEDICATED sixth field and the struct/buffer/entry grow
    // 20B -> 24B (the part-16 fifth-field extension pattern verbatim). The
    // gated var-btex sample's else-if arm consumes it (uv0 landing when the
    // base texture exists at texCoord-0).
    float uvc[6];
    uvc[0] = (g_3d_slot_uv1_mr != 0) ? 1.0f : 0.0f;
    uvc[1] = (g_3d_slot_uv1_occ != 0) ? 1.0f : 0.0f;
    uvc[2] = (g_3d_slot_uv1_emi != 0) ? 1.0f : 0.0f;
    uvc[3] = (g_3d_slot_uv1_nrm != 0) ? 1.0f : 0.0f;
    uvc[4] = (base_on != 0) ? 1.0f : 0.0f;
    uvc[5] = (g_3d_base_tex0 != 0) ? 1.0f : 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_tuvcub, 0, uvc, 24u);
    if (clear_first) {
        // The light-target black clear (the nh3d_draw_mesh_uv1_pbr shape verbatim).
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = g_3d_dview;
    dsa.depthLoadOp = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    // THE PASS CARRIES THE DEPTH ATTACHMENT (the probe's panic class: a
    // depth-stated pipeline without the matching attachment aborts at submit).
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe_tbnuv1);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_tbn_uvbg, 0, NULL);
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(ni * 2));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_tuvbuf, 0, (size_t)(nv * 60));
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

// ---- U2 GPU-lane cascaded shadow maps (post-round-109 follow-up) --------------
// See render3d_common.h's cascade section for the full sign-off contract (range
// count, split formula, blend rule + overlap extension, routing metric, bias
// interaction, knob semantics, slot applicability, precedence, cap-bit decision,
// resize extension, neutrality). Additive: the knob selects between pipeline
// variants at draw time (the default variant untouched and its shader module
// never compiled unless the knob is first enabled), the cascade resources are
// created lazily per slot, and every resize/clear extension is gated on cascade
// liveness. Single-threaded-main assumption matches the module. The WGSL below
// was PRE-VERIFIED on macOS arm64 / wgpu-native v29 via a standalone real-Metal
// probe BEFORE wiring (the house abort trap: wgpu-native panics the process on
// WGSL parse errors and native-layer validation errors): module parse, the
// 8-binding layout (two depth textures + comparison sampler + CascU + BiasU),
// the depth-stencil pipeline shape, the bind group, draws through the real
// entries, the per-slot cascade render lifecycle (two band-extended view-projs
// into two targets), per-range readbacks with closed-form oracles, the seam
// crossfade pixel-exactness, and the resize lifecycle (recreate + explicit-view
// rebuild + swap + dependency-order release + staging reset + clear) all
// validate on real Metal (probe record: scripts/host-depth-check.sh header).

// Round-109 cascade WGSL: the round-100 mesh module VERBATIM (same VsIn/VsOut/
// VP structs, same bindings 0-2, same vs_mesh) PLUS a second depth-texture
// binding (binding 4), the CascU uniform (binding 6) and the fs_mesh_cascade
// fragment entry - per-fragment range selection by the light-axis view distance
// with the documented linear crossfade over the overlap band. Kept as a SEPARATE
// source string (not an edit of kMesh3dWgsl) so the DEFAULT pipeline's shader
// module stays byte-identical in source AND creation timing - the cascade module
// compiles lazily only when the knob is first enabled (abort-trap isolation: a
// parse failure here can never take down the default lane - the round-103 PCF
// precedent). The fragment body mirrors the pre-verified probe source EXACTLY
// (the probe's pixel-exact oracle validated every branch on real Metal).
static const char kMesh3dCascadeWgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    // CascU: four plain f32 fields (the FogP/MatU no-padding-trap pattern;
    // offsets 0..12, size 16 - the C-side upload order matches exactly):
    // near/far = the slot's FULL-RANGE view distances (the routing
    // linearization), mid = the split distance, band = the blend-band
    // half-width (all derived from the slot's CURRENT state at upload time).
    "struct CascU { near: f32, far: f32, mid: f32, band: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex0: texture_depth_2d;\n"
    "@group(0) @binding(4) var shadow_tex1: texture_depth_2d;\n"
    "@group(0) @binding(5) var csamp: sampler_comparison;\n"
    "@group(0) @binding(6) var<uniform> casc: CascU;\n"
    "@group(0) @binding(7) var<uniform> biasu: BiasU;\n"
    "@vertex fn vs_mesh(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    return o;\n"
    "}\n"
    // fs_mesh_cascade: the round-100 Phase-C body with the single binary
    // textureSampleCompare replaced by the documented selection + crossfade.
    // vd = near + lsp.z * (far - near) is AFFINE-EXACT under the ortho
    // projection (vp.lvp rides the slot's FULL-RANGE matrix - unchanged from
    // the binary lane), so the routing works for ANY fragment regardless of
    // which band its geometry sits in. The per-range comparison references
    // rz_r convert vd into the RANGE's band-extended NDC-z mapping (range 0
    // spans [near, mid + band], range 1 spans [mid - band, far] - the OVERLAP
    // extension that keeps both maps meaningful across the whole band); the
    // slot's bias shifts each reference uniformly (NDC-z units per range -
    // documented interaction in the header). Outside the band: ONE
    // textureSampleCompare (hard select); inside: BOTH + the linear mix.
    "@fragment fn fs_mesh_cascade(i: VsOut) -> @location(0) vec4f {\n"
    "    let albedo = textureSample(tex, samp, i.uv);\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vp.light), 0.0);\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let vd = casc.near + i.lsp.z * (casc.far - casc.near);\n"
    "    var sh = 0.0;\n"
    "    if (vd < casc.mid - casc.band) {\n"
    "        let rz = (vd - casc.near) / (casc.mid + casc.band - casc.near);\n"
    "        sh = textureSampleCompare(shadow_tex0, csamp, su, rz - biasu.bias);\n"
    "    } else if (vd > casc.mid + casc.band) {\n"
    "        let rz = (vd - (casc.mid - casc.band)) / (casc.far - (casc.mid - casc.band));\n"
    "        sh = textureSampleCompare(shadow_tex1, csamp, su, rz - biasu.bias);\n"
    "    } else {\n"
    "        let t = clamp((vd - (casc.mid - casc.band)) / (2.0 * casc.band), 0.0, 1.0);\n"
    "        let rz0 = (vd - casc.near) / (casc.mid + casc.band - casc.near);\n"
    "        let rz1 = (vd - (casc.mid - casc.band)) / (casc.far - (casc.mid - casc.band));\n"
    "        let s0 = textureSampleCompare(shadow_tex0, csamp, su, rz0 - biasu.bias);\n"
    "        let s1 = textureSampleCompare(shadow_tex1, csamp, su, rz1 - biasu.bias);\n"
    "        sh = s0 + (s1 - s0) * t;\n"
    "    }\n"
    "    let c = albedo.rgb * (vp.ambient + (1.0 - vp.ambient) * lam) * sh;\n"
    "    return vec4f(c, 1.0);\n"
    "}\n";

/// Round 109: the CPU-lane precedent split formula (runtime/shadow_cascade.blood
/// cascade_split_distances, n = 2) ported verbatim: mid = (1-blend)*uniform +
/// blend*log with the endpoints exact by construction; the band half-width =
/// NH3D_CASCADE_BLEND_FRAC * min(span0, span1) (documented pinned constant).
/// Degenerate near == 0: the log term requires near > 0 (the CPU kernel refuses
/// it); the GPU lane DEGRADES to the uniform term only (lg = 0 - graceful, the
/// volume setter's domain allows near == 0; documented deviation). Span safety:
/// far > near (the volume setter's contract) forces mid strictly inside
/// (near, far), so both spans - and the band - are strictly positive and every
/// downstream division is safe.
static void nh3d_cascade_split(float znear, float zfar, float blend, float *mid, float *band) {
    float uni = znear + (zfar - znear) * 0.5f;
    float lg = (znear > 0.0f) ? znear * sqrtf(zfar / znear) : 0.0f;
    float m = uni + (lg - uni) * blend;
    float s0 = m - znear;
    float s1 = zfar - m;
    float mn = (s0 < s1) ? s0 : s1;
    *mid = m;
    *band = NH3D_CASCADE_BLEND_FRAC * mn;
}

/// Round 109: fill cu[4] = {near, far, mid, band} from the slot's CURRENT state
/// (the split derived at call time - one source of truth). Defined HERE (after
/// the late-declared g_3d_shl_near/far volume state) so the draw branch reaches
/// it through the forward declaration at the file's top - the house pattern for
/// the draw path's access to slot state (nh3d_shadow_viewproj_at's shape).
static void nh3d_cascade_params_at(int slot, float *cu) {
    float mid, band;
    nh3d_cascade_split(g_3d_shl_near[slot], g_3d_shl_far[slot],
                       g_3d_shl_casc_blend[slot], &mid, &band);
    cu[0] = g_3d_shl_near[slot];
    cu[1] = g_3d_shl_far[slot];
    cu[2] = mid;
    cu[3] = band;
}

/// Round 109: the BAND view-proj builder - the SAME eye/basis/half as the
/// slot's main matrix (nh3d_shadow_viewproj_at reads the same state), with the
/// ortho z-range parameterized to [zn, zf] mapped to NDC-z [0, 1] (WebGPU-style,
/// matching the depth format's stored range). The cascade render pass uses it
/// twice per slot: range 0 with [near, mid + band] and range 1 with
/// [mid - band, far] (the OVERLAP extension). Duplicated rather than refactored
/// out of nh3d_shadow_viewproj_at (additive-only discipline - the existing
/// builder stays untouched; the basis math is the verified look_at * ortho
/// product).
static void nh3d_shadow_band_viewproj_at(int slot, float zn, float zf, float *out) {
    float L[3], f[3], s[3], u[3], eye[3], V[16], P[16];
    nh3d_v3norm(g_3d_shl_light[slot], L);
    eye[0] = L[0] * g_3d_shl_eye[slot];
    eye[1] = L[1] * g_3d_shl_eye[slot];
    eye[2] = L[2] * g_3d_shl_eye[slot];
    f[0] = -L[0]; f[1] = -L[1]; f[2] = -L[2];
    float up[3] = { 0.0f, 1.0f, 0.0f };
    nh3d_v3cross(f, up, s);
    nh3d_v3norm(s, s);
    nh3d_v3cross(s, f, u);
    V[0] = s[0]; V[1] = u[0]; V[2] = -f[0]; V[3] = 0.0f;
    V[4] = s[1]; V[5] = u[1]; V[6] = -f[1]; V[7] = 0.0f;
    V[8] = s[2]; V[9] = u[2]; V[10] = -f[2]; V[11] = 0.0f;
    V[12] = -nh3d_v3dot(s, eye); V[13] = -nh3d_v3dot(u, eye); V[14] = nh3d_v3dot(f, eye); V[15] = 1.0f;
    memset(P, 0, 16 * sizeof(float));
    P[0] = 1.0f / g_3d_shl_half[slot];
    P[5] = 1.0f / g_3d_shl_half[slot];
    P[10] = -1.0f / (zf - zn);
    P[14] = -zn / (zf - zn);
    P[15] = 1.0f;
    nh3d_m4mul(P, V, out);
}

/// Round 109: lazy one-time setup of ONE slot's cascade resource set (atomic
/// all-or-nothing: TWO Depth32Float textures + views at the CURRENT shared
/// resolution, creation-time all-lit clears, DEDICATED 64B lvp uniforms + render
/// bind groups on the SHARED fragment-less pipeline layout g_3d_sh_rlay).
/// ISOLATION (the R98/R103/R108 precedent): a creation failure is remembered in
/// g_3d_casc_failed[slot] (no retry-spam) and fails closed WITHIN the calling
/// entry - the slot's main-texture lane and every other slot are untouched.
/// PRECONDITION: the slot's core is live (slot 0: g_3d_sh_ready; slot 1:
/// g_3d_sh1_ready) so the shared pipeline/sampler/layout exist; called ONLY
/// from the indexed cascade entries and the cascade draw branch. The core never
/// re-enters this function (no recursion).
static int nh3d_shadow_ensure_cascade(const Nh3dHost *h, int slot) {
    if (g_3d_casc_ready[slot]) return 1;
    if (g_3d_casc_failed[slot]) return 0;
    if (slot == 0) {
        if (!g_3d_sh_ready || g_3d_shpipe == NULL || g_3d_svsamp == NULL || g_3d_sh_rlay == NULL) return 0;
    } else {
        if (!g_3d_sh1_ready || g_3d_shpipe == NULL || g_3d_svsamp == NULL || g_3d_sh_rlay == NULL) return 0;
    }
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    // Same extent source as the slot's main texture (the SHARED resolution
    // state) and the SAME format+usage triple (the cap-bit decision: no new
    // SHAPE - verified on real Metal by the pre-verification probe).
    td.size = (WGPUExtent3D){ .width = g_3d_sh_res, .height = g_3d_sh_res, .depthOrArrayLayers = 1 };
    td.format = WGPUTextureFormat_Depth32Float;
    td.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_TextureBinding | WGPUTextureUsage_CopySrc;
    int ok = 1;
    for (int r = 0; r < NH3D_CASCADE_RANGES && ok; r++) {
        g_3d_shtexc[slot][r] = wgpuDeviceCreateTexture(h->device, &td);
        if (g_3d_shtexc[slot][r] == NULL) { ok = 0; break; }
        g_3d_shviewc[slot][r] = wgpuTextureCreateView(g_3d_shtexc[slot][r], NULL);
        if (g_3d_shviewc[slot][r] == NULL) { ok = 0; break; }
        // Creation-time all-lit clear (mirrors the slot core's policy exactly -
        // a never-rendered cascade reads fully LIT).
        if (nh3d_clear_depth_view(h, g_3d_shviewc[slot][r]) != 0) { ok = 0; break; }
        WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
        bd.size = 64;
        bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
        g_3d_shubc[slot][r] = wgpuDeviceCreateBuffer(h->device, &bd);
        if (g_3d_shubc[slot][r] == NULL) { ok = 0; break; }
        WGPUBindGroupEntry ge = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_shubc[slot][r], .offset = 0, .size = 64 };
        WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
        bgd.layout = g_3d_sh_rlay; bgd.entries = &ge; bgd.entryCount = 1;
        g_3d_shbgc[slot][r] = wgpuDeviceCreateBindGroup(h->device, &bgd);
        if (g_3d_shbgc[slot][r] == NULL) { ok = 0; break; }
    }
    if (!ok) {
        // Rollback the partial set (dependency order: bind groups -> views ->
        // destroy+release textures); the sticky flag remembers the failure.
        for (int r = 0; r < NH3D_CASCADE_RANGES; r++) {
            if (g_3d_shbgc[slot][r] != NULL) { wgpuBindGroupRelease(g_3d_shbgc[slot][r]); g_3d_shbgc[slot][r] = NULL; }
            if (g_3d_shubc[slot][r] != NULL) { wgpuBufferDestroy(g_3d_shubc[slot][r]); wgpuBufferRelease(g_3d_shubc[slot][r]); g_3d_shubc[slot][r] = NULL; }
            if (g_3d_shviewc[slot][r] != NULL) { wgpuTextureViewRelease(g_3d_shviewc[slot][r]); g_3d_shviewc[slot][r] = NULL; }
            if (g_3d_shtexc[slot][r] != NULL) { wgpuTextureDestroy(g_3d_shtexc[slot][r]); wgpuTextureRelease(g_3d_shtexc[slot][r]); g_3d_shtexc[slot][r] = NULL; }
        }
        g_3d_casc_failed[slot] = 1;
        return 0;
    }
    g_3d_casc_ready[slot] = 1;
    return 1;
}

/// Round 109: lazy one-time setup of the cascade DRAW pipeline variant (16-byte
/// CascU uniform buffer, 8-binding layout - bindings 0-2 MIRROR the main
/// pipeline's, binding 3 the slot's range-0 view, binding 4 the range-1 view,
/// binding 5 the shared Less comparison sampler, binding 6 the CascU uniform,
/// binding 7 the shared BiasU uniform - plus pipeline layout, shader module from
/// kMesh3dCascadeWgsl, render pipeline with the fs_mesh_cascade fragment entry,
/// and the slot-0 bind group g_3d_cbgb capturing slot 0's two cascade views).
/// Mirrors nh3d_pcf_ensure's shape; idempotent; g_3d_casc_ready (the GLOBAL
/// flag - distinct from the per-slot g_3d_casc_ready[] arrays above) is set LAST
/// so a partial failure can never expose a half-built state. PRECONDITION:
/// nh3d_ensure(h) succeeded AND slot 0's cascade resources exist (the bind group
/// binds them). Called ONLY from the cascade draw branch - the default path
/// never reaches it (and the cascade shader module is NEVER compiled unless the
/// knob is first enabled - the round-103 variant-isolation precedent).
static int nh3d_casc_ensure(const Nh3dHost *h) {
    if (g_3d_cascpipe_ready) return 1;
    if (!nh3d_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_ubuf == NULL || g_3d_svsamp == NULL || g_3d_biasub == NULL) return 0;
    if (!nh3d_shadow_ensure_cascade(h, 0)) return 0;
    if (g_3d_shviewc[0][0] == NULL || g_3d_shviewc[0][1] == NULL) return 0;
    // CascU uniform buffer (16B: four plain f32 fields - no padding trap).
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = 16;
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_cascub = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_cascub == NULL) return 0;
    // Bind group layout: bindings 0-2 mirror the main pipeline's entries
    // (binding 0 keeps Vertex|Fragment because vs_mesh reads the VP uniform),
    // bindings 3/4 the two cascade depth textures, binding 5 the comparison
    // sampler, bindings 6/7 the CascU/BiasU uniforms (fragment-only).
    WGPUBindGroupLayoutEntry be[8];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    be[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[4] = (WGPUBindGroupLayoutEntry){ .binding = 4, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    be[5] = (WGPUBindGroupLayoutEntry){ .binding = 5, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    be[6] = (WGPUBindGroupLayoutEntry){ .binding = 6, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[7] = (WGPUBindGroupLayoutEntry){ .binding = 7, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 8;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
    // Store the layout for the resize path's bind-group rebuild (g_3d_cbgb
    // captures BOTH slot-0 cascade views - sites 11/12 of the twelve-site audit).
    g_3d_casc_blay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv3(kMesh3dCascadeWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL) return 0;
    // Vertex state: IDENTICAL to the main pipeline (stride 32, three attributes
    // - vs_mesh is verbatim from kMesh3dWgsl).
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    // BGRA8Unorm matches the scene target on all current hosts (same convention
    // as the main/PCF/PBR pipelines).
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_mesh_cascade");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-cascade");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    // Depth-stencil state: IDENTICAL to the main pipeline (the cascade variant
    // draws through the SAME pass shape with the SAME depth attachment).
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    g_3d_pipe_casc = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (g_3d_pipe_casc == NULL) return 0;
    // Bind group: bindings 0-2 bind the SAME core resources as the main
    // pipeline's g_3d_bg (same offsets/sizes), bindings 3/4 slot 0's two
    // cascade views, binding 5 the shared comparison sampler, binding 6 the
    // CascU uniform, binding 7 the shared BiasU uniform.
    WGPUBindGroupEntry ge[8];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };  // part 13: effective atlas sampler
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = g_3d_shviewc[0][0] };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .textureView = g_3d_shviewc[0][1] };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .sampler = g_3d_svsamp };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_cascub, .offset = 0, .size = 16 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 8;
    g_3d_cbgb = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_cbgb == NULL) return 0;
    g_3d_cascpipe_ready = 1;
    return 1;
}

/// Post-round-104 pattern: rebuild the CASCADE draw bind group capturing `v0`
/// and `v1` (the NEW cascade views passed EXPLICITLY - see nh3d_rebind_main's
/// note; the caller swaps the globals only AFTER every rebuild succeeds, so
/// reading the un-swapped globals here would capture the OLD views - the
/// stale-handle trap family this design exists to avoid). Mirrors
/// nh3d_casc_ensure's ge[8] exactly. Used by the resize path (sites 11/12) and
/// by the slot-1 cascade draw branch (lazy dedicated group).
static WGPUBindGroup nh3d_rebind_casc(const Nh3dHost *h, WGPUTextureView v0, WGPUTextureView v1) {
    if (!g_3d_cascpipe_ready || g_3d_casc_blay == NULL) return NULL;
    if (g_3d_ubuf == NULL || h->atlas_view == NULL || h->sampler == NULL) return NULL;
    if (v0 == NULL || v1 == NULL || g_3d_svsamp == NULL || g_3d_cascub == NULL || g_3d_biasub == NULL) return NULL;
    WGPUBindGroupEntry ge[8];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 144 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = nh3d_eff_samp(h) };  // part 13: effective atlas sampler
    ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = v0 };
    ge[4] = (WGPUBindGroupEntry){ .binding = 4, .textureView = v1 };
    ge[5] = (WGPUBindGroupEntry){ .binding = 5, .sampler = g_3d_svsamp };
    ge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = g_3d_cascub, .offset = 0, .size = 16 };
    ge[7] = (WGPUBindGroupEntry){ .binding = 7, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_3d_casc_blay; bgd.entries = ge; bgd.entryCount = 8;
    return wgpuDeviceCreateBindGroup(h->device, &bgd);
}

/// Round 109: lazy one-time setup of a slot's cascade readback staging buffer
/// (MAP_READ|COPY_DST, sized from the SHADOW texture's dimensions with
/// bytesPerRow rounded up to NH3D_COPY_BYTES_PER_ROW_ALIGN). Mirrors
/// nh3d_shr_ensure_at exactly; idempotent; the ready flag set LAST. The buffer
/// is reused SEQUENTIALLY across the slot's ranges (safe: the readback is
/// synchronous within its call, single-threaded-main); the resize path resets
/// both cascade staging lanes.
static int nh3d_shrc_ensure_at(const Nh3dHost *h, int slot) {
    if (g_3d_shrc_ready[slot]) return 1;
    if (!nh3d_shadow_ensure_cascade(h, slot)) return 0;
    uint32_t bpr = ((g_3d_sh_res * 4u + NH3D_COPY_BYTES_PER_ROW_ALIGN - 1u) / NH3D_COPY_BYTES_PER_ROW_ALIGN) * NH3D_COPY_BYTES_PER_ROW_ALIGN;
    uint64_t size = (uint64_t)bpr * (uint64_t)g_3d_sh_res;
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = size;
    bd.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_MapRead;
    g_3d_shrcb[slot] = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_shrcb[slot] == NULL) return 0;
    g_3d_shrc_bpr[slot] = bpr;
    g_3d_shrc_size[slot] = size;
    g_3d_shrc_ready[slot] = 1;
    return 1;
}

int nh3d_shadow_set_cascade(const Nh3dHost *h, int enabled, float blend) {
    // Round 108 pattern: the slot-0 wrapper over nh3d_shadow_set_cascade_at
    // (byte-neutral for every existing consumer).
    return nh3d_shadow_set_cascade_at(h, enabled, blend, 0);
}

/// Round 109 (post-round-108): configure the GPU-lane CASCADE knob of ONE slot.
/// Identical contract to nh3d_shadow_set_cascade except the slot parameter (see
/// the header's cascade section for the full semantics: per-slot state, split
/// derived from the slot's CURRENT volume at use time, NO invalidation clear on
/// success - consumption knob, the PCF precedent). Fail-closed validation
/// BEFORE any state mutation or GPU work: a refusal leaves the module state
/// byte-identical and touches no resource (the check script's section S proves
/// this element-wise). Ordering note: the domain comparisons refuse NaN closed
/// (a NaN comparison is false) alongside the explicit isfinite guard.
int nh3d_shadow_set_cascade_at(const Nh3dHost *h, int enabled, float blend, int slot) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    // Slot validation BEFORE any mutation (fail closed, the R108 convention).
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    if (enabled != 0 && enabled != 1) return 1;
    if (!isfinite(blend) || blend < 0.0f || blend > 1.0f) return 1;
    g_3d_shl_casc_on[slot] = enabled;
    g_3d_shl_casc_blend[slot] = blend;
    // NO invalidation clear (documented contrast with the light/volume setters):
    // the knob changes how the shadow maps are CONSUMED, not their contents -
    // the cascade textures are created all-lit and the light/volume/eye/res
    // setters extend THEIR clears to live cascade textures (the extended
    // invalidation policy in nh3d_shadow_clear_slot).
    return 0;
}

int nh3d_shadow_cascade_render(const Nh3dHost *h, const float *verts, uint64_t nv,
                               const uint16_t *idx, uint64_t ni,
                               const uint64_t *vert_off, const uint64_t *vert_n,
                               const uint64_t *idx_off, const uint64_t *idx_n,
                               uint64_t nmesh, int clear_first) {
    // Round 108 pattern: the slot-0 wrapper over nh3d_shadow_cascade_render_at.
    return nh3d_shadow_cascade_render_at(h, verts, nv, idx, ni, vert_off, vert_n,
                                         idx_off, idx_n, nmesh, clear_first, 0);
}

/// Round 109 (post-round-108): render the mesh-list streams into ONE slot's TWO
/// cascade targets. Identical descriptor + fail-closed validation contract to
/// nh3d_shadow_render_at (including the slot parameter and the 0-based-relative
/// index contract); the light view-projs come from the NAMED slot's state via
/// the band builder (callers never build them); the split derives from the
/// slot's CURRENT near/far + blend at call time. Each range's pass is a separate
/// depth-only submit through the SHARED fragment-less pipeline with the range's
/// DEDICATED uniform + render bind group; `clear_first` applies to the FIRST
/// mesh of EACH range (each target clears independently). Returns 0 when all
/// meshes rendered into all ranges, 1 on first failure or unready host.
int nh3d_shadow_cascade_render_at(const Nh3dHost *h, const float *verts, uint64_t nv,
                                  const uint16_t *idx, uint64_t ni,
                                  const uint64_t *vert_off, const uint64_t *vert_n,
                                  const uint64_t *idx_off, const uint64_t *idx_n,
                                  uint64_t nmesh, int clear_first, int slot) {
    // Fail-closed descriptor validation BEFORE any GPU work (identical checks
    // to nh3d_shadow_render_at; subtraction guards run only after offset <=
    // length checks, so no underflow).
    if (h == NULL || verts == NULL || idx == NULL) return 1;
    if (vert_off == NULL || vert_n == NULL || idx_off == NULL || idx_n == NULL) return 1;
    if (nmesh == 0 || nmesh > NH3D_MAX_LIST_MESHES) return 1;
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    uint64_t i = 0;
    while (i < nmesh) {
        if (vert_n[i] == 0 || vert_n[i] > MESH3D_MAX_VERTS) return 1;
        if (vert_off[i] > nv || vert_n[i] > nv - vert_off[i]) return 1;
        if (idx_n[i] == 0 || idx_n[i] > MESH3D_MAX_IDX) return 1;
        if (idx_off[i] > ni || idx_n[i] > ni - idx_off[i]) return 1;
        i = i + 1;
    }
    if (!nh3d_ensure(h)) return 1;
    if (slot == 0) {
        if (!nh3d_shadow_ensure(h)) return 1;
    } else {
        if (!nh3d_shadow_ensure_slot1(h)) return 1;
    }
    if (!nh3d_shadow_ensure_cascade(h, slot)) return 1;
    // The split derives from the slot's CURRENT state at call time (one source
    // of truth - a later volume set retunes it automatically).
    float mid, band;
    nh3d_cascade_split(g_3d_shl_near[slot], g_3d_shl_far[slot],
                       g_3d_shl_casc_blend[slot], &mid, &band);
    // Range 0: [near, mid + band]; range 1: [mid - band, far] (the OVERLAP
    // extension - both maps cover the whole blend band).
    float rzn[NH3D_CASCADE_RANGES], rzf[NH3D_CASCADE_RANGES];
    rzn[0] = g_3d_shl_near[slot];
    rzf[0] = mid + band;
    rzn[1] = mid - band;
    rzf[1] = g_3d_shl_far[slot];
    for (int r = 0; r < NH3D_CASCADE_RANGES; r++) {
        float vp[16];
        nh3d_shadow_band_viewproj_at(slot, rzn[r], rzf[r], vp);
        // Written once per range; identical for every mesh. The DEDICATED
        // per-range uniform (the R103 cross-lane-reuse lesson).
        wgpuQueueWriteBuffer(h->queue, g_3d_shubc[slot][r], 0, vp, 64u);
        i = 0;
        while (i < nmesh) {
            wgpuQueueWriteBuffer(h->queue, g_3d_vbuf, 0, verts + vert_off[i] * 8, (size_t)(vert_n[i] * 32));
            wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx + idx_off[i], (size_t)(idx_n[i] * 2));
            WGPULoadOp dlop = (i == 0 && clear_first) ? WGPULoadOp_Clear : WGPULoadOp_Load;
            WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
            WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
            WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
            dsa.view = g_3d_shviewc[slot][r];
            dsa.depthLoadOp = dlop;
            dsa.depthStoreOp = WGPUStoreOp_Store;
            dsa.depthClearValue = 1.0f;
            WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
            rpd.colorAttachmentCount = 0;      // depth-only pass (verified shape)
            rpd.colorAttachments = NULL;
            rpd.depthStencilAttachment = &dsa;
            WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
            wgpuRenderPassEncoderSetPipeline(rp, g_3d_shpipe);
            wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_shbgc[slot][r], 0, NULL);
            wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(idx_n[i] * 2));
            wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_vbuf, 0, (size_t)(vert_n[i] * 32));
            wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)idx_n[i], 1, 0, 0, 0);
            wgpuRenderPassEncoderEnd(rp);
            WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
            WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
            wgpuQueueSubmit(h->queue, 1, &cmd);
            i = i + 1;
        }
    }
    return 0;
}

int nh3d_shadow_cascade_readback(const Nh3dHost *h, float *out, uint64_t max_samples,
                                 int range) {
    // Round 108 pattern: the slot-0 wrapper over nh3d_shadow_cascade_readback_at.
    return nh3d_shadow_cascade_readback_at(h, out, max_samples, 0, range);
}

/// Round 109 (post-round-108): exact f32 depth readback of ONE slot's cascade
/// range texture. Identical contract to nh3d_shadow_readback_at (COUNT form;
/// 0 = refusal/failure - treat 0 as closed) EXCEPT the `range` parameter (0..
/// NH3D_CASCADE_RANGES-1; out-of-range refused closed with the COUNT form's 0,
/// no mutation) and the depths are NDC-z under the RANGE's band-extended
/// mapping. The slot's cascade staging buffer is DEDICATED and reused
/// sequentially across ranges (synchronous readback, single-threaded-main);
/// the resize path resets both cascade staging lanes.
int nh3d_shadow_cascade_readback_at(const Nh3dHost *h, float *out, uint64_t max_samples,
                                    int slot, int range) {
    // Fail-closed refusals BEFORE any GPU work (same forms as
    // nh3d_shadow_readback_at; return form: 0 = failure/refusal, positive =
    // samples written).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 0;
    if (out == NULL || max_samples == 0) return 0;
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 0;
    if (range < 0 || range >= NH3D_CASCADE_RANGES) return 0;
    uint64_t total = (uint64_t)g_3d_sh_res * (uint64_t)g_3d_sh_res;
    if (total > 0x7FFFFFFFu) return 0;
    if (slot == 0) {
        if (!nh3d_shadow_ensure(h)) return 0;
    } else {
        if (!nh3d_ensure(h)) return 0;
        if (!nh3d_shadow_ensure_slot1(h)) return 0;
    }
    if (!nh3d_shrc_ensure_at(h, slot)) return 0;
    WGPUTexture stex = g_3d_shtexc[slot][range];
    WGPUBuffer srb = g_3d_shrcb[slot];
    uint32_t sbpr = g_3d_shrc_bpr[slot];
    uint64_t ssize = g_3d_shrc_size[slot];
    uint64_t n = max_samples < total ? max_samples : total;
    // COPY GEOMETRY: always the FULL range texture (mip 0, origin 0, default
    // aspect, full extent), row-major into the staging buffer with the
    // 256-aligned bytesPerRow computed at ensure time. max_samples only
    // truncates what is exposed below.
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 0;
    WGPUTexelCopyTextureInfo src = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
    src.texture = stex;
    src.mipLevel = 0;
    src.origin = (WGPUOrigin3D){ 0, 0, 0 };
    WGPUTexelCopyBufferInfo dst = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
    dst.buffer = srb;
    dst.layout.offset = 0;
    dst.layout.bytesPerRow = sbpr;
    dst.layout.rowsPerImage = g_3d_sh_res;
    WGPUExtent3D extent = { .width = g_3d_sh_res, .height = g_3d_sh_res, .depthOrArrayLayers = 1 };
    wgpuCommandEncoderCopyTextureToBuffer(enc, &src, &dst, &extent);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    if (cmd == NULL) return 0;
    wgpuQueueSubmit(h->queue, 1, &cmd);
    // MAP AFTER SUBMIT + one blocking DevicePoll resolving copy AND map (the
    // R99 ordering; both abort-trap classes avoided by construction).
    WGPUBufferMapCallbackInfo mi = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
    mi.mode = WGPUCallbackMode_AllowSpontaneous;
    mi.callback = nh3d_dmap_cb;
    wgpuBufferMapAsync(srb, WGPUMapMode_Read, 0, (size_t)ssize, mi);
    wgpuDevicePoll(h->device, WGPU_TRUE, NULL);
    const float *mapped = (const float *)wgpuBufferGetMappedRange(srb, 0, (size_t)ssize);
    if (mapped == NULL) { wgpuBufferUnmap(srb); return 0; }
    memcpy(out, mapped, (size_t)n * sizeof(float));
    wgpuBufferUnmap(srb);
    return (int)n;
}
// ---- Arc C: user-editable fragment shaders ----------------------------------
// See render3d_common.h's Arc C section for the FULL contract record
// (conventions table, failure contract, precedence, bind-group sharing). The
// mechanism underpinning the fail-closed compile: the Phase-0 probe (real
// Metal, vendored wgpu-native v29) found that v29 routes uncaptured errors
// through the DEVICE's uncapturedErrorCallbackInfo slot (Path A - capturable;
// aborts without a callback) while failed creations may return NON-NULL
// handles, and that using a failed handle aborts at submit via a direct FFI
// panic (Path B - never capturable). The hosts install nh3d_device_error_cb;
// this lane gates every creation call on the nh3d_error_gen() counter delta
// and NEVER uses a handle from a dirty window (releasing failed handles is
// probe-verified safe).

// The FIXED prelude (documented conventions): the main pipeline's vertex
// stage + binding table VERBATIM (kMesh3dWgsl minus fs_mesh). The user's
// registered source appends after this (nh3d_user_ensure concatenates with a
// newline separator) and supplies @fragment fn fs_user(i: VsOut) ->
// @location(0) vec4f. Keeping the prelude C-side (not user-writable) is what
// makes the stride-32 vertex convention mechanically guaranteed instead of
// documentation-only.
static const char kUserShaderPrelude[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f, @location(2) lsp: vec4f };\n"
    "struct VP { m: mat4x4f, lvp: mat4x4f, light: vec3f, ambient: f32 };\n"
    "struct BiasU { bias: f32 };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(4) var csamp: sampler_comparison;\n"
    "@group(0) @binding(5) var<uniform> biasu: BiasU;\n"
    "@vertex fn vs_mesh(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    o.lsp = vp.lvp * vec4f(i.pos, 1.0);\n"
    "    return o;\n"
    "}\n";

// (Module state lives with the other g_3d_* state near the top of this file -
// g_3d_user_on / g_3d_user_src / g_3d_user_src_len / g_3d_user_ready /
// g_3d_user_failed / g_3d_pipe_user - because nh3d_draw_mesh_slot reads it.)

/// Arc C: the gated lazy compile (INTERNAL). Builds the combined source
/// (prelude + user fragment), creates the shader module + render pipeline
/// through the error-counter gate, and stores the result. Idempotent; returns
/// 0 on refusal/failure (caller fails closed - the draw refuses, rc 1) or
/// when the lane is latched-failed for the current registration. g_3d_user_ready
/// is set LAST so a partial failure can never expose a half-built state.
/// PRECONDITION: nh3d_ensure(h) succeeded (the shared bind group binds the
/// core resources nh3d_ensure created). Called ONLY from nh3d_draw_mesh_slot
/// when the user knob is ON - the default path never reaches it.
static int nh3d_user_ensure(const Nh3dHost *h) {
    if (g_3d_user_ready) return 1;
    if (g_3d_user_failed) return 0;   // latch: one diagnostic per registration
    if (!nh3d_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_ubuf == NULL || g_3d_shview == NULL || g_3d_svsamp == NULL) return 0;
    if (g_3d_user_src == NULL || g_3d_user_src_len == 0) return 0;
    // Combined source: prelude + '\n' + user fragment (heap buffer; the FFI
    // length form is authoritative - naga receives data+len explicitly).
    size_t plen = strlen(kUserShaderPrelude);
    size_t clen = plen + 1 + (size_t)g_3d_user_src_len;
    char *combined = (char *)malloc(clen + 1);
    if (combined == NULL) return 0;
    memcpy(combined, kUserShaderPrelude, plen);
    combined[plen] = '\n';
    memcpy(combined + plen + 1, g_3d_user_src, (size_t)g_3d_user_src_len);
    combined[clen] = '\0';
    // GATED module creation (the Phase-0 contract: v29 may return NON-NULL
    // even on failure - the counter delta is the fail-closed signal; a dirty
    // window releases the handle - probe-verified safe - and fails closed).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = combined;
    wsl.code.length = clen;
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-user-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        free(combined);
        // LATCH (documented contract): the compile of THIS registration failed
        // - no per-frame retry churn (one diagnostic per bad registration,
        // the flood-bounding policy); a successful set_user_shader resets it.
        g_3d_user_failed = 1;
        return 0;
    }
    // Pipeline layout: wraps the SHARED main bind-group layout (g_3d_main_blay
    // - the prelude's binding table IS the main layout by construction; a
    // dedicated pipeline-layout object wraps the shared layout object, which
    // is legal WebGPU - the BiasU-shared-buffer precedent extends to layouts).
    // Layout creation is CPU-side descriptor validation (fixed valid entries):
    // a NULL return is a device-loss class failure, checked without a gate.
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &g_3d_main_blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    if (play == NULL) {
        wgpuShaderModuleRelease(mod);
        free(combined);
        return 0;
    }
    // GATED pipeline creation. Shape IDENTICAL to the main pipeline (stride-32
    // vertex state with the three standing attributes, vs_mesh/fs_user
    // entries, BGRA8Unorm color target, Depth32Float depth-stencil Less +
    // write + stencil disabled, Back cull / CCW front face) - the user
    // variant draws through the SAME pass shape with the SAME attachments.
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3(NH3D_USER_FS_ENTRY);
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-user");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod);
        free(combined);
        // LATCH (same policy as the module gate above).
        g_3d_user_failed = 1;
        return 0;
    }
    // Clean window: the pipeline holds its own module reference - release our
    // handle (the module stays alive through the pipeline).
    wgpuShaderModuleRelease(mod);
    free(combined);
    g_3d_pipe_user = pipe;
    g_3d_user_ready = 1;   // set LAST (the half-built-state discipline)
    return 1;
}

int nh3d_set_user_shader(const Nh3dHost *h, const char *src, uint64_t len) {
    // Fail-closed validation BEFORE any state mutation or GPU work (house
    // setter convention): NULL host/device/queue, NULL src, empty source, or
    // over-cap source -> rc 1 with NO mutation (the previous registration and
    // its compiled variant stay intact). The allocation happens FIRST so an
    // allocation failure also fails closed with no mutation. On success the
    // old source is replaced, its compiled variant released (the R105 release
    // discipline; the SHARED bind groups are NOT touched - the user lane owns
    // only module+pipeline), and the compile latch resets. NO GPU work here
    // (the compile is lazy - a syntactically invalid source registers rc 0 and
    // fails the first enabled DRAW closed instead; documented contract).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (src == NULL || len == 0) return 1;
    if (len > NH3D_USER_SHADER_MAX) return 1;
    char *copy = (char *)malloc((size_t)len + 1);
    if (copy == NULL) return 1;
    memcpy(copy, src, (size_t)len);
    // NUL-termination convenience (the length form is authoritative; naga
    // receives data+len explicitly in nh3d_user_ensure).
    copy[len] = '\0';
    free(g_3d_user_src);
    g_3d_user_src = copy;
    g_3d_user_src_len = len;
    if (g_3d_pipe_user != NULL) {
        wgpuRenderPipelineRelease(g_3d_pipe_user);
        g_3d_pipe_user = NULL;
    }
    g_3d_user_ready = 0;
    g_3d_user_failed = 0;   // a new registration retries (latch covers ONE source)
    // Arc C part 21: the USER+uv1 lane's compiled variant embeds THIS source
    // too (the extended prelude + the user fragment), so it releases + resets
    // alongside the plain lane (the same R105 release discipline; the DEDICATED
    // bind group releases too - its rebuild paths skip on the ready flag, and
    // the next enabled draw's ensure recreates module+pipeline+group as one
    // unit; the layout object g_3d_useruv1_blay is source-INDEPENDENT and
    // stays). The invariant "bg != NULL implies ready" survives the reset.
    if (g_3d_pipe_user_uv1 != NULL) {
        wgpuRenderPipelineRelease(g_3d_pipe_user_uv1);
        g_3d_pipe_user_uv1 = NULL;
    }
    if (g_3d_useruv1_bg != NULL) {
        wgpuBindGroupRelease(g_3d_useruv1_bg);
        g_3d_useruv1_bg = NULL;
    }
    g_3d_user_uv1_ready = 0;
    g_3d_user_uv1_failed = 0;
    return 0;
}

int nh3d_use_user_shader(const Nh3dHost *h, int enabled) {
    // Fail-closed validation BEFORE any mutation: NULL host/device/queue, or
    // enabled outside {0, 1} -> rc 1 with NO mutation (the nh3d_shadow_set_pcf
    // convention). NO GPU work and NO invalidation clear here (consumption,
    // not contents - the R103/R104 rationale; the compile happens at the
    // first enabled draw). DEFAULT OFF = byte-identical for consumers that
    // never call this.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (enabled != 0 && enabled != 1) return 1;
    g_3d_user_on = enabled;
    return 0;
}

// ---- Arc C deepening: multiple render targets (MRT) --------------------------
// See render3d_common.h's MRT section for the FULL contract record (the
// Phase-0 probe findings - the naga v29 struct-return shape, per-attachment
// blend verification, the composition evidence; conventions table; precedence;
// failure contract; cap-bit decision). The mechanism underpinning the
// fail-closed creation is the R117 Phase-0 surface verbatim: the device error
// callback captures Path-A errors; every creation window below is gated on the
// nh3d_error_gen() counter delta; handles from a dirty window are released +
// NEVER used (using one aborts at submit via Path B).

// The MRT fragment stage (documented conventions). REUSES kUserShaderPrelude
// VERBATIM as its prelude (the main pipeline's vs_mesh + the six-binding
// table - lane-agnostic content despite the name; single source of truth for
// the vertex convention across the user + MRT lanes). The target-0 computation
// REPLICATES fs_mesh VERBATIM (albedo sample + Lambert + shadow-factor
// multiply with the shared BiasU) so target 0's content is byte-identical to
// the binary variant's output for the same scene (the neutrality-within-MRT
// oracle). Target 1 = the normal-debug auxiliary view (raw normal components;
// the UNORM domain clamps negatives - documented limitation). The STRUCT-RETURN
// shape is the naga v29-verified MRT form (the comma-separated multi-value
// return syntax is NOT implemented in naga v29 - Phase-0 probe finding).
static const char kMrtFsWgsl[] =
    "struct FragOut { @location(0) c0: vec4f, @location(1) c1: vec4f };\n"
    "@fragment fn fs_mrt(i: VsOut) -> FragOut {\n"
    "    var o: FragOut;\n"
    "    let albedo = textureSample(tex, samp, i.uv);\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vp.light), 0.0);\n"
    "    let su = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, su, i.lsp.z - biasu.bias);\n"
    "    let c = albedo.rgb * (vp.ambient + (1.0 - vp.ambient) * lam) * sh;\n"
    "    o.c0 = vec4f(c, 1.0);\n"
    "    o.c1 = vec4f(i.nrm, 1.0);\n"
    "    return o;\n"
    "}\n";

/// Arc C MRT: the gated lazy creation (INTERNAL). Creates the auxiliary
/// texture + view (the g_3d_depth lifecycle pattern: once, from the init-fixed
/// dimensions), the shader module (prelude + kMrtFsWgsl), and the two-target
/// render pipeline - each GPU creation wrapped in the error-counter gate
/// (the R117 contract: v29 may return NON-NULL handles even on failure; a
/// dirty window releases the handle - probe-verified safe - and fails closed).
/// Idempotent; returns 0 on refusal/failure (caller fails closed - the draw
/// refuses, rc 1) or when the lane is latched-failed. g_3d_mrt_ready is set
/// LAST so a partial failure can never expose a half-built state.
/// PRECONDITION: nh3d_ensure(h) succeeded (the shared bind group binds the
/// core resources nh3d_ensure created). Called ONLY from nh3d_draw_mesh_slot
/// when the MRT knob is ON - the default path never reaches it.
static int nh3d_mrt_ensure(const Nh3dHost *h) {
    if (g_3d_mrt_ready) return 1;
    if (g_3d_mrt_failed) return 0;   // latch: one diagnostic per failure
    if (!nh3d_ensure(h)) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_ubuf == NULL || g_3d_shview == NULL || g_3d_svsamp == NULL) return 0;
    if (h->width == 0 || h->height == 0) return 0;
    // GATED auxiliary-texture creation (target 1; BGRA8Unorm, RenderAttachment
    // | CopySrc - the format+usage pair the readback path needs; the house
    // format convention). A dirty window releases the handle (probe-verified
    // safe) and latches.
    if (g_3d_mrt_aux == NULL) {
        WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
        td.size = (WGPUExtent3D){ .width = h->width, .height = h->height, .depthOrArrayLayers = 1 };
        td.format = WGPUTextureFormat_BGRA8Unorm;
        td.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_CopySrc;
        int gen0 = nh3d_error_gen();
        g_3d_mrt_aux = wgpuDeviceCreateTexture(h->device, &td);
        if (g_3d_mrt_aux == NULL || nh3d_error_gen() != gen0) {
            if (g_3d_mrt_aux != NULL) { wgpuTextureRelease(g_3d_mrt_aux); g_3d_mrt_aux = NULL; }
            g_3d_mrt_failed = 1;
            return 0;
        }
        g_3d_mrt_view = wgpuTextureCreateView(g_3d_mrt_aux, NULL);
        if (g_3d_mrt_view == NULL) {
            wgpuTextureRelease(g_3d_mrt_aux);
            g_3d_mrt_aux = NULL;
            g_3d_mrt_failed = 1;
            return 0;
        }
    }
    // Combined source: prelude + '\n' + the MRT fragment stage (a fixed C-side
    // string pair - no heap allocation needed; naga receives data+len).
    size_t plen = strlen(kUserShaderPrelude);
    size_t flen = strlen(kMrtFsWgsl);
    size_t clen = plen + 1 + flen;
    char *combined = (char *)malloc(clen + 1);
    if (combined == NULL) return 0;
    memcpy(combined, kUserShaderPrelude, plen);
    combined[plen] = '\n';
    memcpy(combined + plen + 1, kMrtFsWgsl, flen);
    combined[clen] = '\0';
    // GATED module creation (the R117 contract).
    int gen1 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = combined;
    wsl.code.length = clen;
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-mrt-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen1) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        free(combined);
        g_3d_mrt_failed = 1;   // LATCH (same policy as the user lane)
        return 0;
    }
    // Pipeline layout: wraps the SHARED main bind-group layout (g_3d_main_blay
    // - the prelude's binding table IS the main layout by construction; the
    // user-lane precedent extends to the MRT lane). Layout creation is
    // CPU-side descriptor validation (fixed valid entries): a NULL return is a
    // device-loss class failure, checked without a gate.
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &g_3d_main_blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pld);
    if (play == NULL) {
        wgpuShaderModuleRelease(mod);
        free(combined);
        return 0;
    }
    // GATED pipeline creation. Shape: stride-32 vertex state with the three
    // standing attributes, vs_mesh/fs_mrt entries, TWO color targets (both
    // BGRA8Unorm, NO blend state - store-only like every existing variant;
    // the Phase-0 probe verified per-attachment blend state independently),
    // Depth32Float depth-stencil Less + write + stencil disabled, Back cull /
    // CCW front face - IDENTICAL to the main pipeline except the target count.
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_mesh");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    WGPUColorTargetState cts[2];
    cts[0] = WGPU_COLOR_TARGET_STATE_INIT;
    cts[0].format = WGPUTextureFormat_BGRA8Unorm;
    cts[1] = WGPU_COLOR_TARGET_STATE_INIT;
    cts[1].format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3(NH3D_MRT_FS_ENTRY);
    fstate.targetCount = 2; fstate.targets = cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-mrt");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_Back;
    rpd.primitive.frontFace = WGPUFrontFace_CCW;
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen2 = nh3d_error_gen();
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen2) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod);
        free(combined);
        g_3d_mrt_failed = 1;   // LATCH (same policy as the user lane)
        return 0;
    }
    // Clean window: the pipeline holds its own module reference - release our
    // handle (the module stays alive through the pipeline).
    wgpuShaderModuleRelease(mod);
    free(combined);
    g_3d_pipe_mrt = pipe;
    g_3d_mrt_ready = 1;   // set LAST (the half-built-state discipline)
    return 1;
}

int nh3d_use_mrt(const Nh3dHost *h, int enabled) {
    // Fail-closed validation BEFORE any mutation: NULL host/device/queue, or
    // enabled outside {0, 1} -> rc 1 with NO mutation (the nh3d_shadow_set_pcf
    // convention). NO GPU work here (consumption, not contents - the R103/R104
    // rationale; the creation is lazy at the first enabled draw). An OFF->ON
    // transition AFTER a latched failure clears the latch (the recovery path -
    // a failed ensure never stored a pipeline, so there is nothing to release;
    // the R105 discipline needs no work here). DEFAULT OFF = byte-identical
    // for consumers that never call this.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (enabled != 0 && enabled != 1) return 1;
    if (enabled == 1 && g_3d_mrt_on == 0 && g_3d_mrt_failed) {
        g_3d_mrt_failed = 0;
    }
    g_3d_mrt_on = enabled;
    return 0;
}

/// Arc C MRT: lazy one-time setup of the readback staging buffer (the
/// nh3d_dreadback pattern: MAP_READ|COPY_DST, sized from the AUX texture's own
/// dimensions with bytesPerRow rounded up to NH3D_COPY_BYTES_PER_ROW_ALIGN).
/// Idempotent; returns 0 when the MRT lane is not live yet (aux texture NULL -
/// i.e. called BEFORE the first successful MRT draw) or a resource creation
/// failed (caller fails closed - the readback entry returns 0).
/// g_3d_mrb_ready is set LAST so a partial failure can never expose a
/// half-built state on a later call. PRECONDITION: same host dimensions as
/// the core init (module-internal statics, one renderer per process).
static int nh3d_mrb_ensure(const Nh3dHost *h) {
    if (g_3d_mrb_ready) return 1;
    if (g_3d_mrt_aux == NULL || h->width == 0 || h->height == 0) return 0;
    uint32_t bpr = ((h->width * 4u + NH3D_COPY_BYTES_PER_ROW_ALIGN - 1u) / NH3D_COPY_BYTES_PER_ROW_ALIGN) * NH3D_COPY_BYTES_PER_ROW_ALIGN;
    uint64_t size = (uint64_t)bpr * (uint64_t)h->height;
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = size;
    bd.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_MapRead;
    g_3d_mrb = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_mrb == NULL) return 0;
    g_3d_mrb_bpr = bpr;
    g_3d_mrb_size = size;
    g_3d_mrb_ready = 1;
    return 1;
}

int nh3d_mrt_readback(const Nh3dHost *h, uint8_t *out, uint64_t max_bytes) {
    // Fail-closed refusals BEFORE any GPU work (documented return form: 0 =
    // failure/refusal, positive = bytes written). The MRT-lane-not-live
    // refusal (aux texture NULL) is the U2-precedent fail-closed form: a
    // readback before the first MRT draw returns 0, never garbage.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 0;
    if (out == NULL || max_bytes == 0) return 0;
    if (h->width == 0 || h->height == 0) return 0;
    uint64_t total = (uint64_t)h->width * (uint64_t)h->height * 4u;
    // The i32 return form cannot represent counts above INT32_MAX; refuse
    // rather than truncate (fail closed).
    if (total > 0x7FFFFFFFu) return 0;
    if (!nh3d_mrb_ensure(h)) return 0;
    uint64_t n = max_bytes < total ? max_bytes : total;
    // COPY GEOMETRY (mirrors nh3d_depth_readback): always the FULL aux texture
    // - mip 0, origin 0, full extent - row-major into the staging buffer with
    // the 256-aligned bytesPerRow computed at ensure time; rowsPerImage =
    // height. Buffer offset 0. max_bytes only truncates what is exposed below.
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 0;
    WGPUTexelCopyTextureInfo src = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
    src.texture = g_3d_mrt_aux;
    src.mipLevel = 0;
    src.origin = (WGPUOrigin3D){ 0, 0, 0 };
    WGPUTexelCopyBufferInfo dst = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
    dst.buffer = g_3d_mrb;
    dst.layout.offset = 0;
    dst.layout.bytesPerRow = g_3d_mrb_bpr;
    dst.layout.rowsPerImage = h->height;
    WGPUExtent3D extent = { .width = h->width, .height = h->height, .depthOrArrayLayers = 1 };
    wgpuCommandEncoderCopyTextureToBuffer(enc, &src, &dst, &extent);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    if (cmd == NULL) return 0;
    wgpuQueueSubmit(h->queue, 1, &cmd);
    // HOUSE ORDERING (the R99 abort-trap discipline, verbatim): MAP AFTER
    // SUBMIT, then the blocking DevicePoll resolves BOTH the copy and the map
    // (the AllowSpontaneous no-op callback fires spontaneously inside the
    // poll), so GetMappedRange never sees an unmapped buffer (Path B).
    WGPUBufferMapCallbackInfo mi = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
    mi.mode = WGPUCallbackMode_AllowSpontaneous;
    mi.callback = nh3d_dmap_cb;
    wgpuBufferMapAsync(g_3d_mrb, WGPUMapMode_Read, 0, (size_t)g_3d_mrb_size, mi);
    wgpuDevicePoll(h->device, WGPU_TRUE, NULL);
    const uint8_t *mapped = (const uint8_t *)wgpuBufferGetMappedRange(g_3d_mrb, 0, (size_t)g_3d_mrb_size);
    if (mapped == NULL) { wgpuBufferUnmap(g_3d_mrb); return 0; }
    memcpy(out, mapped, (size_t)n);
    wgpuBufferUnmap(g_3d_mrb);
    return (int)n;
}

// ---- Arc C deepening: GPU compute pipelines ----------------------------------
// See render3d_common.h's compute section for the FULL contract record (the
// Phase-0 probe findings - the support verdict, the naga WGSL shape verdicts,
// the error-behavior matrix, the readback-staging + count-passing findings,
// the Metal limits; conventions table; failure contract; cap-bit decision;
// neutrality). The mechanism underpinning the fail-closed creation is the
// R117/R125 dual-path surface verbatim: the device error callback captures
// Path-A errors; every shader-sensitive creation window below is gated on the
// nh3d_error_gen() counter delta; handles from a dirty window are released +
// NEVER used (using one aborts at submit via Path B - probe-verified by the
// compute error matrix: the bind-group-mismatch and missing-usage probes both
// aborted at wgpuQueueSubmit after being caught earlier).

// The FIXED MVP kernel (documented conventions): a per-element transform
// out[i] = in[i]*2+1 over f32 samples, with the element count carried by a
// struct{count: u32} uniform (binding 2 - arrayLength returns the FULL bound
// size, not n, so the count cannot come from the binding). ALL storage
// bindings are read_write: the P0 probe found wgpu v29's layout storage
// bindings default to LOAD|STORE access and pipeline validation matches
// STRICTLY, so a `read` (LOAD-only) binding fails validation - read-only
// semantics for binding 0 are by convention (the kernel never stores to it).
// The workgroup size matches NH3D_COMPUTE_WORKGROUP (64, inside the probed
// Metal 256/256/64 max). Probe-verified GREEN end-to-end (module -> pipeline
// -> dispatch -> readback, exact oracle, counter clean).
static const char kComputeTransformWgsl[] =
    "struct Params { count: u32 };\n"
    "@group(0) @binding(0) var<storage, read_write> input: array<f32>;\n"
    "@group(0) @binding(1) var<storage, read_write> output: array<f32>;\n"
    "@group(0) @binding(2) var<uniform> params: Params;\n"
    "@compute @workgroup_size(64)\n"
    "fn cs_main(@builtin(global_invocation_id) gid: vec3u) {\n"
    "    let i = gid.x;\n"
    "    if (i >= params.count) { return; }\n"
    "    output[i] = input[i] * 2.0 + 1.0;\n"
    "}\n";

// Compute-lane module state (all DEFAULT to the byte-neutral values: nothing
// compiled, no buffers - consumers that never call the compute entries are
// byte-identical by construction; the compute module is NEVER compiled unless
// a compute entry is first called, the round-103 variant-isolation precedent
// taken further - the lane has NO draw-path interaction at all). The state is
// local to this section (only the compute entries read it). Single-threaded-
// main assumption matches the module.
static int g_3d_cmp_ready = 0;           // pipeline+buffers+bind group built (set LAST)
static int g_3d_cmp_failed = 0;          // latch: first creation failed (no per-call retry churn)
static WGPUComputePipeline g_3d_pipe_cmp = NULL;
static WGPUBindGroupLayout g_3d_cmp_bgl = NULL;
static WGPUPipelineLayout g_3d_cmp_play = NULL;
static WGPUBindGroup g_3d_cmp_bg = NULL;
static WGPUBuffer g_3d_cmp_in = NULL;    // input storage (NH3D_COMPUTE_MAX_ELEMS f32)
static WGPUBuffer g_3d_cmp_out = NULL;   // output storage (same cap)
static WGPUBuffer g_3d_cmp_ub = NULL;    // count uniform (16B; u32 count at offset 0)
static WGPUBuffer g_3d_cmp_stag = NULL;  // readback staging (CopyDst|MapRead; R99 pattern)

/// Arc C compute: the gated lazy creation (INTERNAL). Creates the shader
/// module, bind group layout, pipeline layout, compute pipeline, the four
/// module-owned buffers, and the stable bind group. The shader-sensitive
/// creations (module / pipeline / bind group) are EACH wrapped in the error-
/// counter gate (the R117 contract: v29 may return NON-NULL handles even on
/// failure; a dirty window releases the handle - probe-verified safe - and
/// fails closed). The layout/pipeline-layout/buffer creations are CPU-side
/// descriptor validation (fixed valid entries, probe-verified): a NULL return
/// is a device-loss class failure, checked without a gate (the user/MRT
/// pipeline-layout precedent) but still LATCHED (the create-once-use-many
/// policy: one diagnostic per failure, no per-call retry churn). Idempotent;
/// returns 0 on refusal/failure (caller fails closed - rc 1) or when the lane
/// is latched-failed. Every handle is created into a LOCAL and committed to
/// the globals only on full success, so a failed ensure leaks nothing and
/// leaves the globals NULL. g_3d_cmp_ready is set LAST so a partial failure
/// can never expose a half-built state on a later call.
/// PRECONDITION: h->device/h->queue non-NULL (the compute lane is INDEPENDENT
/// of the render-lane resources - it needs no scene/atlas/depth dependency).
static int nh3d_cmp_ensure(const Nh3dHost *h) {
    if (g_3d_cmp_ready) return 1;
    if (g_3d_cmp_failed) return 0;   // latch: one diagnostic per failure
    if (h->device == NULL || h->queue == NULL) return 0;
    // GATED shader-module creation (the naga parse window; the P0 matrix shows
    // parse errors fire the callback synchronously + return NON-NULL handles).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kComputeTransformWgsl;
    wsl.code.length = strlen(kComputeTransformWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        g_3d_cmp_failed = 1;   // LATCH (one diagnostic per failure)
        return 0;
    }
    // Bind group layout: three COMPUTE-visible bindings (storage, storage,
    // uniform - the conventions table). CPU-side descriptor validation (fixed
    // valid entries, probe-verified GREEN): NULL = device-loss class, no gate.
    WGPUBindGroupLayoutEntry cbe[3];
    cbe[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Compute,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Storage } };
    cbe[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Compute,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Storage } };
    cbe[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Compute,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor cbld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    cbld.entries = cbe;
    cbld.entryCount = 3;
    WGPUBindGroupLayout bgl = wgpuDeviceCreateBindGroupLayout(h->device, &cbld);
    if (bgl == NULL) { wgpuShaderModuleRelease(mod); g_3d_cmp_failed = 1; return 0; }
    // Pipeline layout wrapping the compute bind group layout (CPU-side
    // descriptor validation; NULL = device-loss class, no gate).
    WGPUPipelineLayoutDescriptor cpld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    cpld.bindGroupLayoutCount = 1;
    cpld.bindGroupLayouts = &bgl;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &cpld);
    if (play == NULL) {
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl);
        g_3d_cmp_failed = 1; return 0;
    }
    // GATED compute-pipeline creation (the validation window; the P0 matrix
    // shows a missing entry point / layout mismatch fires HERE). Shape:
    // WGPUComputeState {module, cs_main entry} + the compute pipeline layout.
    int gen1 = nh3d_error_gen();
    WGPUComputePipelineDescriptor cmpd = WGPU_COMPUTE_PIPELINE_DESCRIPTOR_INIT;
    cmpd.label = sv3("nh-3d-pipeline-compute");
    cmpd.layout = play;
    cmpd.compute.module = mod;
    cmpd.compute.entryPoint = sv3(NH3D_COMPUTE_ENTRY);
    WGPUComputePipeline pipe = wgpuDeviceCreateComputePipeline(h->device, &cmpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuComputePipelineRelease(pipe);
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_cmp_failed = 1;   // LATCH
        return 0;
    }
    // Module-owned buffers (lazily created at the cap size; the usage pairs
    // probe-verified GREEN): input/output = Storage|CopySrc|CopyDst; the count
    // uniform = Uniform|CopyDst (16 bytes); the readback staging =
    // CopyDst|MapRead (the R99 pattern - a Storage buffer CANNOT be mapped
    // directly, the P0 readback-staging finding). Buffer creations are CPU-side
    // descriptor validation (fixed valid entries): NULL = device-loss class,
    // no gate, but LATCHED (create-once policy).
    uint64_t bsize = (uint64_t)NH3D_COMPUTE_MAX_ELEMS * sizeof(float);
    WGPUBufferDescriptor cbfd = WGPU_BUFFER_DESCRIPTOR_INIT;
    cbfd.size = bsize;
    cbfd.usage = WGPUBufferUsage_Storage | WGPUBufferUsage_CopySrc | WGPUBufferUsage_CopyDst;
    WGPUBuffer bin = wgpuDeviceCreateBuffer(h->device, &cbfd);
    WGPUBuffer bout = wgpuDeviceCreateBuffer(h->device, &cbfd);
    WGPUBufferDescriptor cbud = WGPU_BUFFER_DESCRIPTOR_INIT;
    cbud.size = 16;
    cbud.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    WGPUBuffer bub = wgpuDeviceCreateBuffer(h->device, &cbud);
    WGPUBufferDescriptor csd = WGPU_BUFFER_DESCRIPTOR_INIT;
    csd.size = bsize;
    csd.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_MapRead;
    WGPUBuffer bstag = wgpuDeviceCreateBuffer(h->device, &csd);
    if (bin == NULL || bout == NULL || bub == NULL || bstag == NULL) {
        if (bin != NULL) wgpuBufferRelease(bin);
        if (bout != NULL) wgpuBufferRelease(bout);
        if (bub != NULL) wgpuBufferRelease(bub);
        if (bstag != NULL) wgpuBufferRelease(bstag);
        wgpuComputePipelineRelease(pipe); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_cmp_failed = 1;   // LATCH
        return 0;
    }
    // Stable bind group (created ONCE at the cap size - the house stable-
    // resource pattern, the VP-uniform analog; the per-dispatch count goes
    // through the uniform, NOT a per-call bind group - the P0 count-passing
    // decision). GATED: the P0 bad-usage matrix shows CreateBindGroup validates
    // usage + fires the callback (a dirty window releases + latches).
    WGPUBindGroupEntry cge[3];
    cge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = bin, .offset = 0, .size = bsize };
    cge[1] = (WGPUBindGroupEntry){ .binding = 1, .buffer = bout, .offset = 0, .size = bsize };
    cge[2] = (WGPUBindGroupEntry){ .binding = 2, .buffer = bub, .offset = 0, .size = 16 };
    WGPUBindGroupDescriptor cgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    cgd.layout = bgl;
    cgd.entries = cge;
    cgd.entryCount = 3;
    int gen2 = nh3d_error_gen();
    WGPUBindGroup bg = wgpuDeviceCreateBindGroup(h->device, &cgd);
    if (bg == NULL || nh3d_error_gen() != gen2) {
        if (bg != NULL) wgpuBindGroupRelease(bg);
        wgpuBufferRelease(bin); wgpuBufferRelease(bout); wgpuBufferRelease(bub); wgpuBufferRelease(bstag);
        wgpuComputePipelineRelease(pipe); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_cmp_failed = 1;   // LATCH
        return 0;
    }
    // Clean window: commit the locals to the globals (the pipeline holds its
    // own module reference - release our handle; the module stays alive through
    // the pipeline). g_3d_cmp_ready is set LAST (the half-built-state discipline).
    g_3d_cmp_bgl = bgl;
    g_3d_cmp_play = play;
    g_3d_pipe_cmp = pipe;
    g_3d_cmp_in = bin;
    g_3d_cmp_out = bout;
    g_3d_cmp_ub = bub;
    g_3d_cmp_stag = bstag;
    g_3d_cmp_bg = bg;
    wgpuShaderModuleRelease(mod);
    g_3d_cmp_ready = 1;
    return 1;
}

int nh3d_compute_transform(const Nh3dHost *h, const float *in, uint64_t n, float *out) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work
    // (house setter/draw convention): NULL host/device/queue, NULL in/out, n==0,
    // or n > cap -> rc 1 with NO GPU work. Documented rc form: 0 = success, 1 =
    // refusal/failure (the caller knows n, so no COUNT form is needed - unlike
    // the readback entries, which truncate). On rc 0, out[0..n) holds the
    // transformed samples (out[i] = in[i]*2+1). REQUIRES an initialized host
    // (device + queue) ONLY - the lane is independent of the render resources.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (in == NULL || out == NULL) return 1;
    if (n == 0 || n > (uint64_t)NH3D_COMPUTE_MAX_ELEMS) return 1;
    if (!nh3d_cmp_ensure(h)) return 1;   // lane latched/failed -> fail closed
    // Upload the input samples + the count (the in-place uniform update - the
    // VP-uniform analog; queueWriteBuffer requires CopyDst, which both the
    // input buffer and the count uniform carry).
    wgpuQueueWriteBuffer(h->queue, g_3d_cmp_in, 0, in, (size_t)n * sizeof(float));
    uint32_t cnt = (uint32_t)n;
    wgpuQueueWriteBuffer(h->queue, g_3d_cmp_ub, 0, &cnt, sizeof(cnt));
    // Encode (the P0 happy-path shape, probe-verified GREEN): ONE command
    // encoder carries the compute pass (setPipeline -> setBindGroup ->
    // dispatch -> end) AND the copy of output[0..n*4) into the staging buffer.
    // Dispatch = ceil(n / NH3D_COMPUTE_WORKGROUP) workgroups in X (Y=Z=1); the
    // kernel guards gid.x >= params.count so the workgroup-round-up tail is inert.
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    WGPUComputePassDescriptor cpd = WGPU_COMPUTE_PASS_DESCRIPTOR_INIT;
    WGPUComputePassEncoder cp = wgpuCommandEncoderBeginComputePass(enc, &cpd);
    if (cp == NULL) return 1;
    wgpuComputePassEncoderSetPipeline(cp, g_3d_pipe_cmp);
    wgpuComputePassEncoderSetBindGroup(cp, 0, g_3d_cmp_bg, 0, NULL);
    uint32_t wg = (uint32_t)((n + (uint64_t)NH3D_COMPUTE_WORKGROUP - 1u) / (uint64_t)NH3D_COMPUTE_WORKGROUP);
    wgpuComputePassEncoderDispatchWorkgroups(cp, wg, 1, 1);
    wgpuComputePassEncoderEnd(cp);
    wgpuCommandEncoderCopyBufferToBuffer(enc, g_3d_cmp_out, 0, g_3d_cmp_stag, 0, (uint64_t)n * sizeof(float));
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    if (cmd == NULL) return 1;
    wgpuQueueSubmit(h->queue, 1, &cmd);
    // HOUSE ORDERING (the R99 abort-trap discipline, verbatim): MAP AFTER
    // SUBMIT, then the blocking DevicePoll resolves BOTH the copy and the map
    // (the AllowSpontaneous no-op callback fires spontaneously inside the
    // poll), so GetMappedRange never sees an unmapped buffer (Path B).
    WGPUBufferMapCallbackInfo mi = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
    mi.mode = WGPUCallbackMode_AllowSpontaneous;
    mi.callback = nh3d_dmap_cb;
    wgpuBufferMapAsync(g_3d_cmp_stag, WGPUMapMode_Read, 0, (uint64_t)n * sizeof(float), mi);
    wgpuDevicePoll(h->device, WGPU_TRUE, NULL);
    const float *mapped = (const float *)wgpuBufferGetMappedRange(g_3d_cmp_stag, 0, (uint64_t)n * sizeof(float));
    if (mapped == NULL) { wgpuBufferUnmap(g_3d_cmp_stag); return 1; }
    memcpy(out, mapped, (size_t)n * sizeof(float));
    wgpuBufferUnmap(g_3d_cmp_stag);
    return 0;
}

// ---- Arc C deepening part 2: compute+render interop ----------------------------
// See render3d_common.h's interop section for the FULL contract record (the
// Phase-0 probe verdicts - the storage-texture rejection, the CopyBufferToTexture
// bridge + cross-pass dependency + multi-dispatch + UNORM-round-trip evidence,
// the interop error matrix; conventions table; failure contract; cap-bit
// decision; neutrality). The mechanism underpinning the fail-closed creation is
// the R117/R125/R126 dual-path surface verbatim: the device error callback
// captures Path-A errors; every creation window below is gated on the
// nh3d_error_gen() counter delta; handles from a dirty window are released +
// NEVER used (using one aborts at submit via Path B - probe-verified err5).
// ADDITIVE ONLY: no existing symbol/signature changes; the mesh-lane precedence
// chain (MRT > USER > PBR > cascade > PCF > binary) is UNTOUCHED - the view
// render is a DEDICATED entry, not a mesh-lane variant.

// The FIXED view stage (documented conventions): a full-screen triangle
// (vertex_index-generated - NO vertex buffer, the probe-proven shape) whose
// fragment stage passes the modulation texture's texel through RAW with alpha
// forced to 1.0 (the documented convention - the probe proved the UNORM
// round-trip exact, so the pixel oracle compares against the compute output's
// raw f32 bits with NO tolerance). The VERTEX stage flips v (uv.y = 0.5 - 0.5*
// p.y) so screen pixel (px,py) (row-major from the TOP) maps DIRECTLY to the
// texture / compute-buffer layout (the orientation convention discovered by the
// probe: NDC y runs UP while texture v and the readback buffer run TOP-DOWN).
// The binding table is the view lane's OWN two-entry layout (texture + sampler)
// - it shares NOTHING with the main pipeline's six-binding layout.
static const char kComputeViewWgsl[] =
    "struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f };\n"
    "@vertex fn vs_cview(@builtin(vertex_index) vi: u32) -> VOut {\n"
    "    var o: VOut;\n"
    "    let xs = array<vec2f, 3>(vec2f(-1.0, -1.0), vec2f(3.0, -1.0), vec2f(-1.0, 3.0));\n"
    "    let p = xs[vi];\n"
    "    o.pos = vec4f(p, 0.0, 1.0);\n"
    "    o.uv = vec2f(0.5 + 0.5 * p.x, 0.5 - 0.5 * p.y);\n"
    "    return o;\n"
    "}\n"
    "@group(0) @binding(0) var cvi_tex: texture_2d<f32>;\n"
    "@group(0) @binding(1) var cvi_samp: sampler;\n"
    "@fragment fn fs_cview(i: VOut) -> @location(0) vec4f {\n"
    "    return vec4f(textureSample(cvi_tex, cvi_samp, i.uv).rgb, 1.0);\n"
    "}\n";

// Interop-lane module state (all DEFAULT to the byte-neutral values: nothing
// created, no texture - consumers that never call the interop entries are
// byte-identical by construction; the lane has NO draw-path interaction with
// the mesh lane at all, so neutrality is by laziness like the R126 compute
// lane). Single-threaded-main assumption matches the module. ONE latch covers
// the whole lane (texture + view resources): create-once-use-many, no knob, no
// reset path (the R126 deviation pattern).
static int g_3d_cvi_ready = 0;           // view-lane resources built (set LAST)
static int g_3d_cvi_failed = 0;          // latch: first creation failed (no per-call retry churn)
static WGPUTexture g_3d_cvi_tex = NULL;  // modulation texture (COPY_DST|TEXTURE_BINDING)
static WGPUTextureView g_3d_cvi_view = NULL;
static WGPUSampler g_3d_cvi_samp = NULL; // nearest (exact-texel reads; dsample precedent)
static WGPUBindGroupLayout g_3d_cvi_bgl = NULL;
static WGPUPipelineLayout g_3d_cvi_play = NULL;
static WGPUBindGroup g_3d_cvi_bg = NULL;
static WGPURenderPipeline g_3d_pipe_cvi = NULL;
// Particle-view live flag (Arc C deepening part 3; DEFINED here - a tentative
// definition, zero at startup like every other lane-state value - because the
// R127 transform bridge below INVALIDATES it: that bridge overwrites the shared
// modulation texture with transform content, so the particle view's U2 live-
// check must go false. The particle section's entries (at the file end) read/
// set it without redeclaring. NEUTRAL for particle-free consumers: the flag
// stays 0 unless a particle bridge ran first).
static int g_3d_pv_bridged;

/// Arc C interop: the gated lazy creation of the MODULATION TEXTURE (INTERNAL).
/// BGRA8Unorm at NH3D_CMP_INTEROP_TEX_DIM^2 (= NH3D_COMPUTE_MAX_ELEMS pixels -
/// cap and capacity coincide), usage COPY_DST|TEXTURE_BINDING (exactly the
/// bridge's needs - NO RenderAttachment: the texture is never an attachment).
/// Created into the globals directly (a completed unit - the MRT aux-texture
/// pattern); the creation window is GATED (the R117 contract: v29 may return a
/// NON-NULL handle even on failure; a dirty window releases the handle -
/// probe-verified safe - and latches). Idempotent; returns 0 on refusal/failure
/// or when the lane is latched-failed (caller fails closed - rc 1).
/// PRECONDITION: h->device non-NULL (the interop lane is INDEPENDENT of the
/// render-lane resources - it needs no scene/atlas/depth dependency).
static int nh3d_cvi_tex_ensure(const Nh3dHost *h) {
    if (g_3d_cvi_tex != NULL) return 1;
    if (g_3d_cvi_failed) return 0;   // latch: one diagnostic per failure
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    td.size = (WGPUExtent3D){ .width = NH3D_CMP_INTEROP_TEX_DIM, .height = NH3D_CMP_INTEROP_TEX_DIM, .depthOrArrayLayers = 1 };
    td.format = WGPUTextureFormat_BGRA8Unorm;
    td.usage = WGPUTextureUsage_CopyDst | WGPUTextureUsage_TextureBinding;
    int gen0 = nh3d_error_gen();
    WGPUTexture tex = wgpuDeviceCreateTexture(h->device, &td);
    if (tex == NULL || nh3d_error_gen() != gen0) {
        if (tex != NULL) wgpuTextureRelease(tex);
        g_3d_cvi_failed = 1;   // LATCH (one diagnostic per failure)
        return 0;
    }
    WGPUTextureView view = wgpuTextureCreateView(tex, NULL);
    if (view == NULL) {
        wgpuTextureRelease(tex);
        g_3d_cvi_failed = 1;   // LATCH
        return 0;
    }
    g_3d_cvi_tex = tex;
    g_3d_cvi_view = view;
    return 1;
}

/// Arc C interop: the gated lazy creation of the VIEW-LANE resources (INTERNAL).
/// Creates the nearest sampler, the shader module (kComputeViewWgsl), the
/// two-entry bind group layout (texture Float/2D + Filtering sampler, both
/// Fragment-visible), the pipeline layout, the render pipeline (vs_cview/fs_cview,
/// BGRA8Unorm target, cull None, NO depth-stencil - the dsample-lane precedent:
/// the pass has no depth attachment), and the stable bind group capturing the
/// modulation view + sampler. The shader-sensitive creations (module / pipeline /
/// bind group) are EACH wrapped in the error-counter gate (the R117 contract);
/// the sampler/layout/pipeline-layout creations are CPU-side descriptor
/// validation (fixed valid entries): a NULL return is a device-loss class
/// failure, checked without a gate but still LATCHED (the R126 create-once
/// policy). Every handle is created into a LOCAL and committed to the globals
/// only on full success (the R126 discipline - a failed ensure leaks nothing and
/// leaves the globals NULL). Idempotent; returns 0 on refusal/failure (caller
/// fails closed - rc 1) or when the lane is latched-failed. g_3d_cvi_ready is
/// set LAST so a partial failure can never expose a half-built state.
/// PRECONDITION: the modulation texture exists (the lane is live - the caller
/// pre-checks g_3d_cvi_tex) and nh3d_ensure(h) succeeded (the view render rides
/// the standard draw-prerequisite class). Called ONLY from
/// nh3d_compute_view_render - the default path never reaches it.
static int nh3d_cvi_view_ensure(const Nh3dHost *h) {
    if (g_3d_cvi_ready) return 1;
    if (g_3d_cvi_failed) return 0;   // latch: one diagnostic per failure
    if (g_3d_cvi_tex == NULL) return 0;   // lane not live (caller pre-checks too)
    if (h->scene_view == NULL) return 0;
    // Nearest/nearest sampler (exact-texel reads - the dsample-lane precedent).
    // CPU-side creation; NULL = device-loss class, no gate, but LATCHED. The
    // INIT-macro form is REQUIRED (the bare compound-literal form leaves the
    // enum sentinels zeroed - an INVALID descriptor whose bad sampler only
    // surfaces at CreateBindGroup; the P1 smoke test caught exactly that).
    WGPUSamplerDescriptor sd = WGPU_SAMPLER_DESCRIPTOR_INIT;
    sd.minFilter = WGPUFilterMode_Nearest;
    sd.magFilter = WGPUFilterMode_Nearest;
    WGPUSampler samp = wgpuDeviceCreateSampler(h->device, &sd);
    if (samp == NULL) { g_3d_cvi_failed = 1; return 0; }
    // GATED shader-module creation (the naga parse window).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kComputeViewWgsl;
    wsl.code.length = strlen(kComputeViewWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-view-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        wgpuSamplerRelease(samp);
        g_3d_cvi_failed = 1;   // LATCH
        return 0;
    }
    // Bind group layout: TWO Fragment-visible bindings (the view lane's own
    // table - it shares NOTHING with the main layout). CPU-side descriptor
    // validation (fixed valid entries, probe-verified GREEN): NULL =
    // device-loss class, no gate, but LATCHED.
    WGPUBindGroupLayoutEntry cbe[2];
    cbe[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    cbe[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    WGPUBindGroupLayoutDescriptor cbld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    cbld.entries = cbe;
    cbld.entryCount = 2;
    WGPUBindGroupLayout bgl = wgpuDeviceCreateBindGroupLayout(h->device, &cbld);
    if (bgl == NULL) {
        wgpuShaderModuleRelease(mod); wgpuSamplerRelease(samp);
        g_3d_cvi_failed = 1; return 0;
    }
    // Pipeline layout wrapping the view bind group layout (CPU-side descriptor
    // validation; NULL = device-loss class, no gate, but LATCHED).
    WGPUPipelineLayoutDescriptor cpld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    cpld.bindGroupLayoutCount = 1;
    cpld.bindGroupLayouts = &bgl;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &cpld);
    if (play == NULL) {
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuSamplerRelease(samp);
        g_3d_cvi_failed = 1; return 0;
    }
    // GATED render-pipeline creation (the validation window). Shape: vs_cview
    // with NO vertex buffers (the vertex_index full-screen triangle - the
    // probe-proven shape), fs_cview, ONE BGRA8Unorm target, TriangleList, cull
    // None (full-screen content), NO depth-stencil state (the pass carries no
    // depth attachment - the dsample-lane precedent).
    int gen1 = nh3d_error_gen();
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_cview");
    vstate.bufferCount = 0; vstate.buffers = NULL;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_cview");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-compute-view");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_None;
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        wgpuSamplerRelease(samp);
        g_3d_cvi_failed = 1;   // LATCH
        return 0;
    }
    // GATED bind-group creation (the usage-validation window - the R126
    // bad-usage-matrix finding: CreateBindGroup validates usage + fires the
    // callback; a dirty window releases + latches).
    WGPUBindGroupEntry cge[2];
    cge[0] = (WGPUBindGroupEntry){ .binding = 0, .textureView = g_3d_cvi_view };
    cge[1] = (WGPUBindGroupEntry){ .binding = 1, .sampler = samp };
    WGPUBindGroupDescriptor cgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    cgd.layout = bgl;
    cgd.entries = cge;
    cgd.entryCount = 2;
    int gen2 = nh3d_error_gen();
    WGPUBindGroup bg = wgpuDeviceCreateBindGroup(h->device, &cgd);
    if (bg == NULL || nh3d_error_gen() != gen2) {
        if (bg != NULL) wgpuBindGroupRelease(bg);
        wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        wgpuSamplerRelease(samp);
        g_3d_cvi_failed = 1;   // LATCH
        return 0;
    }
    // Clean window: commit the locals to the globals (the pipeline holds its
    // own module reference - release our handle; the module stays alive through
    // the pipeline). g_3d_cvi_ready is set LAST (the half-built-state discipline).
    g_3d_cvi_bgl = bgl;
    g_3d_cvi_play = play;
    g_3d_pipe_cvi = pipe;
    g_3d_cvi_samp = samp;
    g_3d_cvi_bg = bg;
    wgpuShaderModuleRelease(mod);
    g_3d_cvi_ready = 1;
    return 1;
}

int nh3d_compute_to_texture(const Nh3dHost *h, const float *in, uint64_t n) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work
    // (house setter/draw convention): NULL host/device/queue, NULL in, n == 0,
    // or n > cap -> rc 1 with NO GPU work. Documented rc form: 0 = success, 1 =
    // refusal/failure. Runs the FIXED transform kernel (the R126 lane, reused
    // verbatim - ZERO new compute resources) and bridges the results into the
    // modulation texture via CopyBufferToTexture (the raw f32 LE bytes become
    // the texture's BGRA bytes - the conventions table). ONE submit carries the
    // dispatch + copy (fire-and-forget GPU->GPU: queue ordering makes the
    // texture visible to every LATER submit - the probe's cross-submit verdict;
    // NO readback, NO map/poll - no new Path-B surface). N calls per frame = N
    // dispatches (the later call's content wins - gap item 1 at entry level).
    // REQUIRES an initialized host (device + queue) ONLY - render-independent
    // like the R126 compute lane.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (in == NULL) return 1;
    if (n == 0 || n > (uint64_t)NH3D_COMPUTE_MAX_ELEMS) return 1;
    if (!nh3d_cmp_ensure(h)) return 1;       // R126 compute lane (gated+latched)
    if (!nh3d_cvi_tex_ensure(h)) return 1;   // interop modulation texture (gated+latched)
    // Upload the input samples + the count (the in-place uniform update - the
    // R126 pattern verbatim; queueWriteBuffer requires CopyDst, which both the
    // input buffer and the count uniform carry).
    wgpuQueueWriteBuffer(h->queue, g_3d_cmp_in, 0, in, (size_t)n * sizeof(float));
    uint32_t cnt = (uint32_t)n;
    wgpuQueueWriteBuffer(h->queue, g_3d_cmp_ub, 0, &cnt, sizeof(cnt));
    // Encode (the probe-verified shapes): ONE command encoder carries the
    // compute pass (setPipeline -> setBindGroup -> dispatch -> end) AND the
    // bridge copy. Dispatch = ceil(n / NH3D_COMPUTE_WORKGROUP) workgroups in X
    // (Y=Z=1); the kernel guards gid.x >= params.count so the workgroup-round-up
    // tail is inert. COPY GEOMETRY (exact - no stale-texel leakage): FULL rows
    // as ONE box (DIM, n/DIM) when n/DIM > 0, then the remainder row as a
    // SECOND box (n%DIM, 1) at buffer offset (n/DIM)*1024 and texture origin
    // (0, n/DIM, 0) when n%DIM > 0; texels >= n are NEVER written (they keep
    // their prior content - the consumer samples only the written region).
    // bytesPerRow = DIM*4 = 1024 (a multiple of 256); rowsPerImage = the box
    // height in both cases (the probe-proven shape).
    int genE = nh3d_error_gen();
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    WGPUComputePassDescriptor cpd = WGPU_COMPUTE_PASS_DESCRIPTOR_INIT;
    WGPUComputePassEncoder cp = wgpuCommandEncoderBeginComputePass(enc, &cpd);
    if (cp == NULL) { wgpuCommandEncoderRelease(enc); return 1; }
    wgpuComputePassEncoderSetPipeline(cp, g_3d_pipe_cmp);
    wgpuComputePassEncoderSetBindGroup(cp, 0, g_3d_cmp_bg, 0, NULL);
    uint32_t wg = (uint32_t)((n + (uint64_t)NH3D_COMPUTE_WORKGROUP - 1u) / (uint64_t)NH3D_COMPUTE_WORKGROUP);
    wgpuComputePassEncoderDispatchWorkgroups(cp, wg, 1, 1);
    wgpuComputePassEncoderEnd(cp);
    uint32_t dim = NH3D_CMP_INTEROP_TEX_DIM;
    uint32_t bpr = dim * 4u;
    uint64_t rows_full = n / (uint64_t)dim;
    uint32_t rem = (uint32_t)(n % (uint64_t)dim);
    if (rows_full > 0) {
        WGPUTexelCopyBufferInfo s1 = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
        s1.buffer = g_3d_cmp_out;
        s1.layout.offset = 0;
        s1.layout.bytesPerRow = bpr;
        s1.layout.rowsPerImage = (uint32_t)rows_full;
        WGPUTexelCopyTextureInfo d1 = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
        d1.texture = g_3d_cvi_tex;
        d1.mipLevel = 0;
        d1.origin = (WGPUOrigin3D){ 0, 0, 0 };
        WGPUExtent3D e1 = { .width = dim, .height = (uint32_t)rows_full, .depthOrArrayLayers = 1 };
        wgpuCommandEncoderCopyBufferToTexture(enc, &s1, &d1, &e1);
    }
    if (rem > 0) {
        WGPUTexelCopyBufferInfo s2 = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
        s2.buffer = g_3d_cmp_out;
        s2.layout.offset = rows_full * (uint64_t)bpr;
        s2.layout.bytesPerRow = bpr;
        s2.layout.rowsPerImage = 1;
        WGPUTexelCopyTextureInfo d2 = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
        d2.texture = g_3d_cvi_tex;
        d2.mipLevel = 0;
        d2.origin = (WGPUOrigin3D){ 0, (uint32_t)rows_full, 0 };
        WGPUExtent3D e2 = { .width = rem, .height = 1, .depthOrArrayLayers = 1 };
        wgpuCommandEncoderCopyBufferToTexture(enc, &s2, &d2, &e2);
    }
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the interop extension over R126: the copy-encoding
    // error classes surface at FINISH - the probe matrix: missing-COPY_DST /
    // bad-bytesPerRow / missing-COPY_SRC all fire +1 at Finish with a NON-NULL
    // cmd). A dirty window releases the handle and NEVER submits it (using one
    // aborts via Path B - probe-verified err5).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 1;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    // Particle-view live-flag invalidation (Arc C part 3): this bridge
    // overwrites the shared texture with TRANSFORM content, so a particle view
    // render after this call refuses (U2 form) instead of sampling non-particle
    // content as positions.
    g_3d_pv_bridged = 0;
    return 0;
}

int nh3d_compute_view_render(const Nh3dHost *h, int clear_first) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work:
    // NULL host/device/queue/scene_view, or clear_first outside {0,1} -> rc 1
    // with NO GPU work (the nh3d_shadow_set_pcf convention). Documented rc
    // form: 0 = success, 1 = refusal/failure. Renders the modulation texture as
    // a full-screen image into the scene target (the witnessed consumer of the
    // interop path - the pixel oracle pins the scene-target bytes exactly).
    // THE U2-PRECEDENT FAIL-CLOSED FORM: called BEFORE any successful
    // nh3d_compute_to_texture (the lane not live - the modulation texture NULL),
    // the draw REFUSES (rc 1) before creating anything - it never samples
    // undefined content.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (h->scene_view == NULL) return 1;
    if (clear_first != 0 && clear_first != 1) return 1;
    if (g_3d_cvi_tex == NULL) return 1;   // lane not live (U2 precedent)
    if (!nh3d_ensure(h)) return 1;        // standard draw-prerequisite class
    if (!nh3d_cvi_view_ensure(h)) return 1;   // view lane (gated+latched)
    if (clear_first) {
        // Clear the LIGHT target to black opaque (the mesh-lane enc0 precedent
        // verbatim): fs_comp composites light onto scene, so a 3D-only flow must
        // start from a BLACK light target (stale content would tint the view)
        // and pair it with gi_amb=1 for a pure passthrough - the exact-byte
        // oracle precondition.
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        if (enc0 == NULL) return 1;
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        if (cmd0 == NULL) { wgpuCommandEncoderRelease(enc0); return 1; }
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    // Encode (the probe-verified pass shape): the scene target attachment ONLY
    // (clear/load per clear_first, the standing clear value); NO depth
    // attachment (the dsample-lane precedent - full-screen content needs no
    // depth); the full-screen triangle draws with NO vertex/index buffer.
    int genE = nh3d_error_gen();
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    if (rp == NULL) { wgpuCommandEncoderRelease(enc); return 1; }
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe_cvi);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_cvi_bg, 0, NULL);
    wgpuRenderPassEncoderDraw(rp, 3, 1, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the same discipline as nh3d_compute_to_texture: a
    // dirty Finish releases the handle and NEVER submits it).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 1;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}
// ---- Arc C deepening part 3: stateful particle integrator + consumer ----------
// See render3d_common.h's particle section for the FULL contract record (the
// Phase-0 probe findings - the stateful-feedback verdict, the capacity math,
// the particle error matrix, the view-stage prerequisites; conventions table;
// failure contract; cap-bit decision; neutrality). The mechanism underpinning
// the fail-closed creation is the R117/R125/R126/R127 dual-path surface
// verbatim: the device error callback captures Path-A errors; every creation
// window below is gated on the nh3d_error_gen() counter delta; handles from a
// dirty window are released + NEVER used (using one aborts at submit via Path
// B). The over-capacity dispatch class is SILENT GPU-side (the probe matrix),
// so the C-side count guards are load-bearing.

// The FIXED particle-integrator kernel (documented conventions): semi-implicit
// Euler (house convention - velocity FIRST: v += a*dt, THEN p += v*dt with the
// UPDATED v) over planar [x,y] positions/velocities with a REFLECT-AT-BOUNDS
// guard (p outside [0,bounds) -> p clamped to the bound AND that axis's
// velocity negated). Shape B from the P0 probe (SEPARATE pos/vel buffers, BOTH
// read_write, both integrated in place - the stateful part): the probe verified
// this shape GREEN end-to-end (3 frames consecutive across submits, EXACT
// against the CPU closed-form mirror, counter clean) at n = 64 AND at the full
// 32768-particle cap. The workgroup size matches NH3D_COMPUTE_WORKGROUP (64,
// inside the probed Metal 256/256/64 max). Entry point "cs_main" (the house
// conventional name; this module is separate from the R126 transform module).
static const char kComputeParticlesWgsl[] =
    "struct PParams { dt: f32, gx: f32, gy: f32, bounds: f32, count: u32 };\n"
    "@group(0) @binding(0) var<storage, read_write> pos: array<f32>;\n"
    "@group(0) @binding(1) var<storage, read_write> vel: array<f32>;\n"
    "@group(0) @binding(2) var<uniform> params: PParams;\n"
    "@compute @workgroup_size(64)\n"
    "fn cs_main(@builtin(global_invocation_id) gid: vec3u) {\n"
    "    let i = gid.x;\n"
    "    if (i >= params.count) { return; }\n"
    "    let b = 2u * i;\n"
    "    var x = pos[b];\n"
    "    var y = pos[b + 1u];\n"
    "    var vx = vel[b];\n"
    "    var vy = vel[b + 1u];\n"
    "    vx = vx + params.gx * params.dt;\n"
    "    vy = vy + params.gy * params.dt;\n"
    "    x = x + vx * params.dt;\n"
    "    y = y + vy * params.dt;\n"
    "    if (x < 0.0 || x > params.bounds) { x = clamp(x, 0.0, params.bounds); vx = -vx; }\n"
    "    if (y < 0.0 || y > params.bounds) { y = clamp(y, 0.0, params.bounds); vy = -vy; }\n"
    "    pos[b] = x;\n"
    "    pos[b + 1u] = y;\n"
    "    vel[b] = vx;\n"
    "    vel[b + 1u] = vy;\n"
    "}\n";

// The FIXED particle-view stage (documented conventions): vs_pview is the R127
// full-screen triangle with the v-flip (screen pixel (px,py) row-major from the
// TOP maps directly to the texture/buffer layout). fs_pview reconstructs each
// particle's (x,y) from the modulation texture's raw f32 bits (texel 2k = x,
// 2k+1 = y; byte-exact via u32(c*255+0.5) - the TRUNCATION-safe form the probe
// pinned - then bitcast) and accumulates a BOX dot test (|dx| < radius && |dy|
// < radius - abs + compare ONLY: no sqrt, no FMA exposure, so the CPU pixel
// oracle is EXACT) into min(acc, 1.0) -> white dots on black. The dynamic
// uniform-count loop was probe-verified GREEN (the P0 pview modes: 8/8 dots at
// the predicted pixels, box-test oracle omitted=0 extra=0 on static AND moved
// frames, motion witness px 6 -> 57, counter clean).
static const char kComputeParticlesViewWgsl[] =
    "struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f };\n"
    "struct PVParams { count: u32, radius: f32 };\n"
    "@vertex fn vs_pview(@builtin(vertex_index) vi: u32) -> VOut {\n"
    "    var o: VOut;\n"
    "    let xs = array<vec2f, 3>(vec2f(-1.0, -1.0), vec2f(3.0, -1.0), vec2f(-1.0, 3.0));\n"
    "    let p = xs[vi];\n"
    "    o.pos = vec4f(p, 0.0, 1.0);\n"
    "    o.uv = vec2f(0.5 + 0.5 * p.x, 0.5 - 0.5 * p.y);\n"
    "    return o;\n"
    "}\n"
    "@group(0) @binding(0) var pv_tex: texture_2d<f32>;\n"
    "@group(0) @binding(1) var pv_samp: sampler;\n"
    "@group(0) @binding(2) var<uniform> pv_params: PVParams;\n"
    "fn fetch_f32(idx: u32) -> f32 {\n"
    "    let tx = idx % 256u;\n"
    "    let ty = idx / 256u;\n"
    "    let uv = (vec2f(f32(tx) + 0.5, f32(ty) + 0.5)) / 256.0;\n"
    "    let c = textureSample(pv_tex, pv_samp, uv);\n"
    "    let b0 = u32(c.b * 255.0 + 0.5);\n"
    "    let b1 = u32(c.g * 255.0 + 0.5);\n"
    "    let b2 = u32(c.r * 255.0 + 0.5);\n"
    "    let b3 = u32(c.a * 255.0 + 0.5);\n"
    "    let bits = b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);\n"
    "    return bitcast<f32>(bits);\n"
    "}\n"
    "@fragment fn fs_pview(i: VOut) -> @location(0) vec4f {\n"
    "    let q = i.uv;\n"
    "    var acc = 0.0;\n"
    "    for (var k = 0u; k < pv_params.count; k = k + 1u) {\n"
    "        let px = fetch_f32(2u * k);\n"
    "        let py = fetch_f32(2u * k + 1u);\n"
    "        let dx = abs(q.x - px);\n"
    "        let dy = abs(q.y - py);\n"
    "        acc = acc + select(0.0, 1.0, dx < pv_params.radius && dy < pv_params.radius);\n"
    "    }\n"
    "    let v = min(acc, 1.0);\n"
    "    return vec4f(v, v, v, 1.0);\n"
    "}\n";

// Particle-lane module state (all DEFAULT to the byte-neutral values: nothing
// compiled, no buffers - consumers that never call the particle entries are
// byte-identical by construction; the lane has NO draw-path interaction until
// the view render, which is a DEDICATED entry). Single-threaded-main assumption
// matches the module. TWO latches with DISJOINT failure domains: the compute
// lane (g_3d_part_failed - integrator module/pipeline/buffers) and the view
// lane (g_3d_pv_failed - dot-field pipeline); the SHARED modulation texture
// keeps the R127 latch (g_3d_cvi_failed). g_3d_part_count is the seeded count
// (0 = not seeded - the U2 live-check signal); g_3d_pv_bridged records that a
// PARTICLE bridge has populated the shared texture since the last transform
// bridge (the particle view's U2 live-check signal - nh3d_compute_to_texture
// clears it because that bridge overwrites the texture with non-particle
// content).
static int g_3d_part_ready = 0;          // compute-lane resources built (set LAST)
static int g_3d_part_failed = 0;         // latch: first compute-lane creation failed
static int g_3d_pv_ready = 0;            // view-lane resources built (set LAST)
static int g_3d_pv_failed = 0;           // latch: first view-lane creation failed
static uint64_t g_3d_part_count = 0;     // seeded particle count (0 = not seeded)
static WGPUComputePipeline g_3d_pipe_part = NULL;
static WGPUBindGroupLayout g_3d_part_bgl = NULL;
static WGPUPipelineLayout g_3d_part_play = NULL;
static WGPUBindGroup g_3d_part_bg = NULL;
static WGPUBuffer g_3d_part_pos = NULL;  // state: planar [x,y] per particle (cap)
static WGPUBuffer g_3d_part_vel = NULL;  // state: planar [x,y] per particle (cap)
static WGPUBuffer g_3d_part_ub = NULL;   // PParams uniform (32B)
static WGPUBuffer g_3d_part_stag = NULL; // readback staging (CopyDst|MapRead; 4*MAX f32)
static WGPURenderPipeline g_3d_pipe_pv = NULL;
static WGPUBindGroupLayout g_3d_pv_bgl = NULL;
static WGPUPipelineLayout g_3d_pv_play = NULL;
static WGPUBindGroup g_3d_pv_bg = NULL;
static WGPUSampler g_3d_pv_samp = NULL;  // nearest (exact-texel reads; R127 precedent)
static WGPUBuffer g_3d_pv_ub = NULL;     // PVParams uniform (16B; count@0, radius@4)

/// Arc C particles: the gated lazy creation of the COMPUTE lane (INTERNAL).
/// Creates the shader module (kComputeParticlesWgsl), bind group layout (the
/// R126 three-entry shape: storage/storage/uniform, all Compute-visible),
/// pipeline layout, compute pipeline, the two cap-sized state buffers, the
/// params uniform, the readback staging, and the stable bind group. The
/// shader-sensitive creations (module / pipeline / bind group) are EACH wrapped
/// in the error-counter gate (the R117 contract: v29 may return NON-NULL handles
/// even on failure; a dirty window releases the handle - probe-verified safe -
/// and fails closed). The layout/pipeline-layout/buffer creations are CPU-side
/// descriptor validation (fixed valid entries, probe-verified): a NULL return is
/// a device-loss class failure, checked without a gate but still LATCHED (the
/// R126 create-once policy). Every handle is created into a LOCAL and committed
/// to the globals only on full success, so a failed ensure leaks nothing and
/// leaves the globals NULL. g_3d_part_ready is set LAST so a partial failure can
/// never expose a half-built state on a later call. Idempotent; returns 0 on
/// refusal/failure (caller fails closed) or when the lane is latched-failed.
/// PRECONDITION: h->device/h->queue non-NULL (the lane is INDEPENDENT of the
/// render-lane resources - it needs no scene/atlas/depth dependency).
static int nh3d_part_ensure(const Nh3dHost *h) {
    if (g_3d_part_ready) return 1;
    if (g_3d_part_failed) return 0;   // latch: one diagnostic per failure
    if (h->device == NULL || h->queue == NULL) return 0;
    // GATED shader-module creation (the naga parse window).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kComputeParticlesWgsl;
    wsl.code.length = strlen(kComputeParticlesWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-particles-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        g_3d_part_failed = 1;   // LATCH (one diagnostic per failure)
        return 0;
    }
    // Bind group layout: the R126 three-entry shape (storage, storage, uniform).
    // CPU-side descriptor validation (fixed valid entries, probe-verified
    // GREEN): NULL = device-loss class, no gate, but LATCHED.
    WGPUBindGroupLayoutEntry pbe[3];
    pbe[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Compute,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Storage } };
    pbe[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Compute,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Storage } };
    pbe[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Compute,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor pbld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    pbld.entries = pbe;
    pbld.entryCount = 3;
    WGPUBindGroupLayout bgl = wgpuDeviceCreateBindGroupLayout(h->device, &pbld);
    if (bgl == NULL) { wgpuShaderModuleRelease(mod); g_3d_part_failed = 1; return 0; }
    // Pipeline layout wrapping the compute bind group layout (CPU-side descriptor
    // validation; NULL = device-loss class, no gate, but LATCHED).
    WGPUPipelineLayoutDescriptor ppld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    ppld.bindGroupLayoutCount = 1;
    ppld.bindGroupLayouts = &bgl;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &ppld);
    if (play == NULL) {
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl);
        g_3d_part_failed = 1; return 0;
    }
    // GATED compute-pipeline creation (the validation window; the probe matrix
    // shows a binding-layout mismatch fires HERE with a NON-NULL handle).
    int gen1 = nh3d_error_gen();
    WGPUComputePipelineDescriptor cmpd = WGPU_COMPUTE_PIPELINE_DESCRIPTOR_INIT;
    cmpd.label = sv3("nh-3d-pipeline-compute-particles");
    cmpd.layout = play;
    cmpd.compute.module = mod;
    cmpd.compute.entryPoint = sv3(NH3D_COMPUTE_ENTRY);
    WGPUComputePipeline pipe = wgpuDeviceCreateComputePipeline(h->device, &cmpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuComputePipelineRelease(pipe);
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_part_failed = 1;   // LATCH
        return 0;
    }
    // Module-owned buffers (lazily created at the cap size; the usage pairs
    // probe-verified GREEN): pos/vel = Storage|CopySrc|CopyDst (pos carries
    // COPY_SRC for the bridge; vel carries it for symmetry - unused); the params
    // uniform = Uniform|CopyDst (32 bytes); the readback staging = CopyDst|
    // MapRead (4*NH3D_PARTICLE_MAX f32 - the R99 pattern; a Storage buffer
    // CANNOT be mapped directly). Buffer creations are CPU-side descriptor
    // validation (fixed valid entries): NULL = device-loss class, no gate, but
    // LATCHED (create-once policy).
    uint64_t bsize = (uint64_t)NH3D_COMPUTE_MAX_ELEMS * sizeof(float);
    uint64_t ssize = (uint64_t)NH3D_PARTICLE_MAX * NH3D_PARTICLE_STRIDE * 2u * sizeof(float);
    WGPUBufferDescriptor pbfd = WGPU_BUFFER_DESCRIPTOR_INIT;
    pbfd.size = bsize;
    pbfd.usage = WGPUBufferUsage_Storage | WGPUBufferUsage_CopySrc | WGPUBufferUsage_CopyDst;
    WGPUBuffer bpos = wgpuDeviceCreateBuffer(h->device, &pbfd);
    WGPUBuffer bvel = wgpuDeviceCreateBuffer(h->device, &pbfd);
    WGPUBufferDescriptor pubd = WGPU_BUFFER_DESCRIPTOR_INIT;
    pubd.size = 32;
    pubd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    WGPUBuffer bub = wgpuDeviceCreateBuffer(h->device, &pubd);
    WGPUBufferDescriptor psd = WGPU_BUFFER_DESCRIPTOR_INIT;
    psd.size = ssize;
    psd.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_MapRead;
    WGPUBuffer bstag = wgpuDeviceCreateBuffer(h->device, &psd);
    if (bpos == NULL || bvel == NULL || bub == NULL || bstag == NULL) {
        if (bpos != NULL) wgpuBufferRelease(bpos);
        if (bvel != NULL) wgpuBufferRelease(bvel);
        if (bub != NULL) wgpuBufferRelease(bub);
        if (bstag != NULL) wgpuBufferRelease(bstag);
        wgpuComputePipelineRelease(pipe); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_part_failed = 1;   // LATCH
        return 0;
    }
    // Stable bind group (created ONCE at the cap size - the house stable-resource
    // pattern; the per-step params go through the uniform, NOT a per-call bind
    // group - the R126 count-passing decision). GATED: CreateBindGroup validates
    // usage + fires the callback (a dirty window releases + latches).
    WGPUBindGroupEntry pge[3];
    pge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = bpos, .offset = 0, .size = bsize };
    pge[1] = (WGPUBindGroupEntry){ .binding = 1, .buffer = bvel, .offset = 0, .size = bsize };
    pge[2] = (WGPUBindGroupEntry){ .binding = 2, .buffer = bub, .offset = 0, .size = 32 };
    WGPUBindGroupDescriptor pgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    pgd.layout = bgl;
    pgd.entries = pge;
    pgd.entryCount = 3;
    int gen2 = nh3d_error_gen();
    WGPUBindGroup bg = wgpuDeviceCreateBindGroup(h->device, &pgd);
    if (bg == NULL || nh3d_error_gen() != gen2) {
        if (bg != NULL) wgpuBindGroupRelease(bg);
        wgpuBufferRelease(bpos); wgpuBufferRelease(bvel); wgpuBufferRelease(bub); wgpuBufferRelease(bstag);
        wgpuComputePipelineRelease(pipe); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_part_failed = 1;   // LATCH
        return 0;
    }
    // Clean window: commit the locals to the globals (the pipeline holds its own
    // module reference - release our handle; the module stays alive through the
    // pipeline). g_3d_part_ready is set LAST (the half-built-state discipline).
    g_3d_part_bgl = bgl;
    g_3d_part_play = play;
    g_3d_pipe_part = pipe;
    g_3d_part_pos = bpos;
    g_3d_part_vel = bvel;
    g_3d_part_ub = bub;
    g_3d_part_stag = bstag;
    g_3d_part_bg = bg;
    wgpuShaderModuleRelease(mod);
    g_3d_part_ready = 1;
    return 1;
}

/// Arc C particles: the gated lazy creation of the VIEW lane (INTERNAL). Creates
/// the nearest sampler (the INIT-macro form - the R127 defect lesson), the shader
/// module (kComputeParticlesViewWgsl), the three-entry bind group layout (texture
/// Float/2D + Filtering sampler + uniform, all Fragment-visible), the pipeline
/// layout, the render pipeline (vs_pview/fs_pview, BGRA8Unorm target, cull None,
/// NO depth-stencil - the R127 view-lane precedent), the view uniform buffer
/// (16 bytes), and the stable bind group capturing the modulation view + sampler
/// + uniform. The shader-sensitive creations (module / pipeline / bind group) are
/// EACH wrapped in the error-counter gate; the sampler/layout/pipeline-layout/
/// buffer creations are CPU-side descriptor validation (fixed valid entries): a
/// NULL return is a device-loss class failure, checked without a gate but still
/// LATCHED. Every handle is created into a LOCAL and committed to the globals
/// only on full success (the R126 discipline). g_3d_pv_ready is set LAST.
/// Idempotent; returns 0 on refusal/failure (caller fails closed) or when the
/// lane is latched-failed. PRECONDITION: the modulation texture exists (the
/// caller pre-checks g_3d_cvi_tex) and nh3d_ensure(h) succeeded. Called ONLY
/// from nh3d_compute_particles_view_render - the default path never reaches it.
static int nh3d_pv_ensure(const Nh3dHost *h) {
    if (g_3d_pv_ready) return 1;
    if (g_3d_pv_failed) return 0;   // latch: one diagnostic per failure
    if (g_3d_cvi_tex == NULL) return 0;   // lane not live (caller pre-checks too)
    if (h->scene_view == NULL) return 0;
    // Nearest/nearest sampler (exact-texel reads - the R127/dsample precedent).
    // The INIT-macro form is REQUIRED (the bare compound-literal form leaves the
    // enum sentinels zeroed - the R127 defect). CPU-side creation; NULL =
    // device-loss class, no gate, but LATCHED.
    WGPUSamplerDescriptor psd = WGPU_SAMPLER_DESCRIPTOR_INIT;
    psd.minFilter = WGPUFilterMode_Nearest;
    psd.magFilter = WGPUFilterMode_Nearest;
    WGPUSampler samp = wgpuDeviceCreateSampler(h->device, &psd);
    if (samp == NULL) { g_3d_pv_failed = 1; return 0; }
    // GATED shader-module creation (the naga parse window).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kComputeParticlesViewWgsl;
    wsl.code.length = strlen(kComputeParticlesViewWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-particles-view-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        wgpuSamplerRelease(samp);
        g_3d_pv_failed = 1;   // LATCH
        return 0;
    }
    // Bind group layout: THREE Fragment-visible bindings (the view lane's own
    // table - texture + sampler + uniform; it shares NOTHING with the main or
    // the R127 view layouts). CPU-side descriptor validation (fixed valid
    // entries, probe-verified GREEN): NULL = device-loss class, no gate, but
    // LATCHED.
    WGPUBindGroupLayoutEntry pve[3];
    pve[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    pve[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    pve[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor pvbld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    pvbld.entries = pve;
    pvbld.entryCount = 3;
    WGPUBindGroupLayout bgl = wgpuDeviceCreateBindGroupLayout(h->device, &pvbld);
    if (bgl == NULL) {
        wgpuShaderModuleRelease(mod); wgpuSamplerRelease(samp);
        g_3d_pv_failed = 1; return 0;
    }
    // Pipeline layout wrapping the view bind group layout (CPU-side descriptor
    // validation; NULL = device-loss class, no gate, but LATCHED).
    WGPUPipelineLayoutDescriptor pvpld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pvpld.bindGroupLayoutCount = 1;
    pvpld.bindGroupLayouts = &bgl;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &pvpld);
    if (play == NULL) {
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuSamplerRelease(samp);
        g_3d_pv_failed = 1; return 0;
    }
    // View uniform buffer (16 bytes; PVParams {count: u32, radius: f32} at
    // offsets 0/4; written per view call). CPU-side creation; NULL =
    // device-loss class, no gate, but LATCHED.
    WGPUBufferDescriptor pvud = WGPU_BUFFER_DESCRIPTOR_INIT;
    pvud.size = 16;
    pvud.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    WGPUBuffer bub = wgpuDeviceCreateBuffer(h->device, &pvud);
    if (bub == NULL) {
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play); wgpuSamplerRelease(samp);
        g_3d_pv_failed = 1; return 0;
    }
    // GATED render-pipeline creation (the validation window). Shape: vs_pview
    // with NO vertex buffers (the vertex_index full-screen triangle - the R127
    // probe-proven shape), fs_pview, ONE BGRA8Unorm target, TriangleList, cull
    // None, NO depth-stencil state (the R127 view-lane precedent).
    int gen1 = nh3d_error_gen();
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_pview");
    vstate.bufferCount = 0; vstate.buffers = NULL;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_pview");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-compute-particles-view");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_None;
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        wgpuSamplerRelease(samp); wgpuBufferRelease(bub);
        g_3d_pv_failed = 1;   // LATCH
        return 0;
    }
    // GATED bind-group creation (the usage-validation window - the R126/R127
    // bad-usage finding: CreateBindGroup validates usage + fires the callback;
    // a dirty window releases + latches).
    WGPUBindGroupEntry pge[3];
    pge[0] = (WGPUBindGroupEntry){ .binding = 0, .textureView = g_3d_cvi_view };
    pge[1] = (WGPUBindGroupEntry){ .binding = 1, .sampler = samp };
    pge[2] = (WGPUBindGroupEntry){ .binding = 2, .buffer = bub, .offset = 0, .size = 16 };
    WGPUBindGroupDescriptor pgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    pgd.layout = bgl;
    pgd.entries = pge;
    pgd.entryCount = 3;
    int gen2 = nh3d_error_gen();
    WGPUBindGroup bg = wgpuDeviceCreateBindGroup(h->device, &pgd);
    if (bg == NULL || nh3d_error_gen() != gen2) {
        if (bg != NULL) wgpuBindGroupRelease(bg);
        wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        wgpuSamplerRelease(samp); wgpuBufferRelease(bub);
        g_3d_pv_failed = 1;   // LATCH
        return 0;
    }
    // Clean window: commit the locals to the globals (the pipeline holds its own
    // module reference - release our handle; the module stays alive through the
    // pipeline). g_3d_pv_ready is set LAST (the half-built-state discipline).
    g_3d_pv_bgl = bgl;
    g_3d_pv_play = play;
    g_3d_pipe_pv = pipe;
    g_3d_pv_samp = samp;
    g_3d_pv_ub = bub;
    g_3d_pv_bg = bg;
    wgpuShaderModuleRelease(mod);
    g_3d_pv_ready = 1;
    return 1;
}

int nh3d_compute_particles_seed(const Nh3dHost *h, const float *pos, const float *vel, uint64_t n) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work
    // (house setter/draw convention): NULL host/device/queue, NULL pos/vel, n==0,
    // or n > cap -> rc 1 with NO GPU work. Documented rc form: 0 = success, 1 =
    // refusal/failure. Writes n particles' planar [x,y] positions (2n f32) and
    // velocities (2n f32) into the module-owned state buffers (created LAZILY at
    // the cap size on the first seed - counter-gated + latched) and records n for
    // the step/readback/bridge/view entries. NO dispatch and NO submit: the
    // queueWriteBuffer writes land before the next step's dispatch via queue
    // ordering (the R126 input-upload pattern). REQUIRES an initialized host
    // (device + queue) ONLY - the lane is independent of the render resources.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (pos == NULL || vel == NULL) return 1;
    if (n == 0 || n > (uint64_t)NH3D_PARTICLE_MAX) return 1;
    if (!nh3d_part_ensure(h)) return 1;   // lane latched/failed -> fail closed
    // Upload the state (the in-place write - a re-seed overwrites the persisted
    // state; queueWriteBuffer requires CopyDst, which both state buffers carry).
    wgpuQueueWriteBuffer(h->queue, g_3d_part_pos, 0, pos, (size_t)n * NH3D_PARTICLE_STRIDE * sizeof(float));
    wgpuQueueWriteBuffer(h->queue, g_3d_part_vel, 0, vel, (size_t)n * NH3D_PARTICLE_STRIDE * sizeof(float));
    g_3d_part_count = n;
    return 0;
}

int nh3d_compute_particles_step(const Nh3dHost *h, float dt, float gx, float gy, float bounds) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work:
    // NULL host/device/queue, the lane NOT LIVE (the U2-precedent form: called
    // BEFORE any successful seed -> refuse, never integrate undefined state),
    // non-finite parameters, dt <= 0, bounds <= 0 -> rc 1 with NO GPU work.
    // Documented rc form: 0 = success, 1 = refusal/failure. Advances the
    // persisted state ONE frame (ONE dispatch - N calls per frame = N dispatches,
    // the R127 entry-level convention): the kernel integrates in place (semi-
    // implicit Euler + reflect-at-bounds guard). Fire-and-forget (no readback -
    // consumers use the readback entry or the view render). The over-capacity
    // dispatch class is SILENT GPU-side (the probe matrix), so the count guard
    // rides the seeded count written into the uniform (the kernel's own
    // gid.x >= params.count guard bounds the dispatch). REQUIRES an initialized
    // host (device + queue) ONLY.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (g_3d_part_pos == NULL) return 1;   // lane not live (U2 precedent)
    if (!isfinite(dt) || !isfinite(gx) || !isfinite(gy) || !isfinite(bounds)) return 1;
    if (dt <= 0.0f || bounds <= 0.0f) return 1;
    // Write the params uniform (the in-place update - the R126 count-uniform
    // pattern; PParams field offsets: dt@0, gx@4, gy@8, bounds@12, count@16).
    float ub[8];
    ub[0] = dt; ub[1] = gx; ub[2] = gy; ub[3] = bounds;
    ub[4] = 0.0f; ub[5] = 0.0f; ub[6] = 0.0f; ub[7] = 0.0f;
    uint32_t cnt = (uint32_t)g_3d_part_count;
    memcpy(&ub[4], &cnt, sizeof(cnt));
    wgpuQueueWriteBuffer(h->queue, g_3d_part_ub, 0, ub, sizeof(ub));
    // Encode (the probe-verified pass shape): ONE command encoder carries the
    // compute pass (setPipeline -> setBindGroup -> dispatch -> end). Dispatch =
    // ceil(count / NH3D_COMPUTE_WORKGROUP) workgroups in X (Y=Z=1); the kernel
    // guards gid.x >= params.count so the workgroup-round-up tail is inert.
    int genE = nh3d_error_gen();
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    WGPUComputePassDescriptor cpd = WGPU_COMPUTE_PASS_DESCRIPTOR_INIT;
    WGPUComputePassEncoder cp = wgpuCommandEncoderBeginComputePass(enc, &cpd);
    if (cp == NULL) { wgpuCommandEncoderRelease(enc); return 1; }
    wgpuComputePassEncoderSetPipeline(cp, g_3d_pipe_part);
    wgpuComputePassEncoderSetBindGroup(cp, 0, g_3d_part_bg, 0, NULL);
    uint32_t wg = (uint32_t)((g_3d_part_count + (uint64_t)NH3D_COMPUTE_WORKGROUP - 1u) / (uint64_t)NH3D_COMPUTE_WORKGROUP);
    wgpuComputePassEncoderDispatchWorkgroups(cp, wg, 1, 1);
    wgpuComputePassEncoderEnd(cp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the R127 discipline: a dirty Finish releases the
    // handle and NEVER submits it).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 1;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

int nh3d_compute_particles_readback(const Nh3dHost *h, float *out, uint64_t max_f32) {
    // Fail-closed refusals BEFORE any GPU work (documented COUNT form: f32 count
    // written >0, or 0 = refusal/failure): NULL host/device/queue/out, max_f32
    // == 0, the lane NOT LIVE (the pre-seed U2 form), max_f32 < 4n (the seeded
    // state does not fit), or a latched/failed creation. Hands back [pos(2n) |
    // vel(2n)] (n = the seeded count) through the dedicated staging buffer (the
    // R99 submit->map->poll->copy->unmap ordering; the staging is dedicated to
    // this lane). Blocks until the copy completes (C-side device poll).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 0;
    if (out == NULL || max_f32 == 0) return 0;
    if (g_3d_part_pos == NULL) return 0;   // lane not live (U2 precedent)
    uint64_t total = g_3d_part_count * NH3D_PARTICLE_STRIDE * 2u;   // 4n f32
    if (max_f32 < total) return 0;
    uint64_t pbytes = g_3d_part_count * NH3D_PARTICLE_STRIDE * sizeof(float);   // 2n*4
    // Encode the two copies (pos -> stag[0], vel -> stag[pbytes]) in ONE encoder.
    int genE = nh3d_error_gen();
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 0;
    wgpuCommandEncoderCopyBufferToBuffer(enc, g_3d_part_pos, 0, g_3d_part_stag, 0, pbytes);
    wgpuCommandEncoderCopyBufferToBuffer(enc, g_3d_part_vel, 0, g_3d_part_stag, pbytes, pbytes);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the R127 discipline).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 0;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    // HOUSE ORDERING (the R99 abort-trap discipline, verbatim): MAP AFTER SUBMIT,
    // then the blocking DevicePoll resolves BOTH the copies and the map (the
    // AllowSpontaneous no-op callback fires spontaneously inside the poll), so
    // GetMappedRange never sees an unmapped buffer (Path B).
    WGPUBufferMapCallbackInfo mi = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
    mi.mode = WGPUCallbackMode_AllowSpontaneous;
    mi.callback = nh3d_dmap_cb;
    wgpuBufferMapAsync(g_3d_part_stag, WGPUMapMode_Read, 0, total * sizeof(float), mi);
    wgpuDevicePoll(h->device, WGPU_TRUE, NULL);
    const float *mapped = (const float *)wgpuBufferGetMappedRange(g_3d_part_stag, 0, total * sizeof(float));
    if (mapped == NULL) { wgpuBufferUnmap(g_3d_part_stag); return 0; }
    memcpy(out, mapped, (size_t)total * sizeof(float));
    wgpuBufferUnmap(g_3d_part_stag);
    return (int)total;
}

int nh3d_compute_particles_to_texture(const Nh3dHost *h, uint64_t n) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work:
    // NULL host/device/queue, the lane NOT LIVE (the U2-precedent form: called
    // BEFORE any successful seed -> refuse, never bridge undefined state), n==0,
    // n > cap, or n > the SEEDED count (bridging past the seed would read
    // unseeded state) -> rc 1 with NO GPU work. Documented rc form: 0 = success,
    // 1 = refusal/failure. Bridges n particles' POSITIONS (the pos buffer's first
    // 2n f32 - vel is never bridged) into the SHARED R127 modulation texture via
    // the same two-box CopyBufferToTexture geometry (K = 2n samples: full rows as
    // ONE box (DIM, K/DIM) when K/DIM > 0, then the remainder row as a SECOND box
    // (K%DIM, 1) at buffer offset (K/DIM)*1024 and texture origin (0, K/DIM, 0)
    // when K%DIM > 0; texels >= K are NEVER written). ONE submit (fire-and-forget
    // GPU->GPU; queue ordering makes the texture visible to every LATER submit).
    // Sets the particle-view live flag (the transform bridge clears it - that
    // bridge overwrites the texture with non-particle content). REQUIRES an
    // initialized host (device + queue) ONLY.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (g_3d_part_pos == NULL) return 1;   // lane not live (U2 precedent)
    if (n == 0 || n > (uint64_t)NH3D_PARTICLE_MAX) return 1;
    if (n > g_3d_part_count) return 1;     // bridging past the seed refused
    if (!nh3d_cvi_tex_ensure(h)) return 1;   // shared modulation texture (R127 gated+latched)
    // Encode (the R127 probe-verified shapes): ONE command encoder carries the
    // bridge copy (NO dispatch - the state was integrated by prior step calls;
    // queue ordering makes those writes visible to this submit). COPY GEOMETRY
    // (exact - no stale-texel leakage): K = 2n f32 samples; bytesPerRow = DIM*4
    // = 1024 (a multiple of 256); rowsPerImage = the box height in both cases.
    int genE = nh3d_error_gen();
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    uint64_t k = n * NH3D_PARTICLE_STRIDE;             // 2n f32 samples
    uint32_t dim = NH3D_CMP_INTEROP_TEX_DIM;
    uint32_t bpr = dim * 4u;
    uint64_t rows_full = k / (uint64_t)dim;
    uint32_t rem = (uint32_t)(k % (uint64_t)dim);
    if (rows_full > 0) {
        WGPUTexelCopyBufferInfo s1 = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
        s1.buffer = g_3d_part_pos;
        s1.layout.offset = 0;
        s1.layout.bytesPerRow = bpr;
        s1.layout.rowsPerImage = (uint32_t)rows_full;
        WGPUTexelCopyTextureInfo d1 = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
        d1.texture = g_3d_cvi_tex;
        d1.mipLevel = 0;
        d1.origin = (WGPUOrigin3D){ 0, 0, 0 };
        WGPUExtent3D e1 = { .width = dim, .height = (uint32_t)rows_full, .depthOrArrayLayers = 1 };
        wgpuCommandEncoderCopyBufferToTexture(enc, &s1, &d1, &e1);
    }
    if (rem > 0) {
        WGPUTexelCopyBufferInfo s2 = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
        s2.buffer = g_3d_part_pos;
        s2.layout.offset = rows_full * (uint64_t)bpr;
        s2.layout.bytesPerRow = bpr;
        s2.layout.rowsPerImage = 1;
        WGPUTexelCopyTextureInfo d2 = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
        d2.texture = g_3d_cvi_tex;
        d2.mipLevel = 0;
        d2.origin = (WGPUOrigin3D){ 0, (uint32_t)rows_full, 0 };
        WGPUExtent3D e2 = { .width = rem, .height = 1, .depthOrArrayLayers = 1 };
        wgpuCommandEncoderCopyBufferToTexture(enc, &s2, &d2, &e2);
    }
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the R127 discipline: the copy-encoding error classes
    // surface at Finish; a dirty Finish releases the handle and NEVER submits).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 1;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    g_3d_pv_bridged = 1;   // the shared texture now holds particle positions
    return 0;
}

int nh3d_compute_particles_view_render(const Nh3dHost *h, uint64_t n, int clear_first) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work:
    // NULL host/device/queue/scene_view, n==0, n > cap, n > the SEEDED count,
    // clear_first outside {0,1}, the interop lane NOT LIVE (no modulation
    // texture), or the particle view NOT LIVE (called BEFORE any successful
    // nh3d_compute_particles_to_texture - the U2-precedent fail-closed form: the
    // draw refuses before creating anything, never samples undefined content)
    // -> rc 1 with NO GPU work. Documented rc form: 0 = success, 1 =
    // refusal/failure. Renders n particles as distance-field dots into the scene
    // target through the dedicated particle-view pipeline (the witnessed consumer
    // of the particle lane: the EXACT box-test pixel oracle above). THE
    // clear_first convention is the R127 view-render precedent (1 clears the
    // scene attachment to the standing clear value AND the light target to black
    // opaque for the fs_comp pure passthrough; 0 loads them). REQUIRES the
    // standard draw-prerequisite class (nh3d_ensure).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (h->scene_view == NULL) return 1;
    if (n == 0 || n > (uint64_t)NH3D_PARTICLE_MAX) return 1;
    if (n > g_3d_part_count) return 1;     // rendering past the seed refused
    if (clear_first != 0 && clear_first != 1) return 1;
    if (g_3d_cvi_tex == NULL) return 1;    // interop lane not live (U2 precedent)
    if (!g_3d_pv_bridged) return 1;        // particle view not live (U2 precedent)
    if (!nh3d_ensure(h)) return 1;         // standard draw-prerequisite class
    if (!nh3d_pv_ensure(h)) return 1;      // view lane (gated+latched)
    // Write the view uniform (PVParams {count: u32 @0, radius: f32 @4}; the
    // radius is the documented fixed convention).
    float vub[4];
    vub[0] = 0.0f; vub[1] = NH3D_PARTICLE_VIEW_RADIUS; vub[2] = 0.0f; vub[3] = 0.0f;
    uint32_t cnt = (uint32_t)n;
    memcpy(&vub[0], &cnt, sizeof(cnt));
    wgpuQueueWriteBuffer(h->queue, g_3d_pv_ub, 0, vub, sizeof(vub));
    if (clear_first) {
        // Clear the LIGHT target to black opaque (the R127 view-render precedent
        // verbatim): fs_comp composites light onto scene, so a 3D-only flow must
        // start from a BLACK light target (stale content would tint the view)
        // and pair it with gi_amb=1 for a pure passthrough - the exact-byte
        // oracle precondition.
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        if (enc0 == NULL) return 1;
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        if (cmd0 == NULL) { wgpuCommandEncoderRelease(enc0); return 1; }
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    // Encode (the R127 probe-verified pass shape): the scene target attachment
    // ONLY (clear/load per clear_first, the standing clear value); NO depth
    // attachment; the full-screen triangle draws with NO vertex/index buffer.
    int genE = nh3d_error_gen();
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    if (rp == NULL) { wgpuCommandEncoderRelease(enc); return 1; }
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe_pv);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_pv_bg, 0, NULL);
    wgpuRenderPassEncoderDraw(rp, 3, 1, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the R127 discipline: a dirty Finish releases the
    // handle and NEVER submits it).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 1;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}
// ---- Arc C deepening part 4: tiled particle field pass + indirect dispatch -----
// See render3d_common.h's part-4 section for the FULL contract record (the
// Phase-0 probe verdicts - the indirect-dispatch SUPPORT verdict + error matrix,
// the three tiled-shape verdicts + the selection rationale, the measured capacity
// scaling; conventions table; failure contract; cap-bit decision; neutrality).
// The mechanism underpinning the fail-closed creation is the R117/R125/R126/
// R127/R128 dual-path surface verbatim: the device error callback captures
// Path-A errors; every creation window below is gated on the nh3d_error_gen()
// counter delta; handles from a dirty window are released + NEVER used (using
// one aborts at submit via Path B - re-proven in this arc's instancing probe).

// The FIXED coverage kernel (documented conventions): ONE thread per texel of
// the fixed 256x256 coverage field (a 1D dispatch of EXACTLY 1024 workgroups x
// 64 = 65536 threads), each looping k in [0, cnt.count) over the particle lane's
// pos STORAGE BUFFER (exact f32 - no texture reconstruction on the compute side)
// and box-testing the texel center uv against the dot box (abs+compare only -
// the CPU oracle is EXACT). Writes the BINARY coverage flag select(0.0, 1.0,
// acc > 0.0). DETERMINISTIC: one writer per element, fixed loop order, NO
// atomics. Probe-verified GREEN at 8 particles AND at the full 32768 cap
// (oracle-exact, counter clean). The radius rides the uniform (the documented
// NH3D_PARTICLE_VIEW_RADIUS convention, written per call).
static const char kComputeParticlesCoverWgsl[] =
    "struct Cnt { count: u32, radius: f32, pad0: u32, pad1: u32 };\n"
    "@group(0) @binding(0) var<storage, read_write> pos: array<f32>;\n"
    "@group(0) @binding(1) var<uniform> cnt: Cnt;\n"
    "@group(0) @binding(2) var<storage, read_write> cov: array<f32>;\n"
    "@compute @workgroup_size(64)\n"
    "fn cs_main(@builtin(global_invocation_id) gid: vec3u) {\n"
    "    let i = gid.x;\n"
    "    if (i >= 65536u) { return; }\n"
    "    let tx = i % 256u;\n"
    "    let ty = i / 256u;\n"
    "    let cx = (f32(tx) + 0.5) / 256.0;\n"
    "    let cy = (f32(ty) + 0.5) / 256.0;\n"
    "    var acc = 0.0;\n"
    "    for (var k = 0u; k < cnt.count; k = k + 1u) {\n"
    "        let px = pos[2u * k];\n"
    "        let py = pos[2u * k + 1u];\n"
    "        let dx = abs(cx - px);\n"
    "        let dy = abs(cy - py);\n"
    "        acc = acc + select(0.0, 1.0, dx < cnt.radius && dy < cnt.radius);\n"
    "    }\n"
    "    cov[i] = select(0.0, 1.0, acc > 0.0);\n"
    "}\n";

// The FIXED coverage-view stage (documented conventions): vs_cpv is the R127
// full-screen triangle with the v-flip (screen pixel (px,py) row-major from the
// TOP maps directly to the texture layout). fs_cpv samples the coverage texture
// ONCE PER FRAGMENT (nearest - O(1) regardless of population, the arc's
// headline), reconstructs the f32 byte-exactly (u32(c*255+0.5) + bitcast - the
// R128 truncation-safe form), and outputs vec4(v,v,v,1.0) -> white dots on
// black. NO uniform (the coverage field carries everything). Probe-verified
// GREEN (frame oracle EXACT: 8 particles -> 72 lit pixels = 8 x 3x3 blocks).
static const char kComputeParticlesCoverViewWgsl[] =
    "struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f };\n"
    "@vertex fn vs_cpv(@builtin(vertex_index) vi: u32) -> VOut {\n"
    "    var o: VOut;\n"
    "    let xs = array<vec2f, 3>(vec2f(-1.0, -1.0), vec2f(3.0, -1.0), vec2f(-1.0, 3.0));\n"
    "    let p = xs[vi];\n"
    "    o.pos = vec4f(p, 0.0, 1.0);\n"
    "    o.uv = vec2f(0.5 + 0.5 * p.x, 0.5 - 0.5 * p.y);\n"
    "    return o;\n"
    "}\n"
    "@group(0) @binding(0) var ctex: texture_2d<f32>;\n"
    "@group(0) @binding(1) var csamp: sampler;\n"
    "@fragment fn fs_cpv(i: VOut) -> @location(0) vec4f {\n"
    "    let c = textureSample(ctex, csamp, i.uv);\n"
    "    let b0 = u32(c.b * 255.0 + 0.5);\n"
    "    let b1 = u32(c.g * 255.0 + 0.5);\n"
    "    let b2 = u32(c.r * 255.0 + 0.5);\n"
    "    let b3 = u32(c.a * 255.0 + 0.5);\n"
    "    let bits = b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);\n"
    "    let v = bitcast<f32>(bits);\n"
    "    return vec4f(v, v, v, 1.0);\n"
    "}\n";

// Part-4 module state (all DEFAULT to the byte-neutral values: nothing created -
// consumers that never call the part-4 entries are byte-identical by
// construction). TWO disjoint latches for the coverage lane (R128 precedent):
// g_3d_cov_failed (coverage compute + texture) and g_3d_cpv_failed (coverage
// view); the indirect args buffer keeps its own tiny latch (g_3d_iarg_failed -
// a CPU-side descriptor creation). Single-threaded-main assumption matches.
static int g_3d_cov_ready = 0;            // coverage compute lane built (set LAST)
static int g_3d_cov_failed = 0;           // latch: first coverage-lane creation failed
static int g_3d_cpv_ready = 0;            // coverage-view lane built (set LAST)
static int g_3d_cpv_failed = 0;           // latch: first coverage-view creation failed
static int g_3d_iarg_failed = 0;          // latch: indirect args-buffer creation failed
static WGPUComputePipeline g_3d_pipe_cov = NULL;
static WGPUBindGroupLayout g_3d_cov_bgl = NULL;
static WGPUPipelineLayout g_3d_cov_play = NULL;
static WGPUBindGroup g_3d_cov_bg = NULL;
static WGPUBuffer g_3d_cov_buf = NULL;    // coverage field (65536 f32)
static WGPUBuffer g_3d_cov_ub = NULL;     // CParams uniform (16B)
static WGPUTexture g_3d_cov_tex = NULL;   // DEDICATED coverage texture (not the shared modulation one)
static WGPUTextureView g_3d_cov_view = NULL;
static WGPURenderPipeline g_3d_pipe_cpv = NULL;
static WGPUBindGroupLayout g_3d_cpv_bgl = NULL;
static WGPUPipelineLayout g_3d_cpv_play = NULL;
static WGPUBindGroup g_3d_cpv_bg = NULL;
static WGPUSampler g_3d_cpv_samp = NULL;  // nearest (exact-texel reads; R127 precedent)
static WGPUBuffer g_3d_part_iargs = NULL; // indirect args {x,y,z} (16B; COPY_DST|INDIRECT)

/// Arc C part 4: the gated lazy creation of the COVERAGE COMPUTE lane
/// (INTERNAL). Creates the shader module (kComputeParticlesCoverWgsl), bind
/// group layout (three Compute-visible entries: storage/uniform/storage - the
/// R126 shape), pipeline layout, compute pipeline, the coverage storage buffer
/// (NH3D_CMP_INTEROP_TEX_DIM^2 f32), the CParams uniform (16 bytes), the
/// DEDICATED coverage texture (BGRA8Unorm, COPY_DST|TEXTURE_BINDING - the R127
/// modulation-texture pattern), and the stable bind group (the particle lane's
/// pos buffer + the uniform + the coverage buffer). The shader-sensitive
/// creations (module / pipeline / bind group) and the texture creation are EACH
/// wrapped in the error-counter gate (the R117 contract); the layout/pipeline-
/// layout/buffer creations are CPU-side descriptor validation (fixed valid
/// entries): a NULL return is a device-loss class failure, checked without a
/// gate but still LATCHED. Every handle is created into a LOCAL and committed to
/// the globals only on full success. g_3d_cov_ready is set LAST. Idempotent;
/// returns 0 on refusal/failure (caller fails closed) or when the lane is
/// latched-failed. PRECONDITION: the particle lane LIVE (g_3d_part_pos non-NULL -
/// the caller pre-checks too) and h->device/h->queue non-NULL.
static int nh3d_cov_ensure(const Nh3dHost *h) {
    if (g_3d_cov_ready) return 1;
    if (g_3d_cov_failed) return 0;   // latch: one diagnostic per failure
    if (h->device == NULL || h->queue == NULL) return 0;
    if (g_3d_part_pos == NULL) return 0;   // particle lane not live (caller pre-checks too)
    // GATED shader-module creation (the naga parse window).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kComputeParticlesCoverWgsl;
    wsl.code.length = strlen(kComputeParticlesCoverWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-particles-cover-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        g_3d_cov_failed = 1;   // LATCH (one diagnostic per failure)
        return 0;
    }
    // Bind group layout: the R126 three-entry shape (storage, uniform, storage).
    // CPU-side descriptor validation (fixed valid entries, probe-verified
    // GREEN): NULL = device-loss class, no gate, but LATCHED.
    WGPUBindGroupLayoutEntry cve[3];
    cve[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Compute,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Storage } };
    cve[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Compute,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    cve[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Compute,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Storage } };
    WGPUBindGroupLayoutDescriptor cvbld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    cvbld.entries = cve;
    cvbld.entryCount = 3;
    WGPUBindGroupLayout bgl = wgpuDeviceCreateBindGroupLayout(h->device, &cvbld);
    if (bgl == NULL) { wgpuShaderModuleRelease(mod); g_3d_cov_failed = 1; return 0; }
    // Pipeline layout wrapping the coverage bind group layout (CPU-side descriptor
    // validation; NULL = device-loss class, no gate, but LATCHED).
    WGPUPipelineLayoutDescriptor cvpld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    cvpld.bindGroupLayoutCount = 1;
    cvpld.bindGroupLayouts = &bgl;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &cvpld);
    if (play == NULL) {
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl);
        g_3d_cov_failed = 1; return 0;
    }
    // GATED compute-pipeline creation (the validation window).
    int gen1 = nh3d_error_gen();
    WGPUComputePipelineDescriptor cmpd = WGPU_COMPUTE_PIPELINE_DESCRIPTOR_INIT;
    cmpd.label = sv3("nh-3d-pipeline-compute-particles-cover");
    cmpd.layout = play;
    cmpd.compute.module = mod;
    cmpd.compute.entryPoint = sv3(NH3D_COMPUTE_ENTRY);
    WGPUComputePipeline pipe = wgpuDeviceCreateComputePipeline(h->device, &cmpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuComputePipelineRelease(pipe);
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_cov_failed = 1;   // LATCH
        return 0;
    }
    // Module-owned buffers (the usage pairs probe-verified GREEN): the coverage
    // field = Storage|CopySrc|CopyDst (CopySrc for the bridge); the CParams
    // uniform = Uniform|CopyDst (16 bytes). CPU-side descriptor validation
    // (fixed valid entries): NULL = device-loss class, no gate, but LATCHED.
    uint64_t csize = (uint64_t)NH3D_CMP_INTEROP_TEX_DIM * (uint64_t)NH3D_CMP_INTEROP_TEX_DIM * sizeof(float);
    WGPUBufferDescriptor cvbd = WGPU_BUFFER_DESCRIPTOR_INIT;
    cvbd.size = csize;
    cvbd.usage = WGPUBufferUsage_Storage | WGPUBufferUsage_CopySrc | WGPUBufferUsage_CopyDst;
    WGPUBuffer bcov = wgpuDeviceCreateBuffer(h->device, &cvbd);
    WGPUBufferDescriptor cubd = WGPU_BUFFER_DESCRIPTOR_INIT;
    cubd.size = 16;
    cubd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    WGPUBuffer bub = wgpuDeviceCreateBuffer(h->device, &cubd);
    if (bcov == NULL || bub == NULL) {
        if (bcov != NULL) wgpuBufferRelease(bcov);
        if (bub != NULL) wgpuBufferRelease(bub);
        wgpuComputePipelineRelease(pipe); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_cov_failed = 1;   // LATCH
        return 0;
    }
    // GATED coverage-texture creation (the R127 modulation-texture pattern:
    // BGRA8Unorm, COPY_DST|TEXTURE_BINDING; DEDICATED - NOT the shared
    // modulation texture, so the coverage view stays live across transform
    // bridges). A dirty window releases the handle + latches.
    WGPUTextureDescriptor cvtd = WGPU_TEXTURE_DESCRIPTOR_INIT;
    cvtd.size = (WGPUExtent3D){ .width = NH3D_CMP_INTEROP_TEX_DIM, .height = NH3D_CMP_INTEROP_TEX_DIM, .depthOrArrayLayers = 1 };
    cvtd.format = WGPUTextureFormat_BGRA8Unorm;
    cvtd.usage = WGPUTextureUsage_CopyDst | WGPUTextureUsage_TextureBinding;
    int genT = nh3d_error_gen();
    WGPUTexture ctex = wgpuDeviceCreateTexture(h->device, &cvtd);
    if (ctex == NULL || nh3d_error_gen() != genT) {
        if (ctex != NULL) wgpuTextureRelease(ctex);
        wgpuBufferRelease(bcov); wgpuBufferRelease(bub);
        wgpuComputePipelineRelease(pipe); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_cov_failed = 1;   // LATCH
        return 0;
    }
    WGPUTextureView ctview = wgpuTextureCreateView(ctex, NULL);
    if (ctview == NULL) {
        wgpuTextureRelease(ctex);
        wgpuBufferRelease(bcov); wgpuBufferRelease(bub);
        wgpuComputePipelineRelease(pipe); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_cov_failed = 1;   // LATCH
        return 0;
    }
    // Stable bind group (pos + uniform + coverage field). GATED: CreateBindGroup
    // validates usage + fires the callback (a dirty window releases + latches).
    WGPUBindGroupEntry cge[3];
    cge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_part_pos, .offset = 0, .size = (uint64_t)NH3D_COMPUTE_MAX_ELEMS * sizeof(float) };
    cge[1] = (WGPUBindGroupEntry){ .binding = 1, .buffer = bub, .offset = 0, .size = 16 };
    cge[2] = (WGPUBindGroupEntry){ .binding = 2, .buffer = bcov, .offset = 0, .size = csize };
    WGPUBindGroupDescriptor cgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    cgd.layout = bgl;
    cgd.entries = cge;
    cgd.entryCount = 3;
    int gen2 = nh3d_error_gen();
    WGPUBindGroup bg = wgpuDeviceCreateBindGroup(h->device, &cgd);
    if (bg == NULL || nh3d_error_gen() != gen2) {
        if (bg != NULL) wgpuBindGroupRelease(bg);
        wgpuTextureRelease(ctex);
        wgpuBufferRelease(bcov); wgpuBufferRelease(bub);
        wgpuComputePipelineRelease(pipe); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_cov_failed = 1;   // LATCH
        return 0;
    }
    // Clean window: commit the locals to the globals (the pipeline holds its own
    // module reference - release our handle). g_3d_cov_ready is set LAST.
    g_3d_cov_bgl = bgl;
    g_3d_cov_play = play;
    g_3d_pipe_cov = pipe;
    g_3d_cov_buf = bcov;
    g_3d_cov_ub = bub;
    g_3d_cov_tex = ctex;
    g_3d_cov_view = ctview;
    g_3d_cov_bg = bg;
    wgpuShaderModuleRelease(mod);
    g_3d_cov_ready = 1;
    return 1;
}

/// Arc C part 4: the gated lazy creation of the COVERAGE-VIEW lane (INTERNAL).
/// Creates the nearest sampler (the INIT-macro form - the R127 defect lesson),
/// the shader module (kComputeParticlesCoverViewWgsl), the two-entry bind group
/// layout (texture Float/2D + Filtering sampler, both Fragment-visible - the
/// R127 cvi shape; NO uniform), the pipeline layout, the render pipeline
/// (vs_cpv/fs_cpv, BGRA8Unorm target, TriangleList, cull None, NO depth-stencil -
/// the R127/R128 view-lane precedent), and the stable bind group capturing the
/// coverage view + sampler. The shader-sensitive creations (module / pipeline /
/// bind group) are EACH wrapped in the error-counter gate; the sampler/layout/
/// pipeline-layout creations are CPU-side descriptor validation (fixed valid
/// entries): a NULL return is a device-loss class failure, checked without a
/// gate but still LATCHED. Every handle is created into a LOCAL and committed to
/// the globals only on full success. g_3d_cpv_ready is set LAST. Idempotent;
/// returns 0 on refusal/failure (caller fails closed) or when the lane is
/// latched-failed. PRECONDITION: the coverage texture exists (the caller
/// pre-checks g_3d_cov_tex) and nh3d_ensure(h) succeeded. Called ONLY from
/// nh3d_compute_particles_cover_view_render - the default path never reaches it.
static int nh3d_cpv_ensure(const Nh3dHost *h) {
    if (g_3d_cpv_ready) return 1;
    if (g_3d_cpv_failed) return 0;   // latch: one diagnostic per failure
    if (g_3d_cov_tex == NULL) return 0;   // coverage lane not live (caller pre-checks too)
    if (h->scene_view == NULL) return 0;
    // Nearest/nearest sampler (exact-texel reads - the R127/dsample precedent).
    // The INIT-macro form is REQUIRED (the bare compound-literal form leaves the
    // enum sentinels zeroed - the R127 defect). CPU-side creation; NULL =
    // device-loss class, no gate, but LATCHED.
    WGPUSamplerDescriptor csvd = WGPU_SAMPLER_DESCRIPTOR_INIT;
    csvd.minFilter = WGPUFilterMode_Nearest;
    csvd.magFilter = WGPUFilterMode_Nearest;
    WGPUSampler samp = wgpuDeviceCreateSampler(h->device, &csvd);
    if (samp == NULL) { g_3d_cpv_failed = 1; return 0; }
    // GATED shader-module creation (the naga parse window).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kComputeParticlesCoverViewWgsl;
    wsl.code.length = strlen(kComputeParticlesCoverViewWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-particles-cover-view-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        wgpuSamplerRelease(samp);
        g_3d_cpv_failed = 1;   // LATCH
        return 0;
    }
    // Bind group layout: TWO Fragment-visible bindings (the R127 cvi shape).
    // CPU-side descriptor validation (fixed valid entries, probe-verified
    // GREEN): NULL = device-loss class, no gate, but LATCHED.
    WGPUBindGroupLayoutEntry cpe[2];
    cpe[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    cpe[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    WGPUBindGroupLayoutDescriptor cpvbld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    cpvbld.entries = cpe;
    cpvbld.entryCount = 2;
    WGPUBindGroupLayout bgl = wgpuDeviceCreateBindGroupLayout(h->device, &cpvbld);
    if (bgl == NULL) {
        wgpuShaderModuleRelease(mod); wgpuSamplerRelease(samp);
        g_3d_cpv_failed = 1; return 0;
    }
    // Pipeline layout wrapping the view bind group layout (CPU-side descriptor
    // validation; NULL = device-loss class, no gate, but LATCHED).
    WGPUPipelineLayoutDescriptor cpvpld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    cpvpld.bindGroupLayoutCount = 1;
    cpvpld.bindGroupLayouts = &bgl;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &cpvpld);
    if (play == NULL) {
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuSamplerRelease(samp);
        g_3d_cpv_failed = 1; return 0;
    }
    // GATED render-pipeline creation (the validation window). Shape: vs_cpv
    // with NO vertex buffers (the vertex_index full-screen triangle - the R127
    // probe-proven shape), fs_cpv, ONE BGRA8Unorm target, TriangleList, cull
    // None, NO depth-stencil state (the R127/R128 view-lane precedent).
    int gen1 = nh3d_error_gen();
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv3("vs_cpv");
    vstate.bufferCount = 0; vstate.buffers = NULL;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv3("fs_cpv");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-compute-particles-cover-view");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_None;
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        wgpuSamplerRelease(samp);
        g_3d_cpv_failed = 1;   // LATCH
        return 0;
    }
    // GATED bind-group creation (the usage-validation window - the R126/R127
    // bad-usage finding: CreateBindGroup validates usage + fires the callback;
    // a dirty window releases + latches).
    WGPUBindGroupEntry cge[2];
    cge[0] = (WGPUBindGroupEntry){ .binding = 0, .textureView = g_3d_cov_view };
    cge[1] = (WGPUBindGroupEntry){ .binding = 1, .sampler = samp };
    WGPUBindGroupDescriptor cgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    cgd.layout = bgl;
    cgd.entries = cge;
    cgd.entryCount = 2;
    int gen2 = nh3d_error_gen();
    WGPUBindGroup bg = wgpuDeviceCreateBindGroup(h->device, &cgd);
    if (bg == NULL || nh3d_error_gen() != gen2) {
        if (bg != NULL) wgpuBindGroupRelease(bg);
        wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        wgpuSamplerRelease(samp);
        g_3d_cpv_failed = 1;   // LATCH
        return 0;
    }
    // Clean window: commit the locals to the globals (the pipeline holds its own
    // module reference - release our handle). g_3d_cpv_ready is set LAST.
    g_3d_cpv_bgl = bgl;
    g_3d_cpv_play = play;
    g_3d_pipe_cpv = pipe;
    g_3d_cpv_samp = samp;
    g_3d_cpv_bg = bg;
    wgpuShaderModuleRelease(mod);
    g_3d_cpv_ready = 1;
    return 1;
}

int nh3d_compute_particles_cover(const Nh3dHost *h) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work
    // (house setter/draw convention): NULL host/device/queue, the particle lane
    // NOT LIVE (the U2-precedent form: called BEFORE any successful seed ->
    // refuse, never cover undefined state), or a latched/failed creation -> rc 1
    // with NO GPU work. Documented rc form: 0 = success, 1 = refusal/failure.
    // Runs the FIXED coverage kernel (ONE dispatch of EXACTLY 1024 workgroups =
    // one thread per texel of the fixed 256x256 field; count = the SEEDED count
    // from the uniform - the whole-system granularity, no n parameter) and
    // bridges the coverage field into the DEDICATED coverage texture via the
    // single-box CopyBufferToTexture (65536 f32 = 256 rows x 1024 bytesPerRow;
    // EVERY texel written - the full-coverage convention), in ONE submit (the
    // R127 same-encoder pattern; fire-and-forget GPU->GPU: queue ordering makes
    // the texture visible to every LATER submit). REQUIRES an initialized host
    // (device + queue) ONLY + the particle lane live - render-independent like
    // the R126 compute lane.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (g_3d_part_pos == NULL) return 1;   // particle lane not live (U2 precedent)
    if (!nh3d_cov_ensure(h)) return 1;     // coverage lane (gated+latched)
    // Write the CParams uniform (count = the seeded count; radius = the
    // documented fixed convention; the fields at their WGSL offsets: count@0,
    // radius@4, pad0@8, pad1@12).
    float cub[4];
    cub[0] = 0.0f; cub[1] = NH3D_PARTICLE_VIEW_RADIUS; cub[2] = 0.0f; cub[3] = 0.0f;
    uint32_t cnt = (uint32_t)g_3d_part_count;
    memcpy(&cub[0], &cnt, sizeof(cnt));
    wgpuQueueWriteBuffer(h->queue, g_3d_cov_ub, 0, cub, sizeof(cub));
    // Encode (the probe-verified shapes): ONE command encoder carries the
    // compute pass (setPipeline -> setBindGroup -> dispatch -> end) AND the
    // bridge copy. Dispatch = EXACTLY NH3D_CMP_INTEROP_TEX_DIM^2 / 64 = 1024
    // workgroups in X (Y=Z=1) - the field size is FIXED, not count-dependent;
    // the kernel's own i >= 65536 guard is structural hygiene. SINGLE-BOX copy
    // geometry (full coverage): bytesPerRow = DIM*4 = 1024 (a multiple of 256);
    // rowsPerImage = DIM = 256.
    int genE = nh3d_error_gen();
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    WGPUComputePassDescriptor cpd = WGPU_COMPUTE_PASS_DESCRIPTOR_INIT;
    WGPUComputePassEncoder cp = wgpuCommandEncoderBeginComputePass(enc, &cpd);
    if (cp == NULL) { wgpuCommandEncoderRelease(enc); return 1; }
    wgpuComputePassEncoderSetPipeline(cp, g_3d_pipe_cov);
    wgpuComputePassEncoderSetBindGroup(cp, 0, g_3d_cov_bg, 0, NULL);
    uint32_t wg = (uint32_t)((uint64_t)NH3D_CMP_INTEROP_TEX_DIM * (uint64_t)NH3D_CMP_INTEROP_TEX_DIM / (uint64_t)NH3D_COMPUTE_WORKGROUP);
    wgpuComputePassEncoderDispatchWorkgroups(cp, wg, 1, 1);
    wgpuComputePassEncoderEnd(cp);
    uint32_t dim = NH3D_CMP_INTEROP_TEX_DIM;
    WGPUTexelCopyBufferInfo s1 = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
    s1.buffer = g_3d_cov_buf;
    s1.layout.offset = 0;
    s1.layout.bytesPerRow = dim * 4u;
    s1.layout.rowsPerImage = dim;
    WGPUTexelCopyTextureInfo d1 = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
    d1.texture = g_3d_cov_tex;
    d1.mipLevel = 0;
    d1.origin = (WGPUOrigin3D){ 0, 0, 0 };
    WGPUExtent3D e1 = { .width = dim, .height = dim, .depthOrArrayLayers = 1 };
    wgpuCommandEncoderCopyBufferToTexture(enc, &s1, &d1, &e1);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the R127 discipline: a dirty Finish releases the
    // handle and NEVER submits it).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 1;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

int nh3d_compute_particles_cover_view_render(const Nh3dHost *h, int clear_first) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work:
    // NULL host/device/queue/scene_view, clear_first outside {0,1}, the coverage
    // texture NOT LIVE (called BEFORE any successful nh3d_compute_particles_cover
    // - the U2-precedent fail-closed form: the draw refuses before creating
    // anything, never sampling undefined content), or a latched/failed creation
    // -> rc 1 with NO GPU work. Documented rc form: 0 = success, 1 =
    // refusal/failure. Renders the coverage field into the scene target through
    // the dedicated coverage-view pipeline - ONE texture sample PER FRAGMENT,
    // O(1) regardless of population (the arc's headline; the EXACT frame oracle
    // above). THE clear_first convention is the R127/R128 view-render precedent.
    // REQUIRES the standard draw-prerequisite class (nh3d_ensure).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (h->scene_view == NULL) return 1;
    if (clear_first != 0 && clear_first != 1) return 1;
    if (g_3d_cov_tex == NULL) return 1;    // coverage lane not live (U2 precedent)
    if (!nh3d_ensure(h)) return 1;         // standard draw-prerequisite class
    if (!nh3d_cpv_ensure(h)) return 1;     // coverage-view lane (gated+latched)
    if (clear_first) {
        // Clear the LIGHT target to black opaque (the R127/R128 view-render
        // precedent verbatim): fs_comp composites light onto scene, so a 3D-only
        // flow must start from a BLACK light target (stale content would tint
        // the view) and pair it with gi_amb=1 for a pure passthrough - the
        // exact-byte oracle precondition.
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        if (enc0 == NULL) return 1;
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        if (cmd0 == NULL) { wgpuCommandEncoderRelease(enc0); return 1; }
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    // Encode (the R127/R128 probe-verified pass shape): the scene target
    // attachment ONLY (clear/load per clear_first, the standing clear value);
    // NO depth attachment; the full-screen triangle draws with NO vertex/index
    // buffer.
    int genE = nh3d_error_gen();
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    if (rp == NULL) { wgpuCommandEncoderRelease(enc); return 1; }
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe_cpv);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_cpv_bg, 0, NULL);
    wgpuRenderPassEncoderDraw(rp, 3, 1, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the R127 discipline: a dirty Finish releases the
    // handle and NEVER submits it).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 1;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

/// Arc C part 4: the gated lazy creation of the INDIRECT ARGS buffer (INTERNAL).
/// 16 bytes, usage COPY_DST|INDIRECT (the probe-proven shape: CopyDst for the
/// CPU-side write - a buffer WITHOUT CopyDst fires a capturable Path-A error at
/// queueWriteBuffer; Indirect for the dispatch). CPU-side descriptor validation
/// (fixed valid entries): a NULL return is a device-loss class failure (no gate -
/// no shader involvement), LATCHED (g_3d_iarg_failed - its own tiny domain).
/// Idempotent; returns 0 on failure or when latched-failed. PRECONDITION:
/// h->device non-NULL. Called ONLY from nh3d_compute_particles_step_indirect.
static int nh3d_part_iarg_ensure(const Nh3dHost *h) {
    if (g_3d_part_iargs != NULL) return 1;
    if (g_3d_iarg_failed) return 0;   // latch: one diagnostic per failure
    if (h->device == NULL) return 0;
    WGPUBufferDescriptor ibd = WGPU_BUFFER_DESCRIPTOR_INIT;
    ibd.size = 16;
    ibd.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_Indirect;
    WGPUBuffer bargs = wgpuDeviceCreateBuffer(h->device, &ibd);
    if (bargs == NULL) { g_3d_iarg_failed = 1; return 0; }
    g_3d_part_iargs = bargs;
    return 1;
}

int nh3d_compute_particles_step_indirect(const Nh3dHost *h, float dt, float gx, float gy, float bounds) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work:
    // the step entry's refusals VERBATIM (NULL host/device/queue, the lane NOT
    // LIVE - the pre-seed U2 form, non-finite parameters, dt <= 0, bounds <= 0)
    // -> rc 1 with NO GPU work. Documented rc form: 0 = success, 1 =
    // refusal/failure. Advances the persisted state ONE frame through the
    // INDIRECT dispatch: the args buffer ({x,y,z} = {ceil(count/64), 1, 1}) is
    // REWRITTEN from the seeded count on EVERY call (CPU-side validation at
    // write time - the landing's only-writer contract; the seed guard bounds
    // count <= NH3D_PARTICLE_MAX) and DispatchWorkgroupsIndirect consumes it.
    // The KERNEL is the R128 integrator VERBATIM (zero new shader surface; its
    // gid.x >= params.count guard bounds execution by the uniform count - the
    // safety model in the section note: over-dispatch within limits is inert,
    // over-limit args are a silent no-op, and a future GPU-side writer MUST
    // clamp to cap). Fire-and-forget (no readback). REQUIRES an initialized
    // host (device + queue) ONLY.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (g_3d_part_pos == NULL) return 1;   // lane not live (U2 precedent)
    if (!isfinite(dt) || !isfinite(gx) || !isfinite(gy) || !isfinite(bounds)) return 1;
    if (dt <= 0.0f || bounds <= 0.0f) return 1;
    if (!nh3d_part_iarg_ensure(h)) return 1;   // args buffer (latched)
    // Write the args (the in-place update - the CPU-side validation happens at
    // the write: ceil from the SAME validated seeded count the step entry uses).
    uint32_t cnt = (uint32_t)g_3d_part_count;
    uint32_t wg = (cnt + (uint32_t)NH3D_COMPUTE_WORKGROUP - 1u) / (uint32_t)NH3D_COMPUTE_WORKGROUP;
    uint32_t args3[4] = { wg, 1u, 1u, 0u };
    wgpuQueueWriteBuffer(h->queue, g_3d_part_iargs, 0, args3, 12);
    // Write the params uniform (IDENTICAL to the step entry: PParams field
    // offsets dt@0, gx@4, gy@8, bounds@12, count@16 - the kernel guard's source).
    float ub[8];
    ub[0] = dt; ub[1] = gx; ub[2] = gy; ub[3] = bounds;
    ub[4] = 0.0f; ub[5] = 0.0f; ub[6] = 0.0f; ub[7] = 0.0f;
    memcpy(&ub[4], &cnt, sizeof(cnt));
    wgpuQueueWriteBuffer(h->queue, g_3d_part_ub, 0, ub, sizeof(ub));
    // Encode (the probe-verified pass shape): ONE command encoder carries the
    // compute pass (setPipeline -> setBindGroup -> DispatchWorkgroupsIndirect ->
    // end). The R128 kernel + bind group ride VERBATIM (the only change is the
    // dispatch call).
    int genE = nh3d_error_gen();
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    WGPUComputePassDescriptor cpd = WGPU_COMPUTE_PASS_DESCRIPTOR_INIT;
    WGPUComputePassEncoder cp = wgpuCommandEncoderBeginComputePass(enc, &cpd);
    if (cp == NULL) { wgpuCommandEncoderRelease(enc); return 1; }
    wgpuComputePassEncoderSetPipeline(cp, g_3d_pipe_part);
    wgpuComputePassEncoderSetBindGroup(cp, 0, g_3d_part_bg, 0, NULL);
    wgpuComputePassEncoderDispatchWorkgroupsIndirect(cp, g_3d_part_iargs, 0);
    wgpuComputePassEncoderEnd(cp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the R127 discipline: a dirty Finish releases the
    // handle and NEVER submits it).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 1;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}
// ---- Arc C deepening part 5: GPU skinning consumer -------------------------------
// See render3d_common.h's part-5 section for the FULL contract record (the
// Phase-0 probe verdicts - the compute-written bone-matrix SUPPORT verdict +
// capacity math, the four consumption-path verdicts + the choice rationale,
// the intra-frame chaining verdict (single-encoder two-pass EXACT; unfenced
// back-to-back submits STALE), the error matrix; conventions table; failure
// contract; cap-bit decision; neutrality). The mechanism underpinning the
// fail-closed creation is the R117/R125/R126/R127/R128/R129 dual-path surface
// verbatim: the device error callback captures Path-A errors; every creation
// window below is gated on the nh3d_error_gen() counter delta; handles from a
// dirty window are released + NEVER used (using one aborts at submit via Path
// B - re-proven in this arc's missing-VERTEX/INDEX-usage probes). The over-
// limit DIRECT dispatch class is CAPTURABLE at Finish (unlike the R129
// INDIRECT args class, which is SILENT), so the CPU count guards plus the
// encode-window gate cover it.

// The FIXED palette kernel (documented conventions): ONE thread per joint;
// palette[j] = poses[j] * invbind[j] (WGSL column-major mat4 multiply - the
// CPU mirror must use element(row r, col c) = m[4*c + r] and
// (A*B)[r][c] = sum_k A[r][k]*B[k][c]). Guarded j >= params.njoints. The
// dyadic-exact schedule (identity / 90-deg rotY / power-of-two translations)
// keeps every product/sum exact, so the readback oracle is BIT-EXACT (no FMA
// exposure reaches it - the P0 probe proved this on real Metal). Entry point
// "cs_main" (the house conventional name; ONE module per kernel - the P0 probe
// caught that a single module hosting two entry points over the SAME @group(0)
// binding space with different types TRAPS at dispatch despite clean parse +
// pipeline creation).
static const char kSkinPaletteWgsl[] =
    "struct SParams { njoints: u32, nverts: u32, pad0: u32, pad1: u32 };\n"
    "@group(0) @binding(0) var<storage, read_write> poses: array<mat4x4<f32>>;\n"
    "@group(0) @binding(1) var<storage, read_write> invbind: array<mat4x4<f32>>;\n"
    "@group(0) @binding(2) var<storage, read_write> palette: array<mat4x4<f32>>;\n"
    "@group(0) @binding(3) var<uniform> params: SParams;\n"
    "@compute @workgroup_size(64)\n"
    "fn cs_main(@builtin(global_invocation_id) gid: vec3u) {\n"
    "    let j = gid.x;\n"
    "    if (j >= params.njoints) { return; }\n"
    "    palette[j] = poses[j] * invbind[j];\n"
    "}\n";

// The FIXED vertex-skin kernel (documented conventions): ONE thread per vertex;
// p' = sum_k w_k * (palette[b_k] * vec4(p,1)).xyz over k in [0,4) (attrs stride
// 8 f32: w0..w3 then b0..b3 as f32); a contribution is SKIPPED when w == 0.0 OR
// b >= njoints (structural hygiene - the setup-time idx < nv validation is the
// load-bearing CPU guard for the INDEX stream; the caller supplies valid bone
// indices for correct skinning). Normals follow the linear part WITHOUT
// renormalization (documented deviation from the CPU mesh_transform lane - sqrt
// has no exact oracle; renormalization deferred as a gap item); uv passes
// through. Guarded i >= params.nverts. DETERMINISTIC: one writer per element,
// fixed loop order, NO atomics.
static const char kSkinVertsWgsl[] =
    "struct SParams { njoints: u32, nverts: u32, pad0: u32, pad1: u32 };\n"
    "@group(0) @binding(0) var<storage, read_write> vin: array<f32>;\n"
    "@group(0) @binding(1) var<storage, read_write> attrs: array<f32>;\n"
    "@group(0) @binding(2) var<storage, read_write> pal: array<mat4x4<f32>>;\n"
    "@group(0) @binding(3) var<storage, read_write> vout: array<f32>;\n"
    "@group(0) @binding(4) var<uniform> params: SParams;\n"
    // Arc C deepening part 24 (skinning-lane base-uv1): the uv1 provision -
    // bindings 5/6 carry the OPTIONAL uv1 stream (stride 2 f32 per vertex) and
    // its passthrough output. PURE COPY riding the LBS kernel (one writer per
    // element, fixed loop order, no atomics - the determinism contract); the
    // copy runs UNCONDITIONALLY every dispatch (vin1 zero-filled -> vout1
    // zero-filled - the BE2 teeth's landing zone), so a pose after a uv1
    // upload always refreshes vout1.
    "@group(0) @binding(5) var<storage, read_write> vin1: array<f32>;\n"
    "@group(0) @binding(6) var<storage, read_write> vout1: array<f32>;\n"
    "@compute @workgroup_size(64)\n"
    "fn cs_main(@builtin(global_invocation_id) gid: vec3u) {\n"
    "    let i = gid.x;\n"
    "    if (i >= params.nverts) { return; }\n"
    "    let vb = 8u * i;\n"
    "    let p = vec3f(vin[vb], vin[vb + 1u], vin[vb + 2u]);\n"
    "    let n = vec3f(vin[vb + 3u], vin[vb + 4u], vin[vb + 5u]);\n"
    "    var acc = vec3f(0.0);\n"
    "    var nacc = vec3f(0.0);\n"
    "    for (var k = 0u; k < 4u; k = k + 1u) {\n"
    "        let w = attrs[vb + k];\n"
    "        let b = u32(attrs[vb + 4u + k]);\n"
    "        if (w != 0.0 && b < params.njoints) {\n"
    "            let m = pal[b];\n"
    "            acc = acc + w * (m * vec4f(p, 1.0)).xyz;\n"
    "            nacc = nacc + w * (m * vec4f(n, 0.0)).xyz;\n"
    "        }\n"
    "    }\n"
    "    vout[vb] = acc.x;\n"
    "    vout[vb + 1u] = acc.y;\n"
    "    vout[vb + 2u] = acc.z;\n"
    "    vout[vb + 3u] = nacc.x;\n"
    "    vout[vb + 4u] = nacc.y;\n"
    "    vout[vb + 5u] = nacc.z;\n"
    "    vout[vb + 6u] = vin[vb + 6u];\n"
    "    vout[vb + 7u] = vin[vb + 7u];\n"
    "    let ub = 2u * i;\n"
    "    vout1[ub] = vin1[ub];\n"
    "    vout1[ub + 1u] = vin1[ub + 1u];\n"
    "}\n";

// The FIXED skinning render stage (documented conventions): vs_skin consumes
// the mesh lane's stride-32 vertex layout (pos @location(0) vec3f @0, nrm
// @location(1) vec3f @12, uv @location(2) vec2f @24 - the mesh_flatten output
// format) and maps clip = vp * vec4(pos,1) (vp rides the uniform, column-major
// - the view_proj convention). PART 7 (shading integration - the R130 flat-
// color seam closes here): the skinned normal rides as interpolant @location(1)
// and fs_skin applies the MESH LANE'S Lambert vocabulary. PART 8 (shadow-slot
// variant - the R132-priced gap item lands here): vs_skin ALSO maps the
// light-space position lsp = lvp * vec4(pos,1) (interpolant @location(2)) and
// fs_skin multiplies the lit color by the BINARY shadow factor sampled from
// the engine's SHARED slot-0 shadow map - the fs_mesh composition VERBATIM:
//   c = albedo * (ambient + (1 - ambient) * max(dot(normalize(nrm), light), 0)) * sh
//   sh = textureSampleCompare(shadow_tex, csamp, su, lsp.xy remapped, lsp.z - bias)
// (the su remap + the bias subtraction + the Less comparison are the fs_mesh
// conventions exactly - one shadow-consumption vocabulary across both lanes).
// PART 10 (Arc C deepening part 10 - the skinning-lane MATERIAL vocabulary,
// the R135 gap-list item #3): fs_skin now mirrors the mesh lane's R134
// material composition - albedo-factor x atlas texel (GATED by the texon
// knob below), emission ADDED LAST (never multiplied), and the KHR
// unlit flag bypassing the lighting term AND the shadow modulation entirely
// (the fs_mesh semantics verbatim). The material STATE rides the engine's
// SHARED MatU uniform (g_3d_matub - binding 4; the SAME buffer object the
// mesh lane binds at ITS binding 6), so the R107/R112/R134/R135 setter family
// (nh3d_set_material / _emission / _unlit) spans BOTH lanes with ZERO new
// state sources - the shadow-resource sharing precedent (part 8) applied to
// materials. The ALBEDO FACTOR is the render call's `color` parameter (the
// lane's established per-call albedo channel - the mesh lane carries its
// albedo in MatU only because it has NO per-draw color parameter; both lanes
// implement ONE vocabulary "albedo factor x texel + emission + unlit bypass",
// the factor's SOURCE differs by lane necessity - documented deviation).
// TEXTURE GATING (the part-10 design call, probe-evidenced): the atlas
// consumption is GATED by su.texon (the renamed pad0 slot @92 - NO size
// change; uploaded from the g_3d_skin_tex module state, DEFAULT OFF) because
// the skinning lane NEVER sampled a texture before this arc - an always-on
// multiply would NOT be neutral for existing consumers (their witness uv's
// land on non-white atlas tiles - the harness atlas is RED/BLUE/GRAY with no
// white tile), whereas the mesh lane's atlas consumption has been unconditional
// since round 100 (its neutrality came from the default WHITE albedo factor,
// not from the atlas). DEFAULT-STATE DEGENERACY (the neutrality mechanism,
// probe-measured framediff=0 old-vs-new on real Metal/v29): texon=0 + zero
// emission + unlit off reduces the new body to the pre-part-10 computation
// VALUE-FOR-VALUE (the texon branch skips the multiply; x + vec3f(0,0,0) is
// IEEE-exact; the unlit branch is not taken). BINDING TABLE (group 0; the
// part-10 extension of the part-8 four-entry lane - the skinning pipeline
// keeps its OWN bind-group layout variant but binds the SAME shared resource
// handles the mesh lane captures - the probe proved cross-bind-group sharing
// clean on real Metal/v29, including a second group over the same handles):
//   0: var<uniform> su: SkinU      (Vertex|Fragment) - 176B (UNCHANGED size):
//      vp mat4@0, color/albedo vec4@64, light lr/lg/lb f32@80..91 + TEXON@92
//      (the part-10 rename of pad0 - the R134 pad4->unlit / R135 pad0->alpha
//      precedent, codegen-neutral), ambient f32@96 + pads@100..111, lvp
//      mat4@112..175 (the part-8 field - the MatU/FogP/SkinU explicit-pad
//      pattern, no padding trap; the C-side offsets are predictable). lvp
//      rides the STANDING slot-0 shadow state (nh3d_shadow_viewproj_at(0) -
//      the same builder the shadow pass uploads; the caller never supplies it,
//      mirroring the mesh lane's VP uniform).
//   1: var shadow_tex: texture_depth_2d (Fragment) - the engine's SHARED slot-0
//      shadow map (g_3d_shview; TextureBinding usage live since R98/R100 - the
//      R132 probe artifact: a RenderAttachment-only source fails the bind group
//      as a CAPTURABLE set_bind_group error, probe-verified this round).
//   2: var csamp: sampler_comparison   (Fragment) - the engine's SHARED Less
//      comparison sampler (g_3d_svsamp).
//   3: var<uniform> biasu: BiasU       (Fragment) - the engine's SHARED 8B
//      bias uniform (g_3d_biasub), uploaded per draw from the STANDING slot-0
//      bias knob (g_3d_shl_bias[0] - the mesh lane's per-draw upload pattern;
//      the BIAS-KNOB POLICY: the skinning lane READS the standing knob and
//      carries NO knob of its own - the bias is a property of how the shared
//      shadow map is CONSUMED, so a separate skinning bias would fork the
//      convention into two sources of truth for the same comparison).
//   4: var<uniform> matu: MatU       (Fragment) - the engine's SHARED 64B
//      material uniform (g_3d_matub - the SAME buffer object the mesh lane
//      binds at binding 6; fs_skin reads er/eg/eb + unlit ONLY - the ar/ag/ab/
//      alpha/metallic/roughness/cam* fields are the mesh lane's/PBR's and this
//      stage ignores them; uploaded per skin-render draw from the SAME module
//      state the mesh lane uploads from - cam* zeroed, the skin lane consuming
//      no camera-dependent field).
//   5: var tex: texture_2d<f32>     (Fragment) - the engine's SHARED atlas view
//      (h->atlas_view - the SAME handle the mesh lane binds at binding 1;
//      Float sampleType + 2D, the mesh lane's entry shape verbatim).
//   6: var samp: sampler            (Fragment) - the engine's SHARED filtering
//      sampler (h->sampler - the SAME handle the mesh lane binds at binding 2;
//      Filtering type, the mesh lane's entry shape verbatim).
// ALWAYS-ON DECISION (the part-8 design call, probe-evidenced): the shadow
// sampling is UNCONDITIONAL - the faithful analogue of the mesh lane's binary
// shadow treatment (fs_mesh samples unconditionally since round 100; its
// neutrality comes from the creation-time all-lit clear, NOT a knob). The
// part-10 material additions follow the SAME philosophy WHEREVER neutral
// (emission/unlit ride the shared MatU whose DEFAULT state is inert) and the
// KNOB pattern where neutrality requires it (texon - the atlas multiply cannot
// be neutral by default-state alone for this lane, see TEXTURE GATING above).
// NEUTRALITY MECHANISM (three layers): (i) an all-lit shadow map reads factor
// 1.0 everywhere -> c * 1.0 = c BYTE-EXACT (IEEE multiply by 1.0) -> output
// identical to the pre-part-7 unshadowed shade (the R132-priced degeneration,
// probe-verified exact); (ii) texon=0 + zero emission + unlit off (the DEFAULT
// module state) reduces the part-10 body to the pre-part-10 body value-for-
// value (probe-measured framediff=0 old-vs-new on real Metal/v29); (iii)
// consumers that never call the part-5 entries are byte-identical by
// construction (the lane is opt-in by lane usage). The pre-part-10 SK/SL/SM
// baselines stay byte-identical because the harness runs them at the default
// material state (verified by the full-run measured diff). The light DIRECTION
// is caller-normalized (the fs_mesh vp.light convention). NORMAL HANDLING (the
// part-7 probe record): the compute kernel keeps the LINEAR-part-only normal
// (the R130 deviation stands - the readback oracle stays bit-exact) and the
// FRAGMENT stage normalizes (fs_mesh parity); the probe measured WGSL
// normalize() == the CPU n/sqrtf(x*x+y*y+z*z) mirror BIT-EXACT on 12/16 probes
// incl. chords and non-dyadic inputs, worst case ONE ulp (maxrel 1.03e-7),
// zero-vector NaN on BOTH sides - and EXACT on unit axis-aligned normals
// (dot((0,0,1),(0,0,1))=1, sqrt(1)=1, div-by-1 exact), so the shipped oracles
// (axis-aligned normals + axis-aligned lights -> dot in {-1,0,1} exact) need NO
// tolerance band. SLOT SCOPE: the skinning lane consumes the SLOT-0 standing
// shadow state only (slot selection is a follow-up gap item). Probe-verified
// GREEN end-to-end (R130: the deforming strip; part 7: the shaded response -
// lit/unlit quads at EXACT predicted bytes, UNORM store round-to-nearest
// confirmed: 63.75 -> 64; part 8: the shadow-slot binding shape over the
// engine's shared resources + the all-lit degeneration + the dyadic-exact
// shadow witness; part 10: the shared-handle material binding + the exact
// albedo/emission/unlit oracles + the old-vs-new framediff=0 degeneracy +
// the alpha-variant shape - the P0 probe record, /tmp probe artifact).
static const char kSkinRenderWgsl[] =
    "struct BiasU { bias: f32 };\n"
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) nrm: vec3f, @location(2) lsp: vec4f };\n"
    "struct SkinU {\n"
    "  vp: mat4x4<f32>,\n"
    "  color: vec4f,\n"
    "  lr: f32, lg: f32, lb: f32, texon: f32,\n"
    "  ambient: f32, base_uv1: f32, pad2: f32, pad3: f32,\n"
    "  lvp: mat4x4<f32>,\n"
    "};\n"
    "@group(0) @binding(0) var<uniform> su: SkinU;\n"
    "@group(0) @binding(1) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(2) var csamp: sampler_comparison;\n"
    "@group(0) @binding(3) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(4) var<uniform> matu: MatU;\n"
    "@group(0) @binding(5) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(6) var samp: sampler;\n"
    "@vertex fn vs_skin(@location(0) p: vec3f, @location(1) n: vec3f, @location(2) uv: vec2f) -> VOut {\n"
    "    var o: VOut;\n"
    "    o.pos = su.vp * vec4f(p, 1.0);\n"
    "    o.uv = uv;\n"
    "    o.nrm = n;\n"
    "    o.lsp = su.lvp * vec4f(p, 1.0);\n"
    "    return o;\n"
    "}\n"
    // PART 10 material composition (the fs_mesh R134 body mirrored onto the
    // skinning lane): albedo factor x atlas texel WHEN texon (the gate - see
    // TEXTURE GATING above); emission ADDED LAST (never multiplied); unlit
    // bypasses the lighting term AND the shadow modulation (early return
    // BEFORE the shadow sample - the fs_mesh convention verbatim). The
    // DEFAULT-STATE DEGENERACY (texon=0 / zero emission / unlit off) reduces
    // the body to the pre-part-10 computation value-for-value (probe-measured
    // framediff=0 on real Metal/v29).
    "@fragment fn fs_skin(i: VOut) -> @location(0) vec4f {\n"
    "    let texc = textureSample(tex, samp, i.uv);\n"
    "    var alb = su.color.rgb;\n"
    "    if (su.texon > 0.5) { alb = su.color.rgb * texc.rgb; }\n"
    "    let emv = vec3f(matu.er, matu.eg, matu.eb);\n"
    "    if (matu.unlit > 0.5) { return vec4f(alb + emv, su.color.a); }\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vec3f(su.lr, su.lg, su.lb)), 0.0);\n"
    "    let suv = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, suv, i.lsp.z - biasu.bias);\n"
    "    let c = alb * (su.ambient + (1.0 - su.ambient) * lam) * sh + emv;\n"
    "    return vec4f(c, su.color.a);\n"
    "}\n";

// PART 10 (Arc C deepening part 10): the TRANSPARENT skinning-variant WGSL -
// the kSkinRenderWgsl body with ONE addition: fs_skin_alpha composes the
// EFFECTIVE COVERAGE and emits it as the output alpha on EVERY return path
// (unlit AND lit). Coverage: texon ON -> clamp(su.color.a x texc.a, 0, 1)
// (the sw3d lane's ea composition / the mesh lane's fs_mesh_alpha formula with
// the lane's albedo source swapped - su.color.a in place of matu.alpha);
// texon OFF -> su.color.a (the gate's inert-texel parity). The hardware blend
// state on the variant's color target (SrcAlpha / OneMinusSrcAlpha / Add -
// STRAIGHT alpha, the mesh lane's R135 convention verbatim) computes the
// src-over composite. SEPARATE source string (the kMesh3dAlphaWgsl isolation
// precedent): the DEFAULT module string is NEVER touched by this lane, so
// opaque consumers (color.a >= 1.0 - the selection rule below) are
// byte-identical by construction. PRE-VERIFIED on macOS arm64 / wgpu-native
// v29 via the standalone real-Metal probe BEFORE wiring (the house abort
// trap): the variant pipeline over the skinning layout + the SHARED bind
// group, the closed-form src-over oracles (canvas/overlay/stacking at dyadic
// coverage), the depth-write-OFF + test-RETAINED pair (color-discriminated -
// the probe's depth-copy artifact made the readback route unavailable
// standalone; the ENGINE's nh3d_depth_readback is production-proven and the
// host-depth-check SC section pins the no-write via it), and the selection-
// rule neutrality (a=1.0 keeps the opaque path). Probe record: the part-10
// P0 findings in render3d_common.h's part-10 section.
static const char kSkinRenderAlphaWgsl[] =
    "struct BiasU { bias: f32 };\n"
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) nrm: vec3f, @location(2) lsp: vec4f };\n"
    "struct SkinU {\n"
    "  vp: mat4x4<f32>,\n"
    "  color: vec4f,\n"
    "  lr: f32, lg: f32, lb: f32, texon: f32,\n"
    "  ambient: f32, base_uv1: f32, pad2: f32, pad3: f32,\n"
    "  lvp: mat4x4<f32>,\n"
    "};\n"
    "@group(0) @binding(0) var<uniform> su: SkinU;\n"
    "@group(0) @binding(1) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(2) var csamp: sampler_comparison;\n"
    "@group(0) @binding(3) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(4) var<uniform> matu: MatU;\n"
    "@group(0) @binding(5) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(6) var samp: sampler;\n"
    "@vertex fn vs_skin(@location(0) p: vec3f, @location(1) n: vec3f, @location(2) uv: vec2f) -> VOut {\n"
    "    var o: VOut;\n"
    "    o.pos = su.vp * vec4f(p, 1.0);\n"
    "    o.uv = uv;\n"
    "    o.nrm = n;\n"
    "    o.lsp = su.lvp * vec4f(p, 1.0);\n"
    "    return o;\n"
    "}\n"
    // fs_skin_alpha: the fs_skin body plus the coverage composition (cov
    // computed BEFORE the unlit branch so BOTH paths emit it; the lit path's
    // lighting/shadow terms are UNCHANGED - coverage rides the output alpha,
    // never the color terms - the fs_mesh_alpha convention verbatim).
    "@fragment fn fs_skin_alpha(i: VOut) -> @location(0) vec4f {\n"
    "    let texc = textureSample(tex, samp, i.uv);\n"
    "    var alb = su.color.rgb;\n"
    "    var cov = su.color.a;\n"
    "    if (su.texon > 0.5) { alb = su.color.rgb * texc.rgb; cov = clamp(su.color.a * texc.a, 0.0, 1.0); }\n"
    "    let emv = vec3f(matu.er, matu.eg, matu.eb);\n"
    "    if (matu.unlit > 0.5) { return vec4f(alb + emv, cov); }\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vec3f(su.lr, su.lg, su.lb)), 0.0);\n"
    "    let suv = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, suv, i.lsp.z - biasu.bias);\n"
    "    let c = alb * (su.ambient + (1.0 - su.ambient) * lam) * sh + emv;\n"
    "    return vec4f(c, cov);\n"
    "}\n";

// Arc C deepening part 24 (skinning-lane base-uv1): the OPAQUE uv1-variant
// WGSL - the kSkinRenderWgsl body with TWO additions: (i) the vertex stage
// consumes a FOURTH attribute @location(3) uv1: vec2f (the SECOND stride-8
// vertex buffer - the compute lane's vout1 passthrough output) and carries it
// as the interpolant @location(3); (ii) the fragment stage's gated atlas
// sample rides i.uv1 INSTEAD of i.uv (the mesh lane's R142-R148 base_tex_uv1
// semantics realized on the skinning lane - the base-color texel routes
// through uv1). Everything else is VERBATIM from the binary variant (the
// material composition / unlit bypass / Lambert+shadow-slot vocabulary - one
// shading vocabulary across all four skin pipelines). SELECTION (the render
// entry): this variant draws ONLY when base_uv1_eff = (the engine's SHARED
// g_3d_base_tex_uv1 material state) AND (the uv1 PRESENCE latch set by
// nh3d_compute_skin_uv1) - so the in-shader coordinate is always real uv1
// data (the structural-gate precedent verbatim: the mesh lane's routing rule
// guarantees the flag rides 1.0 ONLY when every vertex carries the presence
// flag). The variant wraps the SHARED g_3d_skinr_play layout + g_3d_skinr_bg
// (ZERO new capture sites - the R135 alpha variant's shape verbatim; the
// resize rebuild recaptures the shared group for ALL variants at once). The
// DEFAULT module strings are NEVER touched by this lane (the round-103/R135
// variant-isolation precedent): consumers without uv1 stay on the binary
// pipeline BYTE-IDENTICALLY. NO failed latch (the nh3d_skinalpha_ensure
// shape: a failed creation fails ONLY the uv1 draw closed - rc 1 - and retries
// on the next call; the binary lane is never poisoned).
static const char kSkinRenderUv1Wgsl[] =
    "struct BiasU { bias: f32 };\n"
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) nrm: vec3f, @location(2) lsp: vec4f, @location(3) uv1: vec2f };\n"
    "struct SkinU {\n"
    "  vp: mat4x4<f32>,\n"
    "  color: vec4f,\n"
    "  lr: f32, lg: f32, lb: f32, texon: f32,\n"
    "  ambient: f32, base_uv1: f32, pad2: f32, pad3: f32,\n"
    "  lvp: mat4x4<f32>,\n"
    "};\n"
    "@group(0) @binding(0) var<uniform> su: SkinU;\n"
    "@group(0) @binding(1) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(2) var csamp: sampler_comparison;\n"
    "@group(0) @binding(3) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(4) var<uniform> matu: MatU;\n"
    "@group(0) @binding(5) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(6) var samp: sampler;\n"
    "@vertex fn vs_skin(@location(0) p: vec3f, @location(1) n: vec3f, @location(2) uv: vec2f, @location(3) uv1: vec2f) -> VOut {\n"
    "    var o: VOut;\n"
    "    o.pos = su.vp * vec4f(p, 1.0);\n"
    "    o.uv = uv;\n"
    "    o.nrm = n;\n"
    "    o.lsp = su.lvp * vec4f(p, 1.0);\n"
    "    o.uv1 = uv1;\n"
    "    return o;\n"
    "}\n"
    // fs_skin_uv1: the fs_skin body with the gated atlas sample riding i.uv1
    // (the ONE substitution - everything else VERBATIM, so a texon=0 draw is
    // value-for-value identical to the binary variant's flat-factor path).
    "@fragment fn fs_skin_uv1(i: VOut) -> @location(0) vec4f {\n"
    "    let texc = textureSample(tex, samp, i.uv1);\n"
    "    var alb = su.color.rgb;\n"
    "    if (su.texon > 0.5) { alb = su.color.rgb * texc.rgb; }\n"
    "    let emv = vec3f(matu.er, matu.eg, matu.eb);\n"
    "    if (matu.unlit > 0.5) { return vec4f(alb + emv, su.color.a); }\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vec3f(su.lr, su.lg, su.lb)), 0.0);\n"
    "    let suv = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, suv, i.lsp.z - biasu.bias);\n"
    "    let c = alb * (su.ambient + (1.0 - su.ambient) * lam) * sh + emv;\n"
    "    return vec4f(c, su.color.a);\n"
    "}\n";

// Arc C deepening part 24: the TRANSPARENT uv1-variant WGSL - the
// kSkinRenderAlphaWgsl body with the SAME two additions as the opaque uv1
// variant (the @location(3) uv1 attribute + interpolant; the gated atlas
// sample riding i.uv1). fs_skin_alpha_uv1 composes the coverage EXACTLY as
// fs_skin_alpha does (texon ON -> clamp(color.a x texc.a, 0, 1) with texc
// sampled at uv1; texon OFF -> color.a) - the coverage rides the output alpha,
// never the color terms. The blend state on the variant's color target is the
// binary alpha variant's STRAIGHT-alpha src-over pair (SrcAlpha /
// OneMinusSrcAlpha / Add - the mesh lane's R135 convention verbatim; applied
// at PIPELINE creation below, not in the shader). SELECTION: color.a < 1.0
// AND base_uv1_eff. NO failed latch (retryable - the nh3d_skinalpha_ensure
// shape).
static const char kSkinRenderAlphaUv1Wgsl[] =
    "struct BiasU { bias: f32 };\n"
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) nrm: vec3f, @location(2) lsp: vec4f, @location(3) uv1: vec2f };\n"
    "struct SkinU {\n"
    "  vp: mat4x4<f32>,\n"
    "  color: vec4f,\n"
    "  lr: f32, lg: f32, lb: f32, texon: f32,\n"
    "  ambient: f32, base_uv1: f32, pad2: f32, pad3: f32,\n"
    "  lvp: mat4x4<f32>,\n"
    "};\n"
    "@group(0) @binding(0) var<uniform> su: SkinU;\n"
    "@group(0) @binding(1) var shadow_tex: texture_depth_2d;\n"
    "@group(0) @binding(2) var csamp: sampler_comparison;\n"
    "@group(0) @binding(3) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(4) var<uniform> matu: MatU;\n"
    "@group(0) @binding(5) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(6) var samp: sampler;\n"
    "@vertex fn vs_skin(@location(0) p: vec3f, @location(1) n: vec3f, @location(2) uv: vec2f, @location(3) uv1: vec2f) -> VOut {\n"
    "    var o: VOut;\n"
    "    o.pos = su.vp * vec4f(p, 1.0);\n"
    "    o.uv = uv;\n"
    "    o.nrm = n;\n"
    "    o.lsp = su.lvp * vec4f(p, 1.0);\n"
    "    o.uv1 = uv1;\n"
    "    return o;\n"
    "}\n"
    // fs_skin_alpha_uv1: the fs_skin_alpha body with the gated atlas sample
    // riding i.uv1 (the ONE substitution - the coverage composition and both
    // return paths VERBATIM).
    "@fragment fn fs_skin_alpha_uv1(i: VOut) -> @location(0) vec4f {\n"
    "    let texc = textureSample(tex, samp, i.uv1);\n"
    "    var alb = su.color.rgb;\n"
    "    var cov = su.color.a;\n"
    "    if (su.texon > 0.5) { alb = su.color.rgb * texc.rgb; cov = clamp(su.color.a * texc.a, 0.0, 1.0); }\n"
    "    let emv = vec3f(matu.er, matu.eg, matu.eb);\n"
    "    if (matu.unlit > 0.5) { return vec4f(alb + emv, cov); }\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vec3f(su.lr, su.lg, su.lb)), 0.0);\n"
    "    let suv = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let sh = textureSampleCompare(shadow_tex, csamp, suv, i.lsp.z - biasu.bias);\n"
    "    let c = alb * (su.ambient + (1.0 - su.ambient) * lam) * sh + emv;\n"
    "    return vec4f(c, cov);\n"
    "}\n";

// ---- Arc C deepening part 28 (skinned CASCADE consumption): the FOUR cascade
// skin RENDER variants. THE DESIGN (the mesh lane's part-20 dedicated-layout
// precedent applied to the skinning lane): a PARALLEL cascade lane - these
// SEPARATE source strings (the round-103/R135 variant-isolation precedent: the
// four BINARY module strings above are NEVER touched by this lane, so every
// knob-OFF consumer stays byte-identical BY CONSTRUCTION) over a DEDICATED
// 9-entry bind-group layout (g_3d_skinr_casc_blay) + a DEDICATED bind group
// (g_3d_skinr_bg_casc) + a DEDICATED 16B CascU uniform (g_3d_skinr_cascub -
// the stride-32 cascade lane's g_3d_cascub stays untouched). BINDING TABLE
// (the layout's single source of truth - the entry order MIRRORS it EXACTLY,
// the R143 silent-wrong class): 0 su (V|F - vp AND lvp ride the vertex stage),
// 1 shadow_tex0 (cascade RANGE-0 view), 2 shadow_tex1 (cascade RANGE-1 view),
// 3 csamp (comparison), 4 biasu, 5 matu, 6 tex (atlas), 7 samp (filtering),
// 8 casc (CascU). The BINARY map is NOT bound here (the cascade stage samples
// ONLY the two range maps - the fs_mesh_cascade convention verbatim). THE
// SHADOW BLOCK: the fs_mesh_cascade selection + crossfade VERBATIM (op order
// included - the per-range rz mappings, the biased reference per range, the
// boundary crossfade); vd = casc.near + lsp.z * (casc.far - casc.near) rides
// the slot's FULL-RANGE lvp AFFINE-EXACTLY under the ortho projection (the
// binary lane's vs_skin already carries the full-range lvp - UNCHANGED, the
// R153 feasibility point-1 confirmation). Everything ELSE (material
// composition / unlit bypass / coverage / uv routing) is VERBATIM from the
// corresponding binary variant - ONE shading vocabulary across all eight skin
// pipelines. SELECTION (the render entry): the cascade dimension rides the
// engine's SHARED slot-0 cascade knob g_3d_shl_casc_on[0] (the skin lane READS
// the standing knob and carries NO knob of its own - the bias-knob policy
// verbatim); DEFAULT OFF -> the binary lane BYTE-IDENTICAL.
static const char kSkinRenderCascWgsl[] =
    "struct BiasU { bias: f32 };\n"
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) nrm: vec3f, @location(2) lsp: vec4f };\n"
    "struct SkinU {\n"
    "  vp: mat4x4<f32>,\n"
    "  color: vec4f,\n"
    "  lr: f32, lg: f32, lb: f32, texon: f32,\n"
    "  ambient: f32, base_uv1: f32, pad2: f32, pad3: f32,\n"
    "  lvp: mat4x4<f32>,\n"
    "};\n"
    // CascU: four plain f32 fields (the FogP/MatU no-padding-trap pattern;
    // offsets 0..12, size 16 - the C-side upload order matches exactly):
    // near/far = the slot's FULL-RANGE view distances (the routing
    // linearization), mid = the split distance, band = the blend-band
    // half-width (all derived from the slot's CURRENT state at upload time).
    "struct CascU { near: f32, far: f32, mid: f32, band: f32 };\n"
    "@group(0) @binding(0) var<uniform> su: SkinU;\n"
    "@group(0) @binding(1) var shadow_tex0: texture_depth_2d;\n"
    "@group(0) @binding(2) var shadow_tex1: texture_depth_2d;\n"
    "@group(0) @binding(3) var csamp: sampler_comparison;\n"
    "@group(0) @binding(4) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(5) var<uniform> matu: MatU;\n"
    "@group(0) @binding(6) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(7) var samp: sampler;\n"
    "@group(0) @binding(8) var<uniform> casc: CascU;\n"
    "@vertex fn vs_skin(@location(0) p: vec3f, @location(1) n: vec3f, @location(2) uv: vec2f) -> VOut {\n"
    "    var o: VOut;\n"
    "    o.pos = su.vp * vec4f(p, 1.0);\n"
    "    o.uv = uv;\n"
    "    o.nrm = n;\n"
    "    o.lsp = su.lvp * vec4f(p, 1.0);\n"
    "    return o;\n"
    "}\n"
    // fs_skin_casc: the fs_skin body with the single binary textureSampleCompare
    // replaced by the fs_mesh_cascade selection + crossfade (the material
    // composition / unlit bypass / output alpha VERBATIM - the lit path's
    // lighting term unchanged).
    "@fragment fn fs_skin_casc(i: VOut) -> @location(0) vec4f {\n"
    "    let texc = textureSample(tex, samp, i.uv);\n"
    "    var alb = su.color.rgb;\n"
    "    if (su.texon > 0.5) { alb = su.color.rgb * texc.rgb; }\n"
    "    let emv = vec3f(matu.er, matu.eg, matu.eb);\n"
    "    if (matu.unlit > 0.5) { return vec4f(alb + emv, su.color.a); }\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vec3f(su.lr, su.lg, su.lb)), 0.0);\n"
    "    let suv = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let vd = casc.near + i.lsp.z * (casc.far - casc.near);\n"
    "    var sh = 0.0;\n"
    "    if (vd < casc.mid - casc.band) {\n"
    "        let rz = (vd - casc.near) / (casc.mid + casc.band - casc.near);\n"
    "        sh = textureSampleCompare(shadow_tex0, csamp, suv, rz - biasu.bias);\n"
    "    } else if (vd > casc.mid + casc.band) {\n"
    "        let rz = (vd - (casc.mid - casc.band)) / (casc.far - (casc.mid - casc.band));\n"
    "        sh = textureSampleCompare(shadow_tex1, csamp, suv, rz - biasu.bias);\n"
    "    } else {\n"
    "        let t = clamp((vd - (casc.mid - casc.band)) / (2.0 * casc.band), 0.0, 1.0);\n"
    "        let rz0 = (vd - casc.near) / (casc.mid + casc.band - casc.near);\n"
    "        let rz1 = (vd - (casc.mid - casc.band)) / (casc.far - (casc.mid - casc.band));\n"
    "        let s0 = textureSampleCompare(shadow_tex0, csamp, suv, rz0 - biasu.bias);\n"
    "        let s1 = textureSampleCompare(shadow_tex1, csamp, suv, rz1 - biasu.bias);\n"
    "        sh = s0 + (s1 - s0) * t;\n"
    "    }\n"
    "    let c = alb * (su.ambient + (1.0 - su.ambient) * lam) * sh + emv;\n"
    "    return vec4f(c, su.color.a);\n"
    "}\n";

// PART 28: the TRANSPARENT cascade variant - the kSkinRenderAlphaWgsl body with
// the SAME cascade substitution (fs_skin_alpha_casc: the coverage composition
// rides the output alpha on EVERY return path EXACTLY as fs_skin_alpha does;
// the lit path's shadow term becomes the cascade selection + crossfade).
static const char kSkinRenderAlphaCascWgsl[] =
    "struct BiasU { bias: f32 };\n"
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) nrm: vec3f, @location(2) lsp: vec4f };\n"
    "struct SkinU {\n"
    "  vp: mat4x4<f32>,\n"
    "  color: vec4f,\n"
    "  lr: f32, lg: f32, lb: f32, texon: f32,\n"
    "  ambient: f32, base_uv1: f32, pad2: f32, pad3: f32,\n"
    "  lvp: mat4x4<f32>,\n"
    "};\n"
    "struct CascU { near: f32, far: f32, mid: f32, band: f32 };\n"
    "@group(0) @binding(0) var<uniform> su: SkinU;\n"
    "@group(0) @binding(1) var shadow_tex0: texture_depth_2d;\n"
    "@group(0) @binding(2) var shadow_tex1: texture_depth_2d;\n"
    "@group(0) @binding(3) var csamp: sampler_comparison;\n"
    "@group(0) @binding(4) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(5) var<uniform> matu: MatU;\n"
    "@group(0) @binding(6) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(7) var samp: sampler;\n"
    "@group(0) @binding(8) var<uniform> casc: CascU;\n"
    "@vertex fn vs_skin(@location(0) p: vec3f, @location(1) n: vec3f, @location(2) uv: vec2f) -> VOut {\n"
    "    var o: VOut;\n"
    "    o.pos = su.vp * vec4f(p, 1.0);\n"
    "    o.uv = uv;\n"
    "    o.nrm = n;\n"
    "    o.lsp = su.lvp * vec4f(p, 1.0);\n"
    "    return o;\n"
    "}\n"
    // fs_skin_alpha_casc: the fs_skin_alpha body with the cascade substitution
    // (the coverage composition + both return paths VERBATIM).
    "@fragment fn fs_skin_alpha_casc(i: VOut) -> @location(0) vec4f {\n"
    "    let texc = textureSample(tex, samp, i.uv);\n"
    "    var alb = su.color.rgb;\n"
    "    var cov = su.color.a;\n"
    "    if (su.texon > 0.5) { alb = su.color.rgb * texc.rgb; cov = clamp(su.color.a * texc.a, 0.0, 1.0); }\n"
    "    let emv = vec3f(matu.er, matu.eg, matu.eb);\n"
    "    if (matu.unlit > 0.5) { return vec4f(alb + emv, cov); }\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vec3f(su.lr, su.lg, su.lb)), 0.0);\n"
    "    let suv = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let vd = casc.near + i.lsp.z * (casc.far - casc.near);\n"
    "    var sh = 0.0;\n"
    "    if (vd < casc.mid - casc.band) {\n"
    "        let rz = (vd - casc.near) / (casc.mid + casc.band - casc.near);\n"
    "        sh = textureSampleCompare(shadow_tex0, csamp, suv, rz - biasu.bias);\n"
    "    } else if (vd > casc.mid + casc.band) {\n"
    "        let rz = (vd - (casc.mid - casc.band)) / (casc.far - (casc.mid - casc.band));\n"
    "        sh = textureSampleCompare(shadow_tex1, csamp, suv, rz - biasu.bias);\n"
    "    } else {\n"
    "        let t = clamp((vd - (casc.mid - casc.band)) / (2.0 * casc.band), 0.0, 1.0);\n"
    "        let rz0 = (vd - casc.near) / (casc.mid + casc.band - casc.near);\n"
    "        let rz1 = (vd - (casc.mid - casc.band)) / (casc.far - (casc.mid - casc.band));\n"
    "        let s0 = textureSampleCompare(shadow_tex0, csamp, suv, rz0 - biasu.bias);\n"
    "        let s1 = textureSampleCompare(shadow_tex1, csamp, suv, rz1 - biasu.bias);\n"
    "        sh = s0 + (s1 - s0) * t;\n"
    "    }\n"
    "    let c = alb * (su.ambient + (1.0 - su.ambient) * lam) * sh + emv;\n"
    "    return vec4f(c, cov);\n"
    "}\n";

// PART 28: the OPAQUE uv1 cascade variant - the kSkinRenderUv1Wgsl body with
// the SAME cascade substitution (fs_skin_uv1_casc: the gated atlas sample
// riding i.uv1 + the cascade shadow block; everything else VERBATIM).
static const char kSkinRenderUv1CascWgsl[] =
    "struct BiasU { bias: f32 };\n"
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) nrm: vec3f, @location(2) lsp: vec4f, @location(3) uv1: vec2f };\n"
    "struct SkinU {\n"
    "  vp: mat4x4<f32>,\n"
    "  color: vec4f,\n"
    "  lr: f32, lg: f32, lb: f32, texon: f32,\n"
    "  ambient: f32, base_uv1: f32, pad2: f32, pad3: f32,\n"
    "  lvp: mat4x4<f32>,\n"
    "};\n"
    "struct CascU { near: f32, far: f32, mid: f32, band: f32 };\n"
    "@group(0) @binding(0) var<uniform> su: SkinU;\n"
    "@group(0) @binding(1) var shadow_tex0: texture_depth_2d;\n"
    "@group(0) @binding(2) var shadow_tex1: texture_depth_2d;\n"
    "@group(0) @binding(3) var csamp: sampler_comparison;\n"
    "@group(0) @binding(4) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(5) var<uniform> matu: MatU;\n"
    "@group(0) @binding(6) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(7) var samp: sampler;\n"
    "@group(0) @binding(8) var<uniform> casc: CascU;\n"
    "@vertex fn vs_skin(@location(0) p: vec3f, @location(1) n: vec3f, @location(2) uv: vec2f, @location(3) uv1: vec2f) -> VOut {\n"
    "    var o: VOut;\n"
    "    o.pos = su.vp * vec4f(p, 1.0);\n"
    "    o.uv = uv;\n"
    "    o.nrm = n;\n"
    "    o.lsp = su.lvp * vec4f(p, 1.0);\n"
    "    o.uv1 = uv1;\n"
    "    return o;\n"
    "}\n"
    // fs_skin_uv1_casc: the fs_skin_uv1 body with the cascade substitution (the
    // uv1-routed atlas sample VERBATIM).
    "@fragment fn fs_skin_uv1_casc(i: VOut) -> @location(0) vec4f {\n"
    "    let texc = textureSample(tex, samp, i.uv1);\n"
    "    var alb = su.color.rgb;\n"
    "    if (su.texon > 0.5) { alb = su.color.rgb * texc.rgb; }\n"
    "    let emv = vec3f(matu.er, matu.eg, matu.eb);\n"
    "    if (matu.unlit > 0.5) { return vec4f(alb + emv, su.color.a); }\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vec3f(su.lr, su.lg, su.lb)), 0.0);\n"
    "    let suv = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let vd = casc.near + i.lsp.z * (casc.far - casc.near);\n"
    "    var sh = 0.0;\n"
    "    if (vd < casc.mid - casc.band) {\n"
    "        let rz = (vd - casc.near) / (casc.mid + casc.band - casc.near);\n"
    "        sh = textureSampleCompare(shadow_tex0, csamp, suv, rz - biasu.bias);\n"
    "    } else if (vd > casc.mid + casc.band) {\n"
    "        let rz = (vd - (casc.mid - casc.band)) / (casc.far - (casc.mid - casc.band));\n"
    "        sh = textureSampleCompare(shadow_tex1, csamp, suv, rz - biasu.bias);\n"
    "    } else {\n"
    "        let t = clamp((vd - (casc.mid - casc.band)) / (2.0 * casc.band), 0.0, 1.0);\n"
    "        let rz0 = (vd - casc.near) / (casc.mid + casc.band - casc.near);\n"
    "        let rz1 = (vd - (casc.mid - casc.band)) / (casc.far - (casc.mid - casc.band));\n"
    "        let s0 = textureSampleCompare(shadow_tex0, csamp, suv, rz0 - biasu.bias);\n"
    "        let s1 = textureSampleCompare(shadow_tex1, csamp, suv, rz1 - biasu.bias);\n"
    "        sh = s0 + (s1 - s0) * t;\n"
    "    }\n"
    "    let c = alb * (su.ambient + (1.0 - su.ambient) * lam) * sh + emv;\n"
    "    return vec4f(c, su.color.a);\n"
    "}\n";

// PART 28: the TRANSPARENT uv1 cascade variant - the kSkinRenderAlphaUv1Wgsl
// body with the SAME cascade substitution (fs_skin_alpha_uv1_casc: the coverage
// composition + the uv1-routed base sample VERBATIM).
static const char kSkinRenderAlphaUv1CascWgsl[] =
    "struct BiasU { bias: f32 };\n"
    "struct MatU {\n"
    "  ar: f32, ag: f32, ab: f32, alpha: f32,\n"
    "  metallic: f32, roughness: f32, occ_strength: f32, pad2: f32,\n"
    "  camx: f32, camy: f32, camz: f32, pad3: f32,\n"
    "  er: f32, eg: f32, eb: f32, unlit: f32,\n"
    "};\n"
    "struct VOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f, @location(1) nrm: vec3f, @location(2) lsp: vec4f, @location(3) uv1: vec2f };\n"
    "struct SkinU {\n"
    "  vp: mat4x4<f32>,\n"
    "  color: vec4f,\n"
    "  lr: f32, lg: f32, lb: f32, texon: f32,\n"
    "  ambient: f32, base_uv1: f32, pad2: f32, pad3: f32,\n"
    "  lvp: mat4x4<f32>,\n"
    "};\n"
    "struct CascU { near: f32, far: f32, mid: f32, band: f32 };\n"
    "@group(0) @binding(0) var<uniform> su: SkinU;\n"
    "@group(0) @binding(1) var shadow_tex0: texture_depth_2d;\n"
    "@group(0) @binding(2) var shadow_tex1: texture_depth_2d;\n"
    "@group(0) @binding(3) var csamp: sampler_comparison;\n"
    "@group(0) @binding(4) var<uniform> biasu: BiasU;\n"
    "@group(0) @binding(5) var<uniform> matu: MatU;\n"
    "@group(0) @binding(6) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(7) var samp: sampler;\n"
    "@group(0) @binding(8) var<uniform> casc: CascU;\n"
    "@vertex fn vs_skin(@location(0) p: vec3f, @location(1) n: vec3f, @location(2) uv: vec2f, @location(3) uv1: vec2f) -> VOut {\n"
    "    var o: VOut;\n"
    "    o.pos = su.vp * vec4f(p, 1.0);\n"
    "    o.uv = uv;\n"
    "    o.nrm = n;\n"
    "    o.lsp = su.lvp * vec4f(p, 1.0);\n"
    "    o.uv1 = uv1;\n"
    "    return o;\n"
    "}\n"
    // fs_skin_alpha_uv1_casc: the fs_skin_alpha_uv1 body with the cascade
    // substitution (the coverage composition + the uv1-routed base sample
    // VERBATIM).
    "@fragment fn fs_skin_alpha_uv1_casc(i: VOut) -> @location(0) vec4f {\n"
    "    let texc = textureSample(tex, samp, i.uv1);\n"
    "    var alb = su.color.rgb;\n"
    "    var cov = su.color.a;\n"
    "    if (su.texon > 0.5) { alb = su.color.rgb * texc.rgb; cov = clamp(su.color.a * texc.a, 0.0, 1.0); }\n"
    "    let emv = vec3f(matu.er, matu.eg, matu.eb);\n"
    "    if (matu.unlit > 0.5) { return vec4f(alb + emv, cov); }\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vec3f(su.lr, su.lg, su.lb)), 0.0);\n"
    "    let suv = vec2f(i.lsp.x * 0.5 + 0.5, 0.5 - i.lsp.y * 0.5);\n"
    "    let vd = casc.near + i.lsp.z * (casc.far - casc.near);\n"
    "    var sh = 0.0;\n"
    "    if (vd < casc.mid - casc.band) {\n"
    "        let rz = (vd - casc.near) / (casc.mid + casc.band - casc.near);\n"
    "        sh = textureSampleCompare(shadow_tex0, csamp, suv, rz - biasu.bias);\n"
    "    } else if (vd > casc.mid + casc.band) {\n"
    "        let rz = (vd - (casc.mid - casc.band)) / (casc.far - (casc.mid - casc.band));\n"
    "        sh = textureSampleCompare(shadow_tex1, csamp, suv, rz - biasu.bias);\n"
    "    } else {\n"
    "        let t = clamp((vd - (casc.mid - casc.band)) / (2.0 * casc.band), 0.0, 1.0);\n"
    "        let rz0 = (vd - casc.near) / (casc.mid + casc.band - casc.near);\n"
    "        let rz1 = (vd - (casc.mid - casc.band)) / (casc.far - (casc.mid - casc.band));\n"
    "        let s0 = textureSampleCompare(shadow_tex0, csamp, suv, rz0 - biasu.bias);\n"
    "        let s1 = textureSampleCompare(shadow_tex1, csamp, suv, rz1 - biasu.bias);\n"
    "        sh = s0 + (s1 - s0) * t;\n"
    "    }\n"
    "    let c = alb * (su.ambient + (1.0 - su.ambient) * lam) * sh + emv;\n"
    "    return vec4f(c, cov);\n"
    "}\n";

// Skinning-lane module state (all DEFAULT to the byte-neutral values: nothing
// compiled, no buffers - consumers that never call the part-5 entries are
// byte-identical by construction; the lane has NO draw-path interaction until
// the render entry, which is a DEDICATED pipeline over module-owned buffers).
// TWO latches with DISJOINT failure domains (the R128/R129 precedent): the
// compute lane (g_3d_skin_failed - modules/pipelines/buffers/bind groups) and
// the render lane (g_3d_skinr_failed - module/pipeline/bind group/uniform).
// g_3d_skin_nv/ninv/ni are the seeded counts (0 = not seeded - the U2 live-
// check signal); g_3d_skin_nj is the last pose's joint count (0 = no pose yet
// - the readback/render U2 live-check signal; a re-setup RESETS it). Single-
// threaded-main assumption matches the module.
static int g_3d_skin_ready = 0;         // compute-lane resources built (set LAST)
static int g_3d_skin_failed = 0;        // latch: first compute-lane creation failed
static int g_3d_skinr_ready = 0;        // render-lane resources built (set LAST)
static int g_3d_skinr_failed = 0;       // latch: first render-lane creation failed
static uint64_t g_3d_skin_nv = 0;       // seeded vertex count (0 = not seeded)
static uint64_t g_3d_skin_ninv = 0;     // seeded inverse-bind count
static uint64_t g_3d_skin_ni = 0;       // seeded index count
static uint64_t g_3d_skin_nj = 0;       // last pose's joint count (0 = no pose)
static WGPUComputePipeline g_3d_pipe_skinpal = NULL;
static WGPUBindGroupLayout g_3d_skin_pal_bgl = NULL;
static WGPUPipelineLayout g_3d_skin_pal_play = NULL;
static WGPUBindGroup g_3d_skin_pal_bg = NULL;
static WGPUComputePipeline g_3d_pipe_skinvert = NULL;
static WGPUBindGroupLayout g_3d_skin_vert_bgl = NULL;
static WGPUPipelineLayout g_3d_skin_vert_play = NULL;
static WGPUBindGroup g_3d_skin_vert_bg = NULL;
static WGPUBuffer g_3d_skin_poses = NULL;   // joint world matrices (cap joints)
static WGPUBuffer g_3d_skin_invbind = NULL; // inverse-bind matrices (cap joints)
static WGPUBuffer g_3d_skin_palette = NULL; // bone-matrix palette (cap joints)
static WGPUBuffer g_3d_skin_vin = NULL;     // bind-pose vertex stream (cap verts)
static WGPUBuffer g_3d_skin_attrs = NULL;   // skin attributes (cap verts)
static WGPUBuffer g_3d_skin_vout = NULL;    // skinned vertices (Storage|VERTEX|CopySrc - THE consumption path)
static WGPUBuffer g_3d_skin_vin1 = NULL;    // Arc C part 24: uv1 input stream (Storage|CopyDst, stride 2 f32)
static WGPUBuffer g_3d_skin_vout1 = NULL;   // Arc C part 24: uv1 passthrough output (Storage|VERTEX, stride 2 f32)
static WGPUBuffer g_3d_skin_ib = NULL;      // index stream (INDEX|CopyDst)
static WGPUBuffer g_3d_skin_ub = NULL;      // SParams uniform (16B)
static WGPUBuffer g_3d_skin_stag = NULL;    // readback staging (CopyDst|MapRead)
static int g_3d_skin_uv1_present = 0;       // Arc C part 24: uv1 presence latch (a successful uv1 upload sets it; a re-setup RESETS it - the seed invalidates the stream)
static WGPURenderPipeline g_3d_pipe_skin = NULL;
static WGPUBindGroupLayout g_3d_skinr_bgl = NULL;
static WGPUPipelineLayout g_3d_skinr_play = NULL;
static WGPUBindGroup g_3d_skinr_bg = NULL;
static WGPURenderPipeline g_3d_pipe_skinuv1 = NULL;        // Arc C part 24: opaque base-uv1 variant (lazy; retryable - no latch, the nh3d_skinalpha_ensure shape)
static WGPURenderPipeline g_3d_pipe_skinuv1alpha = NULL;   // Arc C part 24: transparent base-uv1 variant (lazy; retryable)
static WGPUBuffer g_3d_skin_vpub = NULL;    // SkinU uniform (PART 8: 176B - vp@0, color@64, light@80..95, ambient@96..111, lvp@112..175)
// ---- Arc C deepening part 28 (skinned CASCADE consumption): the skinning
// lane's DEDICATED cascade-lane resources. Shape: the mesh lane's part-20
// casc_uv1 dedicated-layout precedent - a SEPARATE layout + bind group +
// CascU buffer over the skinning lane's own resource set (the stride-32
// cascade lane's g_3d_cascub stays untouched; nh3d_casc_ensure is NEVER called
// from this path). The four pipeline variants are lazy + retryable (NO failed
// latch - the nh3d_skinalpha_ensure shape: a failed creation fails ONLY the
// cascade draw closed, rc 1, and retries on the next call; the binary lane is
// never poisoned by a cascade-lane failure). g_3d_skinr_casc_ready is set LAST
// inside nh3d_skinr_casc_ensure so a partial failure can never expose a
// half-built state.
static WGPUBindGroupLayout g_3d_skinr_casc_blay = NULL;    // dedicated 9-entry cascade layout (resize site 19 / slot-rebuild 11th / atlas-sampler-rebuild 16th)
static WGPUPipelineLayout g_3d_skinr_casc_play = NULL;     // single-group pipeline layout over the dedicated layout
static WGPUBindGroup g_3d_skinr_bg_casc = NULL;            // shared cascade bind group (ALL FOUR cascade variants wrap it)
static WGPUBuffer g_3d_skinr_cascub = NULL;                // DEDICATED 16B CascU uniform {near, far, mid, band} (per-draw upload)
static int g_3d_skinr_casc_ready = 0;                      // layout/play/cascub/bg built (set LAST)
static WGPURenderPipeline g_3d_pipe_skincasc = NULL;       // opaque binary cascade variant (lazy; retryable)
static WGPURenderPipeline g_3d_pipe_skincascalpha = NULL;  // transparent binary cascade variant (lazy; retryable)
static WGPURenderPipeline g_3d_pipe_skincascuv1 = NULL;    // opaque uv1 cascade variant (lazy; retryable)
static WGPURenderPipeline g_3d_pipe_skincascuv1alpha = NULL; // transparent uv1 cascade variant (lazy; retryable)
// PART 10 (Arc C deepening part 10): the skinning-lane material state. The
// TEXTURE gate (DEFAULT OFF = byte-inert - the neutrality mechanism for the
// atlas multiply; see kSkinRenderWgsl's TEXTURE GATING record). The emission/
// unlit/albedo state is NOT duplicated here - it rides the engine's SHARED
// MatU module state (g_3d_mat_em / g_3d_mat_unlit - the mesh lane's setter
// family spans both lanes; one source of truth). The TRANSPARENT variant
// pipeline (lazy; the binary g_3d_pipe_skin is untouched and its module never
// recompiled - the round-103/R135 variant-isolation precedent); NO failed
// latch (the nh3d_alpha_ensure shape: a failed creation fails ONLY the
// translucent draw closed, rc 1, and retries on the next call - the opaque
// lane is never poisoned by a variant failure).
static int g_3d_skin_tex = 0;               // texture gate (0 = off = default)
static int g_3d_skinalpha_ready = 0;        // variant built (set LAST)
static WGPURenderPipeline g_3d_pipe_skinalpha = NULL;

/// Arc C part 5: the gated lazy creation of the COMPUTE lane (INTERNAL).
/// Creates the two shader modules (kSkinPaletteWgsl / kSkinVertsWgsl - ONE
/// module per kernel, the P0 trap finding), the two bind group layouts (the
/// R126 shapes: storage/storage/storage/uniform and storage x4/uniform), the
/// two pipeline layouts, the two compute pipelines, the module-owned buffers
/// (poses/invbind/palette at the joint cap; vin/attrs/vout at the vertex cap -
/// vout ADDITIONALLY carries VERTEX (the consumption path) and COPY_SRC (the
/// oracle readback); ib at the index cap; the 16B SParams uniform; the staging
/// buffer), and the two stable bind groups. The shader-sensitive creations
/// (modules / pipelines / bind groups) are EACH wrapped in the error-counter
/// gate (the R117 contract: v29 may return NON-NULL handles even on failure; a
/// dirty window releases the handle - probe-verified safe - and fails closed).
/// The layout/buffer creations are CPU-side descriptor validation (fixed valid
/// entries, probe-verified): a NULL return is a device-loss class failure,
/// checked without a gate but still LATCHED (the R126 create-once policy).
/// Every handle is created into a LOCAL and committed to the globals only on
/// full success, so a failed ensure leaks nothing and leaves the globals NULL.
/// g_3d_skin_ready is set LAST so a partial failure can never expose a half-
/// built state on a later call. Idempotent; returns 0 on refusal/failure
/// (caller fails closed - rc 1) or when the lane is latched-failed.
/// PRECONDITION: h->device/h->queue non-NULL (the lane is INDEPENDENT of the
/// render-lane resources - it needs no scene/atlas/depth dependency).
static int nh3d_skin_ensure(const Nh3dHost *h) {
    if (g_3d_skin_ready) return 1;
    if (g_3d_skin_failed) return 0;   // latch: one diagnostic per failure
    if (h->device == NULL || h->queue == NULL) return 0;
    // GATED shader-module creation x2 (the naga parse windows).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kSkinPaletteWgsl;
    wsl.code.length = strlen(kSkinPaletteWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-skin-palette-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule modpal = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (modpal == NULL || nh3d_error_gen() != gen0) {
        if (modpal != NULL) wgpuShaderModuleRelease(modpal);
        g_3d_skin_failed = 1;   // LATCH (one diagnostic per failure)
        return 0;
    }
    int gen0b = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl2 = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl2.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl2.code.data = kSkinVertsWgsl;
    wsl2.code.length = strlen(kSkinVertsWgsl);
    WGPUShaderModuleDescriptor smd2 = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd2.label = sv3("nh-3d-compute-skin-verts-shader");
    smd2.nextInChain = (WGPUChainedStruct *)&wsl2;
    WGPUShaderModule modvert = wgpuDeviceCreateShaderModule(h->device, &smd2);
    if (modvert == NULL || nh3d_error_gen() != gen0b) {
        if (modvert != NULL) wgpuShaderModuleRelease(modvert);
        wgpuShaderModuleRelease(modpal);
        g_3d_skin_failed = 1;   // LATCH
        return 0;
    }
    // Bind group layouts: the palette lane = the R126 three-entry shape +
    // uniform (storage/storage/storage/uniform); the skin lane = storage x4 +
    // uniform + Arc C part 24: storage x2 MORE (bindings 5/6 - the uv1 input
    // stream + its passthrough output; the compute-lane extension of the
    // part-24 design). CPU-side descriptor validation (fixed valid entries,
    // probe-verified GREEN): NULL = device-loss class, no gate, but LATCHED.
    WGPUBindGroupLayoutEntry pe[4];
    pe[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Compute,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Storage } };
    pe[1] = pe[0]; pe[1].binding = 1;
    pe[2] = pe[0]; pe[2].binding = 2;
    pe[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Compute,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor pbld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    pbld.entries = pe;
    pbld.entryCount = 4;
    WGPUBindGroupLayout bglp = wgpuDeviceCreateBindGroupLayout(h->device, &pbld);
    if (bglp == NULL) { wgpuShaderModuleRelease(modpal); wgpuShaderModuleRelease(modvert); g_3d_skin_failed = 1; return 0; }
    WGPUBindGroupLayoutEntry ve[7];
    for (uint32_t i = 0; i < 4u; i++) { ve[i] = pe[0]; ve[i].binding = i; }
    ve[4] = pe[3]; ve[4].binding = 4;
    ve[5] = pe[0]; ve[5].binding = 5;
    ve[6] = pe[0]; ve[6].binding = 6;
    WGPUBindGroupLayoutDescriptor vbld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    vbld.entries = ve;
    vbld.entryCount = 7;
    WGPUBindGroupLayout bglv = wgpuDeviceCreateBindGroupLayout(h->device, &vbld);
    if (bglv == NULL) { wgpuShaderModuleRelease(modpal); wgpuShaderModuleRelease(modvert); wgpuBindGroupLayoutRelease(bglp); g_3d_skin_failed = 1; return 0; }
    // Pipeline layouts (CPU-side descriptor validation; NULL = device-loss
    // class, no gate, but LATCHED).
    WGPUPipelineLayoutDescriptor plld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    plld.bindGroupLayoutCount = 1;
    plld.bindGroupLayouts = &bglp;
    WGPUPipelineLayout playp = wgpuDeviceCreatePipelineLayout(h->device, &plld);
    if (playp == NULL) { wgpuShaderModuleRelease(modpal); wgpuShaderModuleRelease(modvert); wgpuBindGroupLayoutRelease(bglp); wgpuBindGroupLayoutRelease(bglv); g_3d_skin_failed = 1; return 0; }
    plld.bindGroupLayouts = &bglv;
    WGPUPipelineLayout playv = wgpuDeviceCreatePipelineLayout(h->device, &plld);
    if (playv == NULL) { wgpuShaderModuleRelease(modpal); wgpuShaderModuleRelease(modvert); wgpuBindGroupLayoutRelease(bglp); wgpuBindGroupLayoutRelease(bglv); wgpuPipelineLayoutRelease(playp); g_3d_skin_failed = 1; return 0; }
    // GATED compute-pipeline creation x2 (the validation windows; each module's
    // cs_main - the house conventional entry name).
    int gen1 = nh3d_error_gen();
    WGPUComputePipelineDescriptor cmpd = WGPU_COMPUTE_PIPELINE_DESCRIPTOR_INIT;
    cmpd.label = sv3("nh-3d-pipeline-compute-skin-palette");
    cmpd.layout = playp;
    cmpd.compute.module = modpal;
    cmpd.compute.entryPoint = sv3(NH3D_COMPUTE_ENTRY);
    WGPUComputePipeline pipep = wgpuDeviceCreateComputePipeline(h->device, &cmpd);
    if (pipep == NULL || nh3d_error_gen() != gen1) {
        if (pipep != NULL) wgpuComputePipelineRelease(pipep);
        wgpuShaderModuleRelease(modpal); wgpuShaderModuleRelease(modvert);
        wgpuBindGroupLayoutRelease(bglp); wgpuBindGroupLayoutRelease(bglv);
        wgpuPipelineLayoutRelease(playp); wgpuPipelineLayoutRelease(playv);
        g_3d_skin_failed = 1;   // LATCH
        return 0;
    }
    int gen1b = nh3d_error_gen();
    cmpd.label = sv3("nh-3d-pipeline-compute-skin-verts");
    cmpd.layout = playv;
    cmpd.compute.module = modvert;
    WGPUComputePipeline pipev = wgpuDeviceCreateComputePipeline(h->device, &cmpd);
    if (pipev == NULL || nh3d_error_gen() != gen1b) {
        if (pipev != NULL) wgpuComputePipelineRelease(pipev);
        wgpuComputePipelineRelease(pipep);
        wgpuShaderModuleRelease(modpal); wgpuShaderModuleRelease(modvert);
        wgpuBindGroupLayoutRelease(bglp); wgpuBindGroupLayoutRelease(bglv);
        wgpuPipelineLayoutRelease(playp); wgpuPipelineLayoutRelease(playv);
        g_3d_skin_failed = 1;   // LATCH
        return 0;
    }
    // Module-owned buffers (lazily created at the caps; the usage pairs probe-
    // verified GREEN - INCLUDING the multi-usage vout shape Storage|VERTEX|
    // COPY_SRC, the consumption path's load-bearing flag set). CPU-side
    // descriptor validation (fixed valid entries): NULL = device-loss class,
    // no gate, but LATCHED (create-once policy).
    uint64_t jsz = (uint64_t)NH3D_SKIN_MAX_JOINTS * 16u * sizeof(float);   // 16KB at the cap
    uint64_t vsz = (uint64_t)NH3D_COMPUTE_MAX_ELEMS * sizeof(float);       // 256KB at the cap
    uint64_t isz = (uint64_t)NH3D_SKIN_MAX_IDX * sizeof(uint16_t);         // 32KB at the cap
    uint64_t ssz = jsz + vsz;                                              // staging: [palette | verts]
    // Arc C part 24: the uv1 buffers at the vertex cap, stride 2 f32 (8192*2*4
    // = 64KB - a multiple of 256, the compute-stage binding-alignment class).
    uint64_t uvsz = (uint64_t)NH3D_SKIN_MAX_VERTS * 2u * sizeof(float);
    WGPUBufferDescriptor jbd = WGPU_BUFFER_DESCRIPTOR_INIT;
    jbd.size = jsz;
    jbd.usage = WGPUBufferUsage_Storage | WGPUBufferUsage_CopyDst;
    WGPUBuffer bposes = wgpuDeviceCreateBuffer(h->device, &jbd);
    WGPUBuffer binv = wgpuDeviceCreateBuffer(h->device, &jbd);
    WGPUBufferDescriptor pbfd = WGPU_BUFFER_DESCRIPTOR_INIT;
    pbfd.size = jsz;
    pbfd.usage = WGPUBufferUsage_Storage | WGPUBufferUsage_CopySrc | WGPUBufferUsage_CopyDst;
    WGPUBuffer bpal = wgpuDeviceCreateBuffer(h->device, &pbfd);
    WGPUBufferDescriptor vbd = WGPU_BUFFER_DESCRIPTOR_INIT;
    vbd.size = vsz;
    vbd.usage = WGPUBufferUsage_Storage | WGPUBufferUsage_CopyDst;
    WGPUBuffer bvin = wgpuDeviceCreateBuffer(h->device, &vbd);
    WGPUBuffer battrs = wgpuDeviceCreateBuffer(h->device, &vbd);
    // THE consumption-path buffer: compute writes it (Storage), the render
    // pipeline binds it as a VERTEX BUFFER, the oracle reads it back (CopySrc).
    WGPUBufferDescriptor obd = WGPU_BUFFER_DESCRIPTOR_INIT;
    obd.size = vsz;
    obd.usage = WGPUBufferUsage_Storage | WGPUBufferUsage_Vertex | WGPUBufferUsage_CopySrc;
    WGPUBuffer bvout = wgpuDeviceCreateBuffer(h->device, &obd);
    // Arc C part 24: the uv1 pair. vin1 = the uploaded stream (Storage|CopyDst
    // - the queueWriteBuffer target); vout1 = the kernel's passthrough output,
    // bound as the SECOND vertex buffer of the uv1 render variants (the
    // load-bearing VERTEX flag - the compskin3 P0 finding: a missing VERTEX
    // usage on a vertex buffer is a CAPTURABLE Finish error with a NON-NULL
    // cmd, the counter-gate load-bearing class). NO CopySrc (the readback
    // oracle stays [palette | vout] BYTE-IDENTICAL - the separate-buffer
    // decision keeps the pre-part-24 readback contract untouched).
    WGPUBufferDescriptor u1bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    u1bd.size = uvsz;
    u1bd.usage = WGPUBufferUsage_Storage | WGPUBufferUsage_CopyDst;
    WGPUBuffer bvin1 = wgpuDeviceCreateBuffer(h->device, &u1bd);
    WGPUBufferDescriptor u1od = WGPU_BUFFER_DESCRIPTOR_INIT;
    u1od.size = uvsz;
    u1od.usage = WGPUBufferUsage_Storage | WGPUBufferUsage_Vertex;
    WGPUBuffer bvout1 = wgpuDeviceCreateBuffer(h->device, &u1od);
    WGPUBufferDescriptor ibd = WGPU_BUFFER_DESCRIPTOR_INIT;
    ibd.size = isz;
    ibd.usage = WGPUBufferUsage_Index | WGPUBufferUsage_CopyDst;
    WGPUBuffer bib = wgpuDeviceCreateBuffer(h->device, &ibd);
    WGPUBufferDescriptor ubd = WGPU_BUFFER_DESCRIPTOR_INIT;
    ubd.size = 16;
    ubd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    WGPUBuffer bub = wgpuDeviceCreateBuffer(h->device, &ubd);
    WGPUBufferDescriptor sdd = WGPU_BUFFER_DESCRIPTOR_INIT;
    sdd.size = ssz;
    sdd.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_MapRead;
    WGPUBuffer bstag = wgpuDeviceCreateBuffer(h->device, &sdd);
    if (bposes == NULL || binv == NULL || bpal == NULL || bvin == NULL || battrs == NULL ||
        bvout == NULL || bvin1 == NULL || bvout1 == NULL || bib == NULL || bub == NULL || bstag == NULL) {
        if (bposes != NULL) wgpuBufferRelease(bposes);
        if (binv != NULL) wgpuBufferRelease(binv);
        if (bpal != NULL) wgpuBufferRelease(bpal);
        if (bvin != NULL) wgpuBufferRelease(bvin);
        if (battrs != NULL) wgpuBufferRelease(battrs);
        if (bvout != NULL) wgpuBufferRelease(bvout);
        if (bvin1 != NULL) wgpuBufferRelease(bvin1);
        if (bvout1 != NULL) wgpuBufferRelease(bvout1);
        if (bib != NULL) wgpuBufferRelease(bib);
        if (bub != NULL) wgpuBufferRelease(bub);
        if (bstag != NULL) wgpuBufferRelease(bstag);
        wgpuComputePipelineRelease(pipep); wgpuComputePipelineRelease(pipev);
        wgpuShaderModuleRelease(modpal); wgpuShaderModuleRelease(modvert);
        wgpuBindGroupLayoutRelease(bglp); wgpuBindGroupLayoutRelease(bglv);
        wgpuPipelineLayoutRelease(playp); wgpuPipelineLayoutRelease(playv);
        g_3d_skin_failed = 1;   // LATCH
        return 0;
    }
    // Stable bind groups (created ONCE at the cap size - the house stable-
    // resource pattern; the per-pose counts go through the uniform, NOT a
    // per-call bind group - the R126 count-passing decision). GATED:
    // CreateBindGroup validates usage + fires the callback (a dirty window
    // releases + latches).
    WGPUBindGroupEntry pge[4];
    pge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = bposes, .offset = 0, .size = jsz };
    pge[1] = (WGPUBindGroupEntry){ .binding = 1, .buffer = binv, .offset = 0, .size = jsz };
    pge[2] = (WGPUBindGroupEntry){ .binding = 2, .buffer = bpal, .offset = 0, .size = jsz };
    pge[3] = (WGPUBindGroupEntry){ .binding = 3, .buffer = bub, .offset = 0, .size = 16 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = bglp;
    bgd.entries = pge;
    bgd.entryCount = 4;
    int gen2 = nh3d_error_gen();
    WGPUBindGroup bgp = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (bgp == NULL || nh3d_error_gen() != gen2) {
        if (bgp != NULL) wgpuBindGroupRelease(bgp);
        goto skin_compute_fail;
    }
    WGPUBindGroupEntry vge[7];
    vge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = bvin, .offset = 0, .size = vsz };
    vge[1] = (WGPUBindGroupEntry){ .binding = 1, .buffer = battrs, .offset = 0, .size = vsz };
    vge[2] = (WGPUBindGroupEntry){ .binding = 2, .buffer = bpal, .offset = 0, .size = jsz };
    vge[3] = (WGPUBindGroupEntry){ .binding = 3, .buffer = bvout, .offset = 0, .size = vsz };
    vge[4] = (WGPUBindGroupEntry){ .binding = 4, .buffer = bub, .offset = 0, .size = 16 };
    // Arc C part 24: the uv1 pair joins the stable bind group (entry ORDER
    // mirrors the layout exactly - the R143 silent-wrong class).
    vge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = bvin1, .offset = 0, .size = uvsz };
    vge[6] = (WGPUBindGroupEntry){ .binding = 6, .buffer = bvout1, .offset = 0, .size = uvsz };
    bgd.layout = bglv;
    bgd.entries = vge;
    bgd.entryCount = 7;
    int gen2b = nh3d_error_gen();
    WGPUBindGroup bgv = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (bgv == NULL || nh3d_error_gen() != gen2b) {
        if (bgv != NULL) wgpuBindGroupRelease(bgv);
        wgpuBindGroupRelease(bgp);
        goto skin_compute_fail;
    }
    // Clean window: commit the locals to the globals (the pipelines hold their
    // own module references - release our handles). g_3d_skin_ready is set LAST.
    g_3d_skin_pal_bgl = bglp;
    g_3d_skin_pal_play = playp;
    g_3d_pipe_skinpal = pipep;
    g_3d_skin_pal_bg = bgp;
    g_3d_skin_vert_bgl = bglv;
    g_3d_skin_vert_play = playv;
    g_3d_pipe_skinvert = pipev;
    g_3d_skin_vert_bg = bgv;
    g_3d_skin_poses = bposes;
    g_3d_skin_invbind = binv;
    g_3d_skin_palette = bpal;
    g_3d_skin_vin = bvin;
    g_3d_skin_attrs = battrs;
    g_3d_skin_vout = bvout;
    g_3d_skin_vin1 = bvin1;
    g_3d_skin_vout1 = bvout1;
    g_3d_skin_ib = bib;
    g_3d_skin_ub = bub;
    g_3d_skin_stag = bstag;
    wgpuShaderModuleRelease(modpal);
    wgpuShaderModuleRelease(modvert);
    g_3d_skin_ready = 1;
    return 1;
skin_compute_fail:
    // Shared failure unwind (the bind-group windows above).
    if (bposes != NULL) wgpuBufferRelease(bposes);
    if (binv != NULL) wgpuBufferRelease(binv);
    if (bpal != NULL) wgpuBufferRelease(bpal);
    if (bvin != NULL) wgpuBufferRelease(bvin);
    if (battrs != NULL) wgpuBufferRelease(battrs);
    if (bvout != NULL) wgpuBufferRelease(bvout);
    if (bvin1 != NULL) wgpuBufferRelease(bvin1);
    if (bvout1 != NULL) wgpuBufferRelease(bvout1);
    if (bib != NULL) wgpuBufferRelease(bib);
    if (bub != NULL) wgpuBufferRelease(bub);
    if (bstag != NULL) wgpuBufferRelease(bstag);
    wgpuComputePipelineRelease(pipep); wgpuComputePipelineRelease(pipev);
    wgpuShaderModuleRelease(modpal); wgpuShaderModuleRelease(modvert);
    wgpuBindGroupLayoutRelease(bglp); wgpuBindGroupLayoutRelease(bglv);
    wgpuPipelineLayoutRelease(playp); wgpuPipelineLayoutRelease(playv);
    g_3d_skin_failed = 1;   // LATCH
    return 0;
}

/// Arc C part 5: the gated lazy creation of the RENDER lane (INTERNAL).
/// Creates the shader module (kSkinRenderWgsl), the bind group layout
/// (PART 10: SEVEN entries - 0 uniform V|F; 1 depth texture F; 2 comparison
/// sampler F; 3 bias uniform F; 4 MatU material uniform F; 5 atlas texture F;
/// 6 filtering sampler F), the pipeline layout, the render pipeline (vs_skin/
/// fs_skin; the stride-32 vertex state - pos Float32x3 @0 loc0, nrm
/// Float32x3 @12 loc1, uv Float32x2 @24 loc2, the mesh_flatten layout; ONE
/// BGRA8Unorm target; TriangleList; cull None; PART 7: the standing
/// depth-stencil state - Depth32Float + write + Less + stencil disabled (the
/// nh3d_draw_mesh_slot convention verbatim; the part-7 probe proved BOTH
/// mismatch directions - state-without-attachment and attachment-without-state
/// - are CAPTURABLE validation errors at Finish, so the encode-window gate in
/// the render entry covers them), the 176B SkinU uniform (PART 8: vp@0,
/// color/albedo@64, light@80..95, ambient@96..111, lvp@112..175; PART 10: the
/// pad0 slot @92 renamed texon - NO size change), and the stable bind group
/// (PART 10: over the engine's SHARED slot-0 shadow resources PLUS the shared
/// MatU uniform / atlas view / filtering sampler - the same handles the mesh
/// lane's variants capture; the part-10 P0 probe proved cross-bind-group
/// sharing clean on real Metal/v29). The shader-sensitive creations (module /
/// pipeline / bind group) are EACH wrapped in the error-counter gate; the
/// layout/uniform-buffer creations are CPU-side descriptor validation (fixed
/// valid entries): a NULL return is a device-loss class failure, checked
/// without a gate but still LATCHED (the render-lane latch - DISJOINT from
/// the compute lane's). Every handle is created into a LOCAL and committed to
/// the globals only on full success. g_3d_skinr_ready is set LAST. Idempotent;
/// returns 0 on refusal/failure (caller fails closed) or when the lane is
/// latched-failed. PRECONDITION: the compute lane LIVE (the caller pre-checks
/// g_3d_skin_vin), nh3d_ensure(h) succeeded, AND the shared material/atlas/
/// sampler handles are non-NULL (nh3d_ensure guarantees g_3d_matub; the host
/// provides atlas_view/sampler - the defensive checks below fail closed
/// anyway, the R103 cross-lane NULL-handle trap class). Called ONLY from
/// nh3d_compute_skin_render - the default path never reaches it.
/// PART 8 (shadow-slot variant): bindings 1/2/3 capture the engine's SHARED
/// slot-0 shadow resources (g_3d_shview / g_3d_svsamp / g_3d_biasub - a buffer
/// may appear in multiple bind groups, the round-104 precedent). The layout is
/// stored in g_3d_skinr_bgl so the resize path can rebuild the capturing bind
/// group (the new site 13 of the thirteen-site audit in nh3d_shadow_set_resolution).
static int nh3d_skinr_ensure(const Nh3dHost *h) {
    if (g_3d_skinr_ready) return 1;
    if (g_3d_skinr_failed) return 0;   // latch: one diagnostic per failure
    if (g_3d_skin_vin == NULL) return 0;   // compute lane not live (caller pre-checks too)
    if (h->scene_view == NULL) return 0;
    // PART 8: the shared slot-0 shadow resources must be live before the bind
    // group references them (nh3d_ensure guarantees this; the checks are the
    // defensive fail-closed form - a NULL here would be a Path-B abort at
    // CreateBindGroup, so refuse closed BEFORE the window instead).
    if (g_3d_shview == NULL || g_3d_svsamp == NULL || g_3d_biasub == NULL) return 0;
    // PART 10: the shared material/atlas/sampler handles join the precondition
    // (same fail-closed rationale - a NULL textureView/buffer in a bind-group
    // entry is a Path-B abort, not a capturable error).
    if (h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_matub == NULL) return 0;
    // GATED shader-module creation (the naga parse window).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kSkinRenderWgsl;
    wsl.code.length = strlen(kSkinRenderWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-skin-render-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        g_3d_skinr_failed = 1;   // LATCH
        return 0;
    }
    // Bind group layout (PART 10: SEVEN entries - the part-8 shadow-slot trio
    // plus the shared material/atlas/sampler entries). Binding 0 stays
    // Vertex+Fragment visible (vp AND lvp ride the vertex stage, the color/
    // light/ambient/texon the fragment stage); bindings 1-6 are Fragment-only
    // (the fs_mesh shadow-slot + material visibility conventions verbatim;
    // binding 5's Float sampleType + binding 6's Filtering sampler type are
    // the mesh lane's binding-1/2 entry shapes EXACTLY - the shared handles
    // demand identical entry types). CPU-side descriptor validation (fixed
    // valid entries, probe-verified GREEN on real Metal/v29 over the engine's
    // shared resources): NULL = device-loss class, no gate, but LATCHED.
    WGPUBindGroupLayoutEntry re[7];
    re[0] = (WGPUBindGroupLayoutEntry){ .binding = 0,
        .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    re[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    re[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    re[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    re[4] = (WGPUBindGroupLayoutEntry){ .binding = 4, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    re[5] = (WGPUBindGroupLayoutEntry){ .binding = 5, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    re[6] = (WGPUBindGroupLayoutEntry){ .binding = 6, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    WGPUBindGroupLayoutDescriptor rbld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    rbld.entries = re;
    rbld.entryCount = 7;
    WGPUBindGroupLayout bgl = wgpuDeviceCreateBindGroupLayout(h->device, &rbld);
    if (bgl == NULL) { wgpuShaderModuleRelease(mod); g_3d_skinr_failed = 1; return 0; }
    // Pipeline layout (CPU-side descriptor validation; NULL = device-loss
    // class, no gate, but LATCHED).
    WGPUPipelineLayoutDescriptor plld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    plld.bindGroupLayoutCount = 1;
    plld.bindGroupLayouts = &bgl;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &plld);
    if (play == NULL) { wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); g_3d_skinr_failed = 1; return 0; }
    // SkinU uniform buffer (PART 8: 176 bytes - vp mat4@0 (64B), color/albedo
    // vec4@64 (16B), light lr/lg/lb f32@80..91 + pad0@92, ambient f32@96 +
    // pads@100..111, lvp mat4@112..175 (64B - the part-8 field; written per
    // render call from the standing slot-0 shadow state). CPU-side creation;
    // NULL = device-loss class, no gate, but LATCHED.
    WGPUBufferDescriptor ubd = WGPU_BUFFER_DESCRIPTOR_INIT;
    ubd.size = 176;
    ubd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    WGPUBuffer bub = wgpuDeviceCreateBuffer(h->device, &ubd);
    if (bub == NULL) { wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play); g_3d_skinr_failed = 1; return 0; }
    // GATED render-pipeline creation (the validation window). Shape: vs_skin
    // with ONE vertex buffer layout (stride 32, three attributes - the
    // mesh_flatten layout), fs_skin (the part-8 Lambert+shadow-slot stage), ONE
    // BGRA8Unorm target, TriangleList, cull None (the witness strip may flip winding under
    // rotation), PART 7: the standing depth-stencil state (Depth32Float +
    // write + Less + stencil disabled - the nh3d_draw_mesh_slot convention
    // verbatim; v29 requires the FORMAT declared in the state itself and the
    // explicit stencil-disable avoids the depth-only-format conflict).
    int gen1 = nh3d_error_gen();
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32;
    vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3;
    vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod;
    vstate.entryPoint = sv3("vs_skin");
    vstate.bufferCount = 1;
    vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod;
    fstate.entryPoint = sv3("fs_skin");
    fstate.targetCount = 1;
    fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-compute-skin-render");
    rpd.layout = play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_None;
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuBufferRelease(bub);
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_skinr_failed = 1;   // LATCH
        return 0;
    }
    // GATED bind-group creation (the usage-validation window - the R126/R127
    // bad-usage finding: CreateBindGroup validates usage + fires the callback;
    // a dirty window releases + latches). PART 10: SEVEN entries - the uniform
    // (full 176B) plus the engine's SHARED slot-0 shadow resources (g_3d_shview
    // / g_3d_svsamp / g_3d_biasub) PLUS the shared material/atlas/sampler
    // handles (g_3d_matub / h->atlas_view / h->sampler; the non-NULL
    // precondition is checked at the function top - a NULL textureView here
    // would be a Path-B abort, not a capturable error). The shared handles are
    // the SAME objects the mesh lane's variants capture (a buffer/texture may
    // appear in multiple bind groups - the round-104 precedent; the part-10 P0
    // probe proved cross-bind-group TEXTURE sharing clean on real Metal/v29);
    // this bind group JOINS the resize rebuild list as site 13 (it captures
    // g_3d_shview - the stale-handle trap family; the part-10 handles are
    // resolution-stable and recaptured live by nh3d_rebind_skin).
    WGPUBindGroupEntry rge[7];
    rge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = bub, .offset = 0, .size = 176 };
    rge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = g_3d_shview };
    rge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = g_3d_svsamp };
    rge[3] = (WGPUBindGroupEntry){ .binding = 3, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    rge[4] = (WGPUBindGroupEntry){ .binding = 4, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    rge[5] = (WGPUBindGroupEntry){ .binding = 5, .textureView = h->atlas_view };
    rge[6] = (WGPUBindGroupEntry){ .binding = 6, .sampler = nh3d_eff_samp(h) };  // part 13: effective atlas sampler
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = bgl;
    bgd.entries = rge;
    bgd.entryCount = 7;
    int gen2 = nh3d_error_gen();
    WGPUBindGroup bg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (bg == NULL || nh3d_error_gen() != gen2) {
        if (bg != NULL) wgpuBindGroupRelease(bg);
        wgpuRenderPipelineRelease(pipe);
        wgpuBufferRelease(bub);
        wgpuShaderModuleRelease(mod); wgpuBindGroupLayoutRelease(bgl); wgpuPipelineLayoutRelease(play);
        g_3d_skinr_failed = 1;   // LATCH
        return 0;
    }
    // Clean window: commit the locals to the globals (the pipeline holds its
    // own module reference - release our handle). g_3d_skinr_ready is set LAST.
    g_3d_skinr_bgl = bgl;
    g_3d_skinr_play = play;
    g_3d_pipe_skin = pipe;
    g_3d_skin_vpub = bub;
    g_3d_skinr_bg = bg;
    wgpuShaderModuleRelease(mod);
    g_3d_skinr_ready = 1;
    return 1;
}

/// PART 10 (Arc C deepening part 10): lazy one-time setup of the TRANSPARENT
/// SKINNING pipeline variant (INTERNAL). Shape: a SEPARATE shader module
/// (kSkinRenderAlphaWgsl - the DEFAULT module string is NEVER touched by this
/// lane, the kMesh3dAlphaWgsl isolation precedent), the fragment entry
/// fs_skin_alpha (the fs_skin body plus the coverage composition), the SAME
/// stride-32 vertex state + vs_skin entry, ONE BGRA8Unorm target carrying the
/// STRAIGHT-alpha src-over blend state (SrcAlpha / OneMinusSrcAlpha / Add -
/// the mesh lane's R135 convention verbatim), and the depth-stencil state with
/// depth WRITE DISABLED + the Less test RETAINED (the sw3d
/// transparent-does-not-write-depth convention; the part-10 probe witnessed
/// both halves). NO dedicated bind group or pipeline layout: the variant wraps
/// the SHARED g_3d_skinr_play layout, so the draw path binds the binary
/// variant's g_3d_skinr_bg directly (ZERO new capture sites - the R135 alpha
/// variant's shape verbatim). Module + pipeline creation are GATED on the
/// engine-wide error counter (the R117 Phase-0 contract; the part-10 P0 probe
/// re-proved the counter-gate load-bearing: every capturable validation class
/// returned a NON-NULL handle). NO failed latch (the nh3d_alpha_ensure shape:
/// a failed creation fails ONLY the translucent draw closed - rc 1 - and
/// retries on the next call; the opaque lane is never poisoned). PRECONDITION:
/// the binary render lane LIVE (g_3d_skinr_ready - the caller ensures it first;
/// g_3d_skinr_play non-NULL follows from ready). Called ONLY from
/// nh3d_compute_skin_render's transparency selection - the opaque path never
/// reaches it. Single-threaded-main assumption matches the module.
static int nh3d_skinalpha_ensure(const Nh3dHost *h) {
    if (g_3d_skinalpha_ready) return 1;
    if (!g_3d_skinr_ready || g_3d_skinr_play == NULL) return 0;   // binary lane not live
    if (h->device == NULL) return 0;
    // GATED module creation (the naga parse window).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kSkinRenderAlphaWgsl;
    wsl.code.length = strlen(kSkinRenderAlphaWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-skin-render-alpha-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (the nh3d_alpha_ensure shape - retryable)
    }
    // Vertex state: IDENTICAL to the binary variant (stride 32, three standing
    // attributes - vs_skin is verbatim from kSkinRenderAlphaWgsl).
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32;
    vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3;
    vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod;
    vstate.entryPoint = sv3("vs_skin");
    vstate.bufferCount = 1;
    vstate.buffers = &vbl;
    // THE BLEND STATE (the arc's core addition): STRAIGHT-alpha src-over -
    // src scales by the fragment's output alpha (the coverage cov), dst by
    // one-minus-it (the mesh lane's R135 convention verbatim).
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUBlendComponent bc = WGPU_BLEND_COMPONENT_INIT;
    bc.srcFactor = WGPUBlendFactor_SrcAlpha;
    bc.dstFactor = WGPUBlendFactor_OneMinusSrcAlpha;
    bc.operation = WGPUBlendOperation_Add;
    WGPUBlendState bs = WGPU_BLEND_STATE_INIT;
    bs.color = bc;
    bs.alpha = bc;
    cts.blend = &bs;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod;
    fstate.entryPoint = sv3("fs_skin_alpha");
    fstate.targetCount = 1;
    fstate.targets = &cts;
    // GATED pipeline creation (the validation window). Depth-stencil state:
    // the STANDING shape (Depth32Float, Less, stencil explicitly disabled)
    // with ONE change - depth WRITE DISABLED (the TEST stays, so translucent
    // fragments behind opaque geometry are still occluded - the part-10 probe
    // witnessed both halves, color-discriminated).
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-compute-skin-render-alpha");
    rpd.layout = g_3d_skinr_play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_None;
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_False;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (retryable)
    }
    // Clean window: commit + release our module handle (the pipeline holds its
    // own reference). g_3d_skinalpha_ready is set LAST.
    g_3d_pipe_skinalpha = pipe;
    wgpuShaderModuleRelease(mod);
    g_3d_skinalpha_ready = 1;
    return 1;
}

/// Arc C deepening part 24 (skinning-lane base-uv1): lazy one-time setup of
/// the OPAQUE uv1-variant pipeline (INTERNAL). Shape: a SEPARATE shader module
/// (kSkinRenderUv1Wgsl - the DEFAULT module string is NEVER touched by this
/// lane, the kMesh3dAlphaWgsl isolation precedent), the fragment entry
/// fs_skin_uv1 (the gated atlas sample riding the uv1 interpolant), the
/// TWO-buffer vertex state (buffer 0: the standing stride-32 vout layout -
/// pos Float32x3 @0 loc0, nrm Float32x3 @12 loc1, uv Float32x2 @24 loc2;
/// buffer 1: the stride-8 vout1 layout - uv1 Float32x2 @0 loc3, the compute
/// lane's passthrough output), ONE BGRA8Unorm target carrying NO blend state
/// (the opaque convention), and the STANDING depth-stencil state (Depth32Float
/// + write + Less + stencil disabled - the binary variant's shape verbatim).
/// NO dedicated bind group or pipeline layout: the variant wraps the SHARED
/// g_3d_skinr_play layout, so the draw path binds the binary variant's
/// g_3d_skinr_bg directly (ZERO new capture sites - the R135 alpha variant's
/// shape verbatim; the resize rebuild recaptures the shared group for ALL
/// variants at once). Module + pipeline creation are GATED on the engine-wide
/// error counter (the R117 Phase-0 contract). NO failed latch (the
/// nh3d_skinalpha_ensure shape: a failed creation fails ONLY the uv1 draw
/// closed - rc 1 - and retries on the next call; the binary lane is never
/// poisoned). PRECONDITION: the binary render lane LIVE (g_3d_skinr_ready -
/// the caller ensures it first; g_3d_skinr_play non-NULL follows from ready).
/// Called ONLY from nh3d_compute_skin_render's base_uv1_eff selection - the
/// default path never reaches it. Single-threaded-main assumption matches the
/// module.
static int nh3d_skinuv1_ensure(const Nh3dHost *h) {
    if (g_3d_pipe_skinuv1 != NULL) return 1;
    if (!g_3d_skinr_ready || g_3d_skinr_play == NULL) return 0;   // binary lane not live
    if (h->device == NULL) return 0;
    // GATED module creation (the naga parse window).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kSkinRenderUv1Wgsl;
    wsl.code.length = strlen(kSkinRenderUv1Wgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-skin-render-uv1-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (the nh3d_skinalpha_ensure shape - retryable)
    }
    // Vertex state: TWO buffers - buffer 0 IDENTICAL to the binary variant
    // (stride 32, three standing attributes); buffer 1 = the stride-8 vout1
    // layout (uv1 Float32x2 @0 -> shader location 3). The compskin3 P0 probe
    // validated the two-vertex-buffer pipeline shape on real Metal/v29.
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexAttribute vb1[1];
    vb1[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 3 };
    WGPUVertexBufferLayout vbl[2];
    vbl[0].arrayStride = 32;
    vbl[0].stepMode = WGPUVertexStepMode_Vertex;
    vbl[0].attributeCount = 3;
    vbl[0].attributes = va;
    vbl[1].arrayStride = 8;
    vbl[1].stepMode = WGPUVertexStepMode_Vertex;
    vbl[1].attributeCount = 1;
    vbl[1].attributes = vb1;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod;
    vstate.entryPoint = sv3("vs_skin");
    vstate.bufferCount = 2;
    vstate.buffers = vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod;
    fstate.entryPoint = sv3("fs_skin_uv1");
    fstate.targetCount = 1;
    fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-compute-skin-render-uv1");
    rpd.layout = g_3d_skinr_play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_None;
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (retryable)
    }
    // Clean window: commit + release our module handle (the pipeline holds its
    // own reference).
    g_3d_pipe_skinuv1 = pipe;
    wgpuShaderModuleRelease(mod);
    return 1;
}

/// Arc C deepening part 24: lazy one-time setup of the TRANSPARENT uv1-variant
/// pipeline (INTERNAL). Shape: a SEPARATE shader module
/// (kSkinRenderAlphaUv1Wgsl), the fragment entry fs_skin_alpha_uv1 (the
/// coverage composition + the uv1-routed base sample), the SAME two-buffer
/// vertex state as the opaque uv1 variant, ONE BGRA8Unorm target carrying the
/// STRAIGHT-alpha src-over blend state (SrcAlpha / OneMinusSrcAlpha / Add -
/// the binary alpha variant's shape verbatim), and the depth-stencil state
/// with depth WRITE DISABLED + the Less test RETAINED (the sw3d
/// transparent-does-not-write-depth convention). NO dedicated bind group or
/// pipeline layout (the SHARED g_3d_skinr_play + g_3d_skinr_bg - ZERO new
/// capture sites). Module + pipeline creation GATED; NO failed latch
/// (retryable). PRECONDITION: the binary render lane LIVE. Called ONLY from
/// nh3d_compute_skin_render's (color.a < 1.0 AND base_uv1_eff) selection.
/// Single-threaded-main assumption matches the module.
static int nh3d_skinuv1alpha_ensure(const Nh3dHost *h) {
    if (g_3d_pipe_skinuv1alpha != NULL) return 1;
    if (!g_3d_skinr_ready || g_3d_skinr_play == NULL) return 0;   // binary lane not live
    if (h->device == NULL) return 0;
    // GATED module creation (the naga parse window).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kSkinRenderAlphaUv1Wgsl;
    wsl.code.length = strlen(kSkinRenderAlphaUv1Wgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-skin-render-uv1-alpha-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (retryable)
    }
    // Vertex state: IDENTICAL to the opaque uv1 variant (two buffers - the
    // stride-32 standing layout + the stride-8 vout1 layout; vs_skin is
    // verbatim from kSkinRenderAlphaUv1Wgsl).
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexAttribute vb1[1];
    vb1[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 3 };
    WGPUVertexBufferLayout vbl[2];
    vbl[0].arrayStride = 32;
    vbl[0].stepMode = WGPUVertexStepMode_Vertex;
    vbl[0].attributeCount = 3;
    vbl[0].attributes = va;
    vbl[1].arrayStride = 8;
    vbl[1].stepMode = WGPUVertexStepMode_Vertex;
    vbl[1].attributeCount = 1;
    vbl[1].attributes = vb1;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod;
    vstate.entryPoint = sv3("vs_skin");
    vstate.bufferCount = 2;
    vstate.buffers = vbl;
    // THE BLEND STATE (the binary alpha variant's shape verbatim): STRAIGHT-
    // alpha src-over - src scales by the fragment's output alpha (the coverage
    // cov), dst by one-minus-it (the mesh lane's R135 convention verbatim).
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUBlendComponent bc = WGPU_BLEND_COMPONENT_INIT;
    bc.srcFactor = WGPUBlendFactor_SrcAlpha;
    bc.dstFactor = WGPUBlendFactor_OneMinusSrcAlpha;
    bc.operation = WGPUBlendOperation_Add;
    WGPUBlendState bs = WGPU_BLEND_STATE_INIT;
    bs.color = bc;
    bs.alpha = bc;
    cts.blend = &bs;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod;
    fstate.entryPoint = sv3("fs_skin_alpha_uv1");
    fstate.targetCount = 1;
    fstate.targets = &cts;
    // GATED pipeline creation (the validation window). Depth-stencil state:
    // the STANDING shape (Depth32Float, Less, stencil explicitly disabled)
    // with ONE change - depth WRITE DISABLED (the TEST stays - the binary
    // alpha variant's convention).
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-compute-skin-render-uv1-alpha");
    rpd.layout = g_3d_skinr_play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_None;
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_False;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (retryable)
    }
    // Clean window: commit + release our module handle (the pipeline holds its
    // own reference).
    g_3d_pipe_skinuv1alpha = pipe;
    wgpuShaderModuleRelease(mod);
    return 1;
}

/// Arc C deepening part 28 (skinned CASCADE consumption): lazy one-time setup
/// of the skinning lane's DEDICATED cascade resources (INTERNAL). Shape: the
/// mesh lane's part-20 nh3d_casc_uv1_ensure dedicated-layout precedent over the
/// skinning lane's own resource set - the DEDICATED 16B CascU uniform buffer
/// (g_3d_skinr_cascub; the stride-32 cascade lane's g_3d_cascub stays
/// untouched), the DEDICATED 9-entry bind-group layout (g_3d_skinr_casc_blay:
/// 0 su uniform V|F; 1/2 the TWO cascade depth views F; 3 comparison sampler F;
/// 4 BiasU F; 5 MatU F; 6 atlas texture F; 7 filtering sampler F; 8 CascU F),
/// the pipeline layout, and the shared cascade bind group (g_3d_skinr_bg_casc)
/// that ALL FOUR cascade pipeline variants wrap (the binary lane's
/// g_3d_skinr_play/g_3d_skinr_bg sharing shape extended to the cascade
/// dimension). THE ENTRY ORDER MIRRORS THE LAYOUT EXACTLY (the R143 silent-wrong
/// class: the layout above is the single source of truth). PRECONDITION: the
/// binary render lane LIVE (g_3d_skinr_ready - the caller ensures it first) AND
/// slot 0's cascade resources exist (nh3d_shadow_ensure_cascade - the bind group
/// captures BOTH views; the same precondition shape as nh3d_casc_ensure). Every
/// shader-sensitive creation is GATED on the engine-wide error counter (the
/// R117 Phase-0 contract); the buffer/layout creations are CPU-side descriptor
/// validation (NULL = device-loss class, checked without a gate but still
/// failing closed). NO failed latch (the nh3d_skinalpha_ensure shape: a failed
/// creation fails ONLY the cascade draw closed - rc 1 - and retries on the next
/// call; the binary lane is never poisoned). Called ONLY from the four cascade
/// pipeline ensures - the default path never reaches it. Single-threaded-main
/// assumption matches the module.
static int nh3d_skinr_casc_ensure(const Nh3dHost *h) {
    if (g_3d_skinr_casc_ready) return 1;
    if (!g_3d_skinr_ready || g_3d_skinr_play == NULL) return 0;   // binary lane not live
    if (h->device == NULL) return 0;
    if (g_3d_skin_vpub == NULL) return 0;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    if (g_3d_svsamp == NULL || g_3d_biasub == NULL || g_3d_matub == NULL) return 0;
    // Slot 0's cascade resource set must exist (the bind group captures BOTH
    // views - the nh3d_casc_ensure precondition verbatim).
    if (!nh3d_shadow_ensure_cascade(h, 0)) return 0;
    if (g_3d_shviewc[0][0] == NULL || g_3d_shviewc[0][1] == NULL) return 0;
    int gen0 = nh3d_error_gen();
    // The DEDICATED CascU uniform buffer (16B: four plain f32 fields - no
    // padding trap; the C-side upload order matches exactly - the
    // g_3d_cascuv1_cb shape verbatim, counter-gated).
    WGPUBufferDescriptor cbd = WGPU_BUFFER_DESCRIPTOR_INIT;
    cbd.size = 16;
    cbd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    WGPUBuffer cub = wgpuDeviceCreateBuffer(h->device, &cbd);
    if (cub == NULL || nh3d_error_gen() != gen0) {
        if (cub != NULL) wgpuBufferRelease(cub);
        return 0;   // NO latch (retryable)
    }
    // The DEDICATED 9-entry layout (the binding table documented at
    // kSkinRenderCascWgsl's header - the single source of truth for the entry
    // order below; binding 0 keeps Vertex|Fragment because vs_skin AND the
    // fragment stage both read the SkinU uniform).
    WGPUBindGroupLayoutEntry ce[9];
    ce[0] = (WGPUBindGroupLayoutEntry){ .binding = 0,
        .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    ce[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    ce[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Depth, .viewDimension = WGPUTextureViewDimension_2D } };
    ce[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Comparison } };
    ce[4] = (WGPUBindGroupLayoutEntry){ .binding = 4, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    ce[5] = (WGPUBindGroupLayoutEntry){ .binding = 5, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    ce[6] = (WGPUBindGroupLayoutEntry){ .binding = 6, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    ce[7] = (WGPUBindGroupLayoutEntry){ .binding = 7, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    ce[8] = (WGPUBindGroupLayoutEntry){ .binding = 8, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    WGPUBindGroupLayoutDescriptor cbld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    cbld.entries = ce;
    cbld.entryCount = 9;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &cbld);
    if (blay == NULL || nh3d_error_gen() != gen0) {
        if (blay != NULL) wgpuBindGroupLayoutRelease(blay);
        wgpuBufferRelease(cub);
        return 0;   // NO latch (retryable)
    }
    WGPUPipelineLayoutDescriptor cplld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    cplld.bindGroupLayoutCount = 1;
    cplld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(h->device, &cplld);
    if (play == NULL || nh3d_error_gen() != gen0) {
        if (play != NULL) wgpuPipelineLayoutRelease(play);
        wgpuBindGroupLayoutRelease(blay);
        wgpuBufferRelease(cub);
        return 0;   // NO latch (retryable)
    }
    // GATED bind-group creation (the usage-validation window - the R126/R127
    // bad-usage finding). NINE entries - the entry order MIRRORS THE LAYOUT
    // EXACTLY (the R143 silent-wrong class). The material/atlas/sampler handles
    // are recaptured LIVE (resolution- and sampler-stable, the nh3d_rebind_skin
    // precedent); the non-NULL precondition is checked at the function top.
    WGPUBindGroupEntry cge[9];
    cge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_skin_vpub, .offset = 0, .size = 176 };
    cge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = g_3d_shviewc[0][0] };
    cge[2] = (WGPUBindGroupEntry){ .binding = 2, .textureView = g_3d_shviewc[0][1] };
    cge[3] = (WGPUBindGroupEntry){ .binding = 3, .sampler = g_3d_svsamp };
    cge[4] = (WGPUBindGroupEntry){ .binding = 4, .buffer = g_3d_biasub, .offset = 0, .size = 8 };
    cge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = g_3d_matub, .offset = 0, .size = 64 };
    cge[6] = (WGPUBindGroupEntry){ .binding = 6, .textureView = h->atlas_view };
    cge[7] = (WGPUBindGroupEntry){ .binding = 7, .sampler = nh3d_eff_samp(h) };  // part 13: effective atlas sampler
    cge[8] = (WGPUBindGroupEntry){ .binding = 8, .buffer = cub, .offset = 0, .size = 16 };
    WGPUBindGroupDescriptor cbgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    cbgd.layout = blay;
    cbgd.entries = cge;
    cbgd.entryCount = 9;
    int gen2 = nh3d_error_gen();
    WGPUBindGroup bgc = wgpuDeviceCreateBindGroup(h->device, &cbgd);
    if (bgc == NULL || nh3d_error_gen() != gen2) {
        if (bgc != NULL) wgpuBindGroupRelease(bgc);
        wgpuPipelineLayoutRelease(play);
        wgpuBindGroupLayoutRelease(blay);
        wgpuBufferRelease(cub);
        return 0;   // NO latch (retryable)
    }
    // Clean window: commit the locals to the globals. g_3d_skinr_casc_ready is
    // set LAST so a partial failure can never expose a half-built state.
    g_3d_skinr_casc_blay = blay;
    g_3d_skinr_casc_play = play;
    g_3d_skinr_cascub = cub;
    g_3d_skinr_bg_casc = bgc;
    g_3d_skinr_casc_ready = 1;
    return 1;
}

/// Arc C deepening part 28: rebuild helper is nh3d_rebind_skin_casc (defined
/// near nh3d_rebind_skin - the resize/slot/atlas-sampler rebuild paths reach it
/// through the forward declaration at the file's top). The FOUR cascade pipeline
/// ensures below each mirror their BINARY sibling's shape VERBATIM (vertex
/// state / blend / depth-stencil / cull) with THREE changes: the cascade module
/// string + fragment entry, the DEDICATED g_3d_skinr_casc_play layout, and the
/// nh3d_skinr_casc_ensure precondition. Each is lazy + retryable (NO failed
/// latch - the nh3d_skinalpha_ensure shape); g_3d_pipe_skin* is committed LAST.
/// Called ONLY from nh3d_compute_skin_render's cascade routing - the default
/// path never reaches them.

/// PART 28: lazy one-time setup of the OPAQUE binary cascade variant. Vertex
/// state IDENTICAL to the binary variant (stride 32, three standing attributes
/// - vs_skin is verbatim from kSkinRenderCascWgsl); NO blend state (the opaque
/// convention); depth WRITE ENABLED + Less (the binary variant's shape
/// verbatim); cull None (the witness strip may flip winding under rotation).
static int nh3d_skincasc_ensure(const Nh3dHost *h) {
    if (g_3d_pipe_skincasc != NULL) return 1;
    if (!nh3d_skinr_casc_ensure(h)) return 0;
    if (h->device == NULL) return 0;
    // GATED module creation (the naga parse window).
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kSkinRenderCascWgsl;
    wsl.code.length = strlen(kSkinRenderCascWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-skin-render-casc-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (retryable)
    }
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32;
    vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3;
    vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod;
    vstate.entryPoint = sv3("vs_skin");
    vstate.bufferCount = 1;
    vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod;
    fstate.entryPoint = sv3("fs_skin_casc");
    fstate.targetCount = 1;
    fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-compute-skin-render-casc");
    rpd.layout = g_3d_skinr_casc_play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_None;
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (retryable)
    }
    // Clean window: commit + release our module handle (the pipeline holds its
    // own reference).
    g_3d_pipe_skincasc = pipe;
    wgpuShaderModuleRelease(mod);
    return 1;
}

/// PART 28: lazy one-time setup of the TRANSPARENT binary cascade variant - the
/// nh3d_skinalpha_ensure shape with the cascade module: STRAIGHT-alpha src-over
/// blend (SrcAlpha / OneMinusSrcAlpha / Add) + depth WRITE DISABLED (the TEST
/// retained - the sw3d transparent-does-not-write-depth convention).
static int nh3d_skincascalpha_ensure(const Nh3dHost *h) {
    if (g_3d_pipe_skincascalpha != NULL) return 1;
    if (!nh3d_skinr_casc_ensure(h)) return 0;
    if (h->device == NULL) return 0;
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kSkinRenderAlphaCascWgsl;
    wsl.code.length = strlen(kSkinRenderAlphaCascWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-skin-render-casc-alpha-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (retryable)
    }
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32;
    vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3;
    vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod;
    vstate.entryPoint = sv3("vs_skin");
    vstate.bufferCount = 1;
    vstate.buffers = &vbl;
    // THE BLEND STATE (the binary alpha variant's shape verbatim): STRAIGHT-
    // alpha src-over.
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUBlendComponent bc = WGPU_BLEND_COMPONENT_INIT;
    bc.srcFactor = WGPUBlendFactor_SrcAlpha;
    bc.dstFactor = WGPUBlendFactor_OneMinusSrcAlpha;
    bc.operation = WGPUBlendOperation_Add;
    WGPUBlendState bs = WGPU_BLEND_STATE_INIT;
    bs.color = bc;
    bs.alpha = bc;
    cts.blend = &bs;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod;
    fstate.entryPoint = sv3("fs_skin_alpha_casc");
    fstate.targetCount = 1;
    fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-compute-skin-render-casc-alpha");
    rpd.layout = g_3d_skinr_casc_play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_None;
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_False;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (retryable)
    }
    g_3d_pipe_skincascalpha = pipe;
    wgpuShaderModuleRelease(mod);
    return 1;
}

/// PART 28: lazy one-time setup of the OPAQUE uv1 cascade variant - the
/// nh3d_skinuv1_ensure shape with the cascade module: TWO-buffer vertex state
/// (buffer 0: the standing stride-32 vout layout; buffer 1: the stride-8 vout1
/// layout - uv1 Float32x2 @0 -> shader location 3), NO blend state, depth WRITE
/// ENABLED + Less.
static int nh3d_skincascuv1_ensure(const Nh3dHost *h) {
    if (g_3d_pipe_skincascuv1 != NULL) return 1;
    if (!nh3d_skinr_casc_ensure(h)) return 0;
    if (h->device == NULL) return 0;
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kSkinRenderUv1CascWgsl;
    wsl.code.length = strlen(kSkinRenderUv1CascWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-skin-render-casc-uv1-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (retryable)
    }
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexAttribute vb1[1];
    vb1[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 3 };
    WGPUVertexBufferLayout vbl[2];
    vbl[0].arrayStride = 32;
    vbl[0].stepMode = WGPUVertexStepMode_Vertex;
    vbl[0].attributeCount = 3;
    vbl[0].attributes = va;
    vbl[1].arrayStride = 8;
    vbl[1].stepMode = WGPUVertexStepMode_Vertex;
    vbl[1].attributeCount = 1;
    vbl[1].attributes = vb1;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod;
    vstate.entryPoint = sv3("vs_skin");
    vstate.bufferCount = 2;
    vstate.buffers = vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod;
    fstate.entryPoint = sv3("fs_skin_uv1_casc");
    fstate.targetCount = 1;
    fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-compute-skin-render-casc-uv1");
    rpd.layout = g_3d_skinr_casc_play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_None;
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_True;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (retryable)
    }
    g_3d_pipe_skincascuv1 = pipe;
    wgpuShaderModuleRelease(mod);
    return 1;
}

/// PART 28: lazy one-time setup of the TRANSPARENT uv1 cascade variant - the
/// nh3d_skinuv1alpha_ensure shape with the cascade module: the SAME two-buffer
/// vertex state, STRAIGHT-alpha src-over blend, depth WRITE DISABLED + Less
/// retained.
static int nh3d_skincascuv1alpha_ensure(const Nh3dHost *h) {
    if (g_3d_pipe_skincascuv1alpha != NULL) return 1;
    if (!nh3d_skinr_casc_ensure(h)) return 0;
    if (h->device == NULL) return 0;
    int gen0 = nh3d_error_gen();
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = kSkinRenderAlphaUv1CascWgsl;
    wsl.code.length = strlen(kSkinRenderAlphaUv1CascWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv3("nh-3d-compute-skin-render-casc-uv1-alpha-shader");
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(h->device, &smd);
    if (mod == NULL || nh3d_error_gen() != gen0) {
        if (mod != NULL) wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (retryable)
    }
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexAttribute vb1[1];
    vb1[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 3 };
    WGPUVertexBufferLayout vbl[2];
    vbl[0].arrayStride = 32;
    vbl[0].stepMode = WGPUVertexStepMode_Vertex;
    vbl[0].attributeCount = 3;
    vbl[0].attributes = va;
    vbl[1].arrayStride = 8;
    vbl[1].stepMode = WGPUVertexStepMode_Vertex;
    vbl[1].attributeCount = 1;
    vbl[1].attributes = vb1;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod;
    vstate.entryPoint = sv3("vs_skin");
    vstate.bufferCount = 2;
    vstate.buffers = vbl;
    // THE BLEND STATE (the binary alpha variant's shape verbatim): STRAIGHT-
    // alpha src-over.
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUBlendComponent bc = WGPU_BLEND_COMPONENT_INIT;
    bc.srcFactor = WGPUBlendFactor_SrcAlpha;
    bc.dstFactor = WGPUBlendFactor_OneMinusSrcAlpha;
    bc.operation = WGPUBlendOperation_Add;
    WGPUBlendState bs = WGPU_BLEND_STATE_INIT;
    bs.color = bc;
    bs.alpha = bc;
    cts.blend = &bs;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod;
    fstate.entryPoint = sv3("fs_skin_alpha_uv1_casc");
    fstate.targetCount = 1;
    fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv3("nh-3d-pipeline-compute-skin-render-casc-uv1-alpha");
    rpd.layout = g_3d_skinr_casc_play;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    rpd.primitive.cullMode = WGPUCullMode_None;
    WGPUDepthStencilState dss = WGPU_DEPTH_STENCIL_STATE_INIT;
    dss.format = WGPUTextureFormat_Depth32Float;
    dss.depthWriteEnabled = WGPUOptionalBool_False;
    dss.depthCompare = WGPUCompareFunction_Less;
    WGPUStencilFaceState sf = { .compare = WGPUCompareFunction_Never,
        .failOp = WGPUStencilOperation_Keep, .depthFailOp = WGPUStencilOperation_Keep,
        .passOp = WGPUStencilOperation_Keep };
    dss.stencilFront = sf;
    dss.stencilBack = sf;
    dss.stencilReadMask = 0;
    dss.stencilWriteMask = 0;
    rpd.depthStencil = &dss;
    int gen1 = nh3d_error_gen();
    WGPURenderPipeline pipe = wgpuDeviceCreateRenderPipeline(h->device, &rpd);
    if (pipe == NULL || nh3d_error_gen() != gen1) {
        if (pipe != NULL) wgpuRenderPipelineRelease(pipe);
        wgpuShaderModuleRelease(mod);
        return 0;   // NO latch (retryable)
    }
    g_3d_pipe_skincascuv1alpha = pipe;
    wgpuShaderModuleRelease(mod);
    return 1;
}

int nh3d_compute_skin_setup(const Nh3dHost *h, const float *verts, uint64_t nv,
                            const float *attrs, const float *invbind, uint64_t ninv,
                            const uint16_t *idx, uint64_t ni) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work
    // (house setter/draw convention): NULL host/device/queue, NULL
    // verts/attrs/invbind/idx, nv == 0 or > NH3D_SKIN_MAX_VERTS, ninv == 0 or
    // > NH3D_SKIN_MAX_JOINTS, ni == 0 or > NH3D_SKIN_MAX_IDX, or ANY index
    // >= nv -> rc 1 with NO GPU work. The index validation is LOAD-BEARING: an
    // out-of-range index is a SILENT GPU-side OOB read otherwise (the over-
    // capacity class is silent GPU-side - the R128/R129 probe matrix).
    // Documented rc form: 0 = success, 1 = refusal/failure. Writes the seed
    // streams into the module-owned buffers (created LAZILY at the caps on the
    // first call - counter-gated + latched) and records the counts; RESETS the
    // pose state (g_3d_skin_nj = 0 - a fresh pose must precede any
    // readback/render after a re-setup). NO dispatch and NO submit (the seed
    // precedent: the queueWriteBuffer writes land before the next pose's
    // dispatch via queue ordering). REQUIRES an initialized host (device +
    // queue) ONLY - the lane is independent of the render resources.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (verts == NULL || attrs == NULL || invbind == NULL || idx == NULL) return 1;
    if (nv == 0 || nv > (uint64_t)NH3D_SKIN_MAX_VERTS) return 1;
    if (ninv == 0 || ninv > (uint64_t)NH3D_SKIN_MAX_JOINTS) return 1;
    if (ni == 0 || ni > (uint64_t)NH3D_SKIN_MAX_IDX) return 1;
    for (uint64_t i = 0; i < ni; i++) {
        if ((uint64_t)idx[i] >= nv) return 1;   // OOB index refused closed
    }
    if (!nh3d_skin_ensure(h)) return 1;   // lane latched/failed -> fail closed
    // Upload the seed streams (the in-place write - a re-setup overwrites the
    // persisted state; queueWriteBuffer requires CopyDst, which all four
    // buffers carry).
    wgpuQueueWriteBuffer(h->queue, g_3d_skin_vin, 0, verts, (size_t)nv * NH3D_SKIN_ATTR_F32 * sizeof(float));
    wgpuQueueWriteBuffer(h->queue, g_3d_skin_attrs, 0, attrs, (size_t)nv * NH3D_SKIN_ATTR_F32 * sizeof(float));
    wgpuQueueWriteBuffer(h->queue, g_3d_skin_invbind, 0, invbind, (size_t)ninv * 16u * sizeof(float));
    wgpuQueueWriteBuffer(h->queue, g_3d_skin_ib, 0, idx, (size_t)ni * sizeof(uint16_t));
    g_3d_skin_nv = nv;
    g_3d_skin_ninv = ninv;
    g_3d_skin_ni = ni;
    g_3d_skin_nj = 0;   // re-setup resets the pose state (U2 discipline)
    // Arc C part 24: a fresh seed INVALIDATES any previously uploaded uv1
    // stream (the new geometry's vertex count may differ; a stale uv1 would
    // bind to the wrong vertices). The presence latch resets with the seed -
    // NEUTRAL for consumers that never upload uv1 (the latch stays 0).
    g_3d_skin_uv1_present = 0;
    return 0;
}

/// Arc C deepening part 24 (skinning-lane base-uv1): upload the OPTIONAL uv1
/// stream (nv * 2 f32, one (u,v) pair per seeded vertex, stride 2) into the
/// compute lane's vin1 buffer and set the PRESENCE LATCH. The next pose's
/// dispatch copies vin1 -> vout1 (the pure passthrough riding the LBS kernel);
/// the render entry's routing (base_uv1_eff = the engine's SHARED base_tex_uv1
/// material state ANDed with this latch) then selects the uv1 render variants,
/// whose base-color atlas sample rides the uv1 interpolant (the mesh lane's
/// R142-R148 base_tex_uv1 semantics realized on the skinning lane). NO new
/// setter symbol for the route flag itself - the mesh lane's
/// nh3d_set_material_base_tex_uv1 is the SINGLE source of truth for the route
/// (compSkin3's verified design: the engine's shared base_tex_uv1 state ANDed
/// with the uv1 presence latch).
/// FAIL-CLOSED (rc form: 0 = success, 1 = refusal/failure): NULL host/device/
/// queue, NULL uv1, nv == 0 or > NH3D_SKIN_MAX_VERTS, the lane NOT LIVE (the
/// pre-setup U2 form), nv != the seeded vertex count (THE LOAD-BEARING GUARD -
/// a short/long uv1 stream would read zeros / leave vout1 stale against the
/// wrong vertex span), or a non-finite uv1 entry -> rc 1 with NO GPU work.
/// SIDE EFFECTS on success: writes the stream (queueWriteBuffer requires
/// CopyDst - vin1 carries it), sets the presence latch, and RESETS the pose
/// state (g_3d_skin_nj = 0 - U2 discipline: vout1 is STALE until the next
/// dispatch, so a render between the upload and a re-pose must refuse rather
/// than draw undefined uv1 coordinates). NO dispatch and NO submit (the seed
/// precedent: the write lands before the next pose's dispatch via queue
/// ordering). REQUIRES an initialized host (device + queue) ONLY. Single-
/// threaded-main assumption matches the lane.
int nh3d_compute_skin_uv1(const Nh3dHost *h, const float *uv1, uint64_t nv) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (uv1 == NULL) return 1;
    if (nv == 0 || nv > (uint64_t)NH3D_SKIN_MAX_VERTS) return 1;
    if (g_3d_skin_vin == NULL) return 1;   // lane not live (U2 precedent)
    if (nv != g_3d_skin_nv) return 1;      // mismatch with the seeded count
    for (uint64_t i = 0; i < nv * 2u; i++) {
        if (!isfinite(uv1[i])) return 1;
    }
    wgpuQueueWriteBuffer(h->queue, g_3d_skin_vin1, 0, uv1, (size_t)nv * 2u * sizeof(float));
    g_3d_skin_uv1_present = 1;
    g_3d_skin_nj = 0;   // re-pose required before the next render (U2 discipline)
    return 0;
}

int nh3d_compute_skin_pose(const Nh3dHost *h, const float *poses, uint64_t njoints) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work:
    // NULL host/device/queue/poses, the lane NOT LIVE (the pre-setup U2 form:
    // called BEFORE any successful setup -> refuse, never pose undefined
    // geometry), njoints == 0 or > NH3D_SKIN_MAX_JOINTS, njoints > the seeded
    // ninv (a pose past the inverse-bind set would read unseeded palette
    // slots), or a non-finite pose entry -> rc 1 with NO GPU work. Documented
    // rc form: 0 = success, 1 = refusal/failure. Advances the skeleton ONE
    // frame: uploads the joint world matrices + the SParams uniform (njoints,
    // nverts) and runs BOTH kernels in ONE submit - the palette pass THEN the
    // vertex-skin pass, as TWO compute passes in ONE command encoder (the
    // probe's chaining verdict: the pass boundary synchronizes the palette
    // write before the skin read; back-to-back unfenced submits are NOT safe
    // for this dependency class - the stale-read finding). Fire-and-forget (no
    // readback - consumers use the readback entry or the render entry). The
    // over-limit DIRECT dispatch class is CAPTURABLE at Finish (the part-5
    // matrix), so the encode-window gate covers it; the kernels' own count
    // guards bound the workgroup-round-up tails. REQUIRES an initialized host
    // (device + queue) ONLY.
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (g_3d_skin_vin == NULL) return 1;   // lane not live (U2 precedent)
    if (poses == NULL) return 1;
    if (njoints == 0 || njoints > (uint64_t)NH3D_SKIN_MAX_JOINTS) return 1;
    if (njoints > g_3d_skin_ninv) return 1;   // pose past the inverse-bind set
    for (uint64_t i = 0; i < njoints * 16u; i++) {
        if (!isfinite(poses[i])) return 1;
    }
    // Write the poses + the params uniform (the in-place update - the R126
    // count-uniform pattern; SParams field offsets: njoints@0, nverts@4).
    wgpuQueueWriteBuffer(h->queue, g_3d_skin_poses, 0, poses, (size_t)njoints * 16u * sizeof(float));
    float ub[4];
    ub[0] = 0.0f; ub[1] = 0.0f; ub[2] = 0.0f; ub[3] = 0.0f;
    uint32_t nj32 = (uint32_t)njoints;
    uint32_t nv32 = (uint32_t)g_3d_skin_nv;
    memcpy(&ub[0], &nj32, sizeof(nj32));
    memcpy(&ub[1], &nv32, sizeof(nv32));
    wgpuQueueWriteBuffer(h->queue, g_3d_skin_ub, 0, ub, sizeof(ub));
    // Encode (the probe-verified chaining shape): ONE command encoder carries
    // TWO compute passes. Pass 1 (palette): dispatch ceil(njoints/64)
    // workgroups in X (Y=Z=1). Pass 2 (skin): dispatch ceil(nv/64) workgroups.
    // Each kernel guards its own count (gid.x >= params.njoints / nverts), so
    // the round-up tails are inert.
    int genE = nh3d_error_gen();
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    WGPUComputePassDescriptor cpd = WGPU_COMPUTE_PASS_DESCRIPTOR_INIT;
    WGPUComputePassEncoder cp1 = wgpuCommandEncoderBeginComputePass(enc, &cpd);
    if (cp1 == NULL) { wgpuCommandEncoderRelease(enc); return 1; }
    wgpuComputePassEncoderSetPipeline(cp1, g_3d_pipe_skinpal);
    wgpuComputePassEncoderSetBindGroup(cp1, 0, g_3d_skin_pal_bg, 0, NULL);
    uint32_t wgp = (uint32_t)((njoints + (uint64_t)NH3D_COMPUTE_WORKGROUP - 1u) / (uint64_t)NH3D_COMPUTE_WORKGROUP);
    wgpuComputePassEncoderDispatchWorkgroups(cp1, wgp, 1, 1);
    wgpuComputePassEncoderEnd(cp1);
    WGPUComputePassEncoder cp2 = wgpuCommandEncoderBeginComputePass(enc, &cpd);
    if (cp2 == NULL) { wgpuCommandEncoderRelease(enc); return 1; }
    wgpuComputePassEncoderSetPipeline(cp2, g_3d_pipe_skinvert);
    wgpuComputePassEncoderSetBindGroup(cp2, 0, g_3d_skin_vert_bg, 0, NULL);
    uint32_t wgv = (uint32_t)((g_3d_skin_nv + (uint64_t)NH3D_COMPUTE_WORKGROUP - 1u) / (uint64_t)NH3D_COMPUTE_WORKGROUP);
    wgpuComputePassEncoderDispatchWorkgroups(cp2, wgv, 1, 1);
    wgpuComputePassEncoderEnd(cp2);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the R127 discipline: a dirty Finish releases the
    // handle and NEVER submits it - the part-5 matrix shows the missing-
    // VERTEX/INDEX-usage and over-limit-direct-dispatch classes all fire HERE
    // with a NON-NULL cmd; submitting one aborts via Path B).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 1;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    g_3d_skin_nj = njoints;
    return 0;
}

int nh3d_compute_skin_readback(const Nh3dHost *h, float *out, uint64_t max_f32) {
    // Fail-closed refusals BEFORE any GPU work (documented COUNT form: f32
    // count written >0, or 0 = refusal/failure): NULL host/device/queue/out,
    // max_f32 == 0, the lane NOT LIVE (the pre-setup U2 form), the PRE-POSE U2
    // form (no successful pose yet - never hand back undefined state), max_f32
    // < the total ([palette njoints*16 | skinned verts nv*8] f32), or a
    // latched/failed creation. Hands back the last pose's outputs through the
    // dedicated staging buffer (the R99 submit->map->poll->copy->unmap
    // ordering; the staging is dedicated to this lane). Blocks until the
    // copies complete (C-side device poll).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 0;
    if (out == NULL || max_f32 == 0) return 0;
    if (g_3d_skin_vin == NULL) return 0;   // lane not live (U2 precedent)
    if (g_3d_skin_nj == 0) return 0;       // pre-pose (U2 precedent)
    uint64_t total = g_3d_skin_nj * 16u + g_3d_skin_nv * NH3D_SKIN_ATTR_F32;
    if (max_f32 < total) return 0;
    uint64_t pbytes = g_3d_skin_nj * 16u * sizeof(float);   // palette bytes
    // Encode the two copies (palette -> stag[0], vout -> stag[pbytes]) in ONE
    // encoder (the R128 readback's two-copy shape).
    int genE = nh3d_error_gen();
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 0;
    wgpuCommandEncoderCopyBufferToBuffer(enc, g_3d_skin_palette, 0, g_3d_skin_stag, 0, pbytes);
    wgpuCommandEncoderCopyBufferToBuffer(enc, g_3d_skin_vout, 0, g_3d_skin_stag, pbytes, (size_t)g_3d_skin_nv * NH3D_SKIN_ATTR_F32 * sizeof(float));
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the R127 discipline).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 0;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    // HOUSE ORDERING (the R99 abort-trap discipline, verbatim): MAP AFTER
    // SUBMIT, then the blocking DevicePoll resolves BOTH the copies and the
    // map (the AllowSpontaneous no-op callback fires spontaneously inside the
    // poll), so GetMappedRange never sees an unmapped buffer (Path B).
    WGPUBufferMapCallbackInfo mi = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
    mi.mode = WGPUCallbackMode_AllowSpontaneous;
    mi.callback = nh3d_dmap_cb;
    wgpuBufferMapAsync(g_3d_skin_stag, WGPUMapMode_Read, 0, total * sizeof(float), mi);
    wgpuDevicePoll(h->device, WGPU_TRUE, NULL);
    const float *mapped = (const float *)wgpuBufferGetMappedRange(g_3d_skin_stag, 0, total * sizeof(float));
    if (mapped == NULL) { wgpuBufferUnmap(g_3d_skin_stag); return 0; }
    memcpy(out, mapped, (size_t)total * sizeof(float));
    wgpuBufferUnmap(g_3d_skin_stag);
    return (int)total;
}

int nh3d_compute_skin_render(const Nh3dHost *h, const float *vp, const float *color,
                             const float *light, float ambient, int clear_first) {
    // Fail-closed argument validation BEFORE any state mutation or GPU work:
    // NULL host/device/queue/scene_view/vp/color/light, clear_first outside
    // {0,1}, the lane NOT LIVE (the pre-setup U2 form), the PRE-POSE U2 form
    // (no successful pose yet - never draws undefined skinned content), or a
    // non-finite vp/color/light entry or ambient -> rc 1 with NO GPU work.
    // Documented rc form: 0 = success, 1 = refusal/failure. Renders the
    // skinned vertex stream through the DEDICATED skinning pipeline - the
    // compute-written vout buffer (Storage|VERTEX|COPY_SRC) binds as a VERTEX
    // BUFFER at the stride-32 mesh layout, indexed by DrawIndexed from the
    // dedicated index buffer (the mesh-lane integration: zero readback, zero
    // host-side blending per frame). PART 7 SHADING: `color` is the ALBEDO and
    // fs_skin applies the mesh lane's Lambert composition (ambient floor +
    // directional light on the skinned normal); `light` is the caller-
    // normalized direction (the fs_mesh vp.light convention) and `ambient` the
    // Lambert floor. NEUTRALITY: ambient=1.0 reproduces the pre-part-7 flat-
    // color output BYTE-EXACTLY (the (1-1)*lam = 0 mechanism in fs_skin).
    // PART 8 SHADOW-SLOT VARIANT (the R132-priced gap item lands here): fs_skin
    // ALSO multiplies the lit color by the BINARY shadow factor sampled from
    // the engine's SHARED slot-0 shadow map (the fs_mesh composition verbatim -
    // one shadow-consumption vocabulary across both lanes). The light-space
    // position rides the uniform's lvp field (uploaded from the STANDING slot-0
    // shadow state - nh3d_shadow_viewproj_at(0), the caller never supplies it)
    // and the comparison bias rides the SHARED BiasU (uploaded per draw from
    // the standing slot-0 knob g_3d_shl_bias[0] - the skinning lane READS the
    // standing knob and carries NO knob of its own). ALWAYS-ON (no knob, no
    // signature change - the faithful analogue of the mesh lane's unconditional
    // binary sampling): NEUTRALITY comes from the all-lit degeneration (an
    // all-lit shadow map reads factor 1.0 -> c * 1.0 = c BYTE-EXACT -> output
    // identical to the pre-part-7 unshadowed shade) PLUS the lane-usage opt-in
    // (consumers that never call the part-5 entries are byte-identical by
    // construction). SLOT SCOPE: slot 0 only (slot selection is a follow-up).
    // THE clear_first convention is the R127-R129 view-render precedent
    // (1 clears the scene attachment to the standing clear value AND the light
    // target to black opaque for the fs_comp pure passthrough; 0 loads them).
    // PART 7 DEPTH INTEGRATION: the pass carries the standing depth-stencil
    // attachment (the module's Depth32Float depth texture; load/clear follows
    // clear_first EXACTLY like the mesh lane's nh3d_draw_mesh_slot - clear
    // value 1.0) and the pipeline carries the matching depth-stencil STATE
    // (write + Less + stencil disabled), so skinned geometry occludes AND is
    // occluded by mesh-lane draws in the shared depth buffer. The part-7 probe
    // measured BOTH mismatch directions (state-without-attachment /
    // attachment-without-state) as CAPTURABLE Finish-time validation errors -
    // the encode-window gate below covers them. DEPTH CONVENTION (probe-
    // measured on this stack): the depth-buffer value equals clip_z/clip_w
    // DIRECTLY with visible range [0,1] (negative z clips) - witness designs
    // use dyadic z planes (0.25/0.5) for exact depth oracles. REQUIRES the
    // standard draw-prerequisite class (nh3d_ensure).
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (h->scene_view == NULL) return 1;
    if (vp == NULL || color == NULL || light == NULL) return 1;
    if (clear_first != 0 && clear_first != 1) return 1;
    if (g_3d_skin_vin == NULL) return 1;   // lane not live (U2 precedent)
    if (g_3d_skin_nj == 0) return 1;   // pre-pose (U2 precedent)
    for (int i = 0; i < 16; i++) { if (!isfinite(vp[i])) return 1; }
    for (int i = 0; i < 4; i++) { if (!isfinite(color[i])) return 1; }
    for (int i = 0; i < 3; i++) { if (!isfinite(light[i])) return 1; }
    if (!isfinite(ambient)) return 1;
    if (!nh3d_ensure(h)) return 1;         // standard draw-prerequisite class
    if (g_3d_dview == NULL) return 1;      // part 7: the depth attachment target
    if (!nh3d_skinr_ensure(h)) return 1;   // render lane (gated+latched)
    // PART 10: TRANSPARENCY selection - the mesh lane's R135 bottom-of-chain
    // convention applied to the skinning lane: color.a < 1.0 routes THIS draw
    // through the lazily created TRANSPARENT pipeline variant (blend state
    // SrcAlpha/OneMinusSrcAlpha/Add + depth WRITE disabled, test retained -
    // the sw3d transparent-does-not-write-depth convention). The bind group
    // stays the binary variant's (g_3d_skinr_bg - the variant wraps the SHARED
    // layout, zero new capture sites). color.a >= 1.0 (the standing consumer
    // convention) keeps this draw on the opaque pipeline BYTE-IDENTICALLY (the
    // selection rule never routes it there; the default module string is
    // untouched - the round-103/R135 variant-isolation precedent). A device
    // rejecting the variant fails THIS draw closed (rc 1; no latch - the
    // nh3d_alpha_ensure shape). DOCUMENTED DEFERRAL: the skinning lane sits
    // OUTSIDE the mesh lane's MRT/USER/PBR/cascade/PCF precedence chain
    // entirely (a dedicated pipeline), so there are no higher-priority knobs
    // to exclude here - the selection is purely the alpha factor.
    // Arc C deepening part 24 (skinning-lane base-uv1): the ROUTING rule -
    // base_uv1_eff = the engine's SHARED g_3d_base_tex_uv1 material state (the
    // mesh lane's R142-R148 setter family - ONE source of truth for the route,
    // NO new setter symbol) ANDed with the uv1 PRESENCE latch (set by
    // nh3d_compute_skin_uv1, reset by a re-setup). The four-way pipeline
    // selection: (alpha < 1.0 ? transparent : opaque) x (base_uv1_eff ? uv1 :
    // binary). NEUTRALITY: consumers that never upload uv1 keep presence=0 ->
    // the binary pipelines BYTE-IDENTICALLY (the selection rule never routes
    // them to the uv1 variants; the DEFAULT module strings are untouched -
    // the round-103/R135 variant-isolation precedent). A device rejecting a
    // uv1 variant fails THIS draw closed (rc 1; no latch - the
    // nh3d_skinalpha_ensure shape).
    int base_uv1_eff = (g_3d_base_tex_uv1 != 0) && g_3d_skin_uv1_present;
    // Arc C deepening part 28 (skinned CASCADE consumption): the CASCADE
    // dimension - the engine's SHARED slot-0 cascade knob g_3d_shl_casc_on[0]
    // (the skin lane READS the standing knob and carries NO knob of its own -
    // the bias-knob policy verbatim; the lane's slot scope is slot 0, matching
    // the binary shadow-slot variant's scope). When ON, THIS draw routes through
    // the DEDICATED cascade lane (the 9-entry layout + g_3d_skinr_bg_casc + the
    // four lazy cascade pipeline variants - the fs_mesh_cascade selection +
    // crossfade over the slot's TWO cascade range maps); when OFF (the DEFAULT),
    // the binary lane runs BYTE-IDENTICALLY (the selection rule never routes it
    // to the cascade lane; the cascade module strings are NEVER compiled unless
    // the knob is first enabled with a skin render - the round-103 variant-
    // isolation precedent). The CascU upload carries the split DERIVED from the
    // slot's CURRENT near/far + blend at call time (one source of truth - a
    // later volume set retunes it automatically; the mesh lane's cascade branch
    // convention verbatim). A device rejecting a cascade resource fails THIS
    // draw closed (rc 1; no latch - the nh3d_skinalpha_ensure shape). The eight-
    // way selection: (alpha < 1.0 ? transparent : opaque) x (base_uv1_eff ? uv1
    // : binary) x (casc_eff ? cascade : binary).
    int casc_eff = g_3d_shl_casc_on[0];
    WGPURenderPipeline pipe = g_3d_pipe_skin;
    int use_uv1buf = 0;
    if (casc_eff) {
        if (!nh3d_skinr_casc_ensure(h)) return 1;
        float scu[4];
        nh3d_cascade_params_at(0, scu);
        wgpuQueueWriteBuffer(h->queue, g_3d_skinr_cascub, 0, scu, 16u);
        if (color[3] < 1.0f) {
            if (base_uv1_eff) {
                if (!nh3d_skincascuv1alpha_ensure(h)) return 1;
                pipe = g_3d_pipe_skincascuv1alpha;
                use_uv1buf = 1;
            } else {
                if (!nh3d_skincascalpha_ensure(h)) return 1;
                pipe = g_3d_pipe_skincascalpha;
            }
        } else {
            if (base_uv1_eff) {
                if (!nh3d_skincascuv1_ensure(h)) return 1;
                pipe = g_3d_pipe_skincascuv1;
                use_uv1buf = 1;
            } else {
                if (!nh3d_skincasc_ensure(h)) return 1;
                pipe = g_3d_pipe_skincasc;
            }
        }
    } else if (color[3] < 1.0f) {
        if (base_uv1_eff) {
            if (!nh3d_skinuv1alpha_ensure(h)) return 1;
            pipe = g_3d_pipe_skinuv1alpha;
            use_uv1buf = 1;
        } else {
            if (!nh3d_skinalpha_ensure(h)) return 1;
            pipe = g_3d_pipe_skinalpha;
        }
    } else if (base_uv1_eff) {
        if (!nh3d_skinuv1_ensure(h)) return 1;
        pipe = g_3d_pipe_skinuv1;
        use_uv1buf = 1;
    }
    // Write the SkinU uniform (PART 8: 176 bytes - vp column-major 16 floats
    // @0..63, color/albedo 4 floats @64..79, light 3 floats @80..91 + TEXON
    // @92 (the part-10 rename of pad0 - NO size change), ambient @96 + pads
    // @100..111, lvp 16 floats @112..175 - the WGSL struct offsets; the
    // view_proj convention). The remaining pad fields are written ZERO (the
    // MatU/FogP upload pattern - no uninitialized uniform bytes).
    // PART 8: lvp rides the STANDING slot-0 shadow state (nh3d_shadow_viewproj_
    // at(0) - the SAME builder the shadow pass uploads; one source of truth,
    // the caller never supplies it, mirroring the mesh lane's VP uniform).
    float vub[44];
    for (int i = 0; i < 16; i++) vub[i] = vp[i];
    for (int i = 0; i < 4; i++) vub[16 + i] = color[i];
    vub[20] = light[0];
    vub[21] = light[1];
    vub[22] = light[2];
    // PART 10: the pad0 slot @92 is now the TEXTURE GATE (the R134 pad4->unlit
    // / R135 pad0->alpha rename precedent - NO size change): uploaded from the
    // g_3d_skin_tex module state (DEFAULT 0 = byte-inert - the neutrality
    // mechanism for the atlas multiply; kSkinRenderWgsl's TEXTURE GATING
    // record).
    vub[23] = (float)g_3d_skin_tex;
    vub[24] = ambient;
    // Arc C part 24: the pad1 slot @100 is now the EFFECTIVE base-uv1 route
    // flag (the R134 pad4->unlit / R135 pad0->alpha / part-10 pad0->texon
    // rename precedent - NO size change): uploaded from the routing rule above
    // (the shared base_tex_uv1 state ANDed with the uv1 presence latch). The
    // skin stages branch on the HOST-side selection (the pipeline matrix), not
    // on this field - the upload keeps the uniform HONEST (a witness can read
    // the effective route back) and future in-shader gating has one source of
    // truth. DEFAULT state (no base_tex_uv1, no uv1) uploads 0.0 - byte-
    // identical to the pre-part-24 pad write.
    vub[25] = (float)base_uv1_eff;
    vub[26] = 0.0f;
    vub[27] = 0.0f;
    {
        float lvp[16];
        nh3d_shadow_viewproj_at(0, lvp);
        for (int i = 0; i < 16; i++) vub[28 + i] = lvp[i];
    }
    wgpuQueueWriteBuffer(h->queue, g_3d_skin_vpub, 0, vub, sizeof(vub));
    // PART 10: upload the CURRENT material state into the SHARED MatU buffer
    // (the mesh lane's unconditional per-draw upload pattern verbatim -
    // nh3d_draw_mesh_slot's mu[16] write; the skinning lane consumes er/eg/eb
    // + unlit at binding 4 and IGNORES the remaining fields). The upload keeps
    // the setter family COMPOSING across both lanes regardless of draw order
    // (a setter followed by a skin-render with no intervening mesh draw still
    // lands the fresh state - the buffer is never stale at a skin draw). The
    // cam* triplet is ZEROED (the skin lane consumes no camera-dependent
    // field; the mesh lane's mcam extraction does not run here). g_3d_matub is
    // guaranteed non-NULL (nh3d_ensure created it on its critical path;
    // nh3d_skinr_ensure's top checks fail closed without it). The DEFAULT
    // module state (white albedo / zero emission / unlit off) makes this
    // upload byte-inert for consumers that never call the material setters.
    // Arc C part 11: mu[6] carries the CURRENT occ_strength (the skinning
    // stage IGNORES the field - no OCC consumption on this lane - but the
    // buffer stays consistent with the mesh lane's upload so a future skinning
    // OCC arc reads one source of truth; the R135 alpha-field precedent).
    float mu[16];
    mu[0] = g_3d_mat_alb[0]; mu[1] = g_3d_mat_alb[1]; mu[2] = g_3d_mat_alb[2]; mu[3] = g_3d_mat_alpha;
    // Arc C part 12: mu[7] carries the NRM scale for buffer consistency with
    // the mesh lane's upload (the skinning stage ignores pad2 - no NRM on this
    // lane; the R135 alpha-field precedent).
    mu[4] = g_3d_mat_m;      mu[5] = g_3d_mat_r;      mu[6] = g_3d_mat_occ_strength; mu[7] = g_3d_mat_nrm_scale;
    mu[8] = 0.0f;            mu[9] = 0.0f;            mu[10] = 0.0f;            mu[11] = 0.0f;
    mu[12] = g_3d_mat_em[0]; mu[13] = g_3d_mat_em[1]; mu[14] = g_3d_mat_em[2];   mu[15] = (float)g_3d_mat_unlit;
    wgpuQueueWriteBuffer(h->queue, g_3d_matub, 0, mu, 64u);
    // PART 8: upload the CURRENT slot-0 comparison bias into the SHARED BiasU
    // buffer (the mesh lane's per-draw upload pattern verbatim - nh3d_draw_
    // mesh_slot's bu[2] write). The skinning lane READS the standing knob and
    // carries NO knob of its own (the bias-knob policy: the bias is a property
    // of how the shared shadow map is CONSUMED, so a separate skinning bias
    // would fork the convention into two sources of truth for the same
    // comparison). g_3d_biasub is guaranteed non-NULL here (nh3d_ensure created
    // it on its critical path; nh3d_skinr_ensure's top checks fail closed
    // without it). The default module state IS 0.002 - byte-neutral for
    // consumers that never call nh3d_shadow_set_bias.
    float bu[2];
    bu[0] = g_3d_shl_bias[0];
    bu[1] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_biasub, 0, bu, 8u);
    if (clear_first) {
        // Clear the LIGHT target to black opaque (the R127-R129 view-render
        // precedent verbatim): fs_comp composites light onto scene, so a
        // 3D-only flow must start from a BLACK light target (stale content
        // would tint the view) and pair it with gi_amb=1 for a pure
        // passthrough - the exact-byte oracle precondition.
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(h->device, &ced0);
        if (enc0 == NULL) return 1;
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = h->light_view;
        cad0.loadOp = WGPULoadOp_Clear;
        cad0.storeOp = WGPUStoreOp_Store;
        cad0.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd0 = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd0.colorAttachmentCount = 1;
        rpd0.colorAttachments = &cad0;
        WGPURenderPassEncoder rp0 = wgpuCommandEncoderBeginRenderPass(enc0, &rpd0);
        wgpuRenderPassEncoderEnd(rp0);
        WGPUCommandBufferDescriptor cbd0 = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd0 = wgpuCommandEncoderFinish(enc0, &cbd0);
        if (cmd0 == NULL) { wgpuCommandEncoderRelease(enc0); return 1; }
        wgpuQueueSubmit(h->queue, 1, &cmd0);
    }
    // Encode (the probe-verified pass shape, PART 7 EXTENDED): the scene
    // target attachment (clear/load per clear_first, the standing clear value)
    // PLUS the standing depth-stencil attachment (the module's Depth32Float
    // depth texture; load/clear follows clear_first, clear value 1.0 - the
    // nh3d_draw_mesh_slot convention verbatim); the skinned strip draws
    // through the compute-written vertex buffer + the dedicated index buffer.
    int genE = nh3d_error_gen();
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = h->scene_view;
    cad.loadOp = lop;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = g_3d_dview;
    dsa.depthLoadOp = lop;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    if (rp == NULL) { wgpuCommandEncoderRelease(enc); return 1; }
    // PART 10: the selected pipeline (opaque binary by default; the transparent
    // variant when color.a < 1.0 - the selection above).
    wgpuRenderPassEncoderSetPipeline(rp, pipe);
    // Arc C deepening part 28: the cascade routing binds the DEDICATED cascade
    // bind group (g_3d_skinr_bg_casc - the 9-entry layout); the binary routing
    // binds the STANDING group BYTE-IDENTICALLY (the selection mirrors the
    // pipeline selection exactly - casc_eff was computed by the SAME routing
    // above).
    wgpuRenderPassEncoderSetBindGroup(rp, 0, casc_eff ? g_3d_skinr_bg_casc : g_3d_skinr_bg, 0, NULL);
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_skin_vout, 0, (size_t)g_3d_skin_nv * 32u);
    // Arc C part 24: the SECOND vertex buffer (the stride-8 vout1 passthrough
    // output) rides ONLY the uv1 variants - the binary pipelines declare ONE
    // buffer layout (bufferCount=1), so setting slot 1 under them would be a
    // validation error; the conditional bind mirrors the pipeline selection
    // exactly (use_uv1buf was set by the SAME selection above).
    if (use_uv1buf) {
        wgpuRenderPassEncoderSetVertexBuffer(rp, 1, g_3d_skin_vout1, 0, (size_t)g_3d_skin_nv * 8u);
    }
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_skin_ib, WGPUIndexFormat_Uint16, 0, (size_t)g_3d_skin_ni * sizeof(uint16_t));
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)g_3d_skin_ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the R127 discipline: a dirty Finish releases the
    // handle and NEVER submits it - the part-5 matrix shows the missing-
    // VERTEX/INDEX-usage classes fire HERE with a NON-NULL cmd).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 1;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

/// PART 10 (Arc C deepening part 10): the SKINNING-lane TEXTURE gate setter
/// (module state; DEFAULT OFF = byte-inert). Sibling entry (additive-only
/// discipline - the R112 emission / R134 unlit / R135 alpha setter precedents:
/// a NEW symbol rather than growing an existing signature; no call site or ABI
/// changes). CONSUMPTION: ON makes fs_skin multiply the render call's albedo
/// factor by the SHARED atlas texel at the skinned vertex's uv (the mesh
/// lane's R134 material composition's texture term); OFF (the DEFAULT) keeps
/// the flat-factor path byte-identical to the pre-part-10 stage (the
/// neutrality mechanism - kSkinRenderWgsl's TEXTURE GATING record: the skinning
/// lane never sampled a texture before this arc, so an always-on multiply
/// would NOT be neutral for existing consumers whose witness uv's land on
/// non-white atlas tiles). The emission/unlit terms are NOT gated here - they
/// ride the engine's SHARED MatU module state whose DEFAULT state is inert
/// (nh3d_set_material_emission / nh3d_set_material_unlit span both lanes).
/// FAIL-CLOSED REFUSALS (documented rc form): NULL host/device/queue, or
/// `enabled` outside {0, 1} (the nh3d_set_material_pbr convention) -> rc 1
/// with NO state mutation and NO GPU work. NO invalidation clear (consumption,
/// not contents - the R103/R104 rationale). Returns 0 on success, 1 on
/// refusal. Single-threaded-main assumption matches the lane. See
/// render3d_common.h's PART-10 section for the full sign-off contract.
int nh3d_set_skin_texture(const Nh3dHost *h, int enabled) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (enabled != 0 && enabled != 1) return 1;
    g_3d_skin_tex = enabled;
    return 0;
}

/// Arc C deepening part 25 (skinned-as-caster): the slot-0 wrapper over
/// nh3d_shadow_render_skin_at (the R108 wrapper pattern verbatim). See the
/// header's part-25 section for the FULL contract record (the P0 investigation
/// verdicts: the static caster's vertex source + depth-only stage; the skin
/// compute lane's output compatibility - vout IS the skinned-shadow vertex
/// buffer, format-identical to the shadow pipeline's vertex fetch; the
/// zero-ripple buffer-layout finding; the cross-submit ordering contract).
int nh3d_shadow_render_skin(const Nh3dHost *h, int clear_first) {
    return nh3d_shadow_render_skin_at(h, clear_first, 0);
}

/// Arc C deepening part 25 (skinned-as-caster): render the skinning COMPUTE
/// lane's output into ONE slot's shadow target from THAT slot's light POV as a
/// depth caster - the Godot skinned-mesh-shadow-casting parity item. Shape:
/// the static caster's depth-only pass (nh3d_shadow_render_at's per-mesh form,
/// MINUS the CPU sub-range copies) over the SHARED fragment-less pipeline
/// g_3d_shpipe, with the VERTEX SOURCE swapped from the uploaded g_3d_vbuf to
/// the compute-written g_3d_skin_vout (Storage|VERTEX|COPY_SRC; stride-8 f32 -
/// skinned pos3 @offset 0 - the shadow pipeline's Float32x3 @0 / stride-32
/// vertex fetch consumes it DIRECTLY) and the INDEX SOURCE swapped to the
/// lane's dedicated g_3d_skin_ib (Index|CopyDst). NO new buffer/shader/pipeline/
/// bind-group layout: the shadow pass's bind group is the slot's standing 64B
/// lvp uniform (g_3d_sh_rlay's single entry), and vertex/index buffers ride
/// SetVertexBuffer/SetIndexBuffer, NOT the bind group - the buffer-layout
/// ripple is ZERO (the P0 finding). ORDERING: vout holds the LAST POSE'S
/// output; the PRE-POSE refusal below enforces the precondition and the
/// cross-submit dependency rides the queue ordering + wgpu v29's submit-time
/// barrier insertion (the part-6 BARRIER-SEMANTICS VERDICT; the ENGINE-PATH
/// probe's compute->render-across-submits EXACT finding - the same consumption
/// pattern nh3d_compute_skin_render relies on). The encode window carries the
/// R127 gate (a dirty Finish releases the handle and NEVER submits - the
/// missing-VERTEX/INDEX-usage class cannot fire here by construction: vout/ib
/// carry the load-bearing usage flags since part 5, PROVEN by the render
/// lane's every witness). Fail-closed BEFORE any GPU work: NULL
/// host/device/queue, clear_first outside {0,1}, slot out of range, lane NOT
/// LIVE (pre-setup U2), PRE-POSE U2. Returns 0 on success, 1 on refusal/
/// failure. Single-threaded-main assumption matches the module.
int nh3d_shadow_render_skin_at(const Nh3dHost *h, int clear_first, int slot) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (clear_first != 0 && clear_first != 1) return 1;
    // Slot validation BEFORE any GPU work (fail closed; the R108 form).
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    if (g_3d_skin_vin == NULL) return 1;   // lane not live (U2 precedent)
    if (g_3d_skin_nj == 0) return 1;       // pre-pose (U2 precedent)
    if (!nh3d_ensure(h)) return 1;         // standard draw-prerequisite class
    if (slot == 0) {
        if (!nh3d_shadow_ensure(h)) return 1;
    } else {
        if (!nh3d_shadow_ensure_slot1(h)) return 1;
    }
    // Light view-proj from the NAMED slot's state (callers never supply it;
    // the SAME builder the static caster uploads - one source of truth).
    float vp[16];
    nh3d_shadow_viewproj_at(slot, vp);
    WGPUBuffer sub = (slot == 0) ? g_3d_shub : g_3d_shub1;
    WGPUBindGroup sbg = (slot == 0) ? g_3d_shbg : g_3d_shbg1;
    WGPUTextureView sview = (slot == 0) ? g_3d_shview : g_3d_shview1;
    wgpuQueueWriteBuffer(h->queue, sub, 0, vp, 64u);
    // Encode: ONE depth-only pass (the static caster's verified shape -
    // colorAttachmentCount 0, Depth32Float attachment, clear/load per
    // clear_first, clear value 1.0).
    int genE = nh3d_error_gen();
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
    if (enc == NULL) return 1;
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = sview;
    dsa.depthLoadOp = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 0;      // depth-only pass (verified on real Metal)
    rpd.colorAttachments = NULL;
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    if (rp == NULL) { wgpuCommandEncoderRelease(enc); return 1; }
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_shpipe);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, sbg, 0, NULL);
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_skin_ib, WGPUIndexFormat_Uint16, 0, (size_t)g_3d_skin_ni * sizeof(uint16_t));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_skin_vout, 0, (size_t)g_3d_skin_nv * 32u);
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)g_3d_skin_ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    // ENCODE-WINDOW GATE (the R127 discipline: a dirty Finish releases the
    // handle and NEVER submits it - the part-5 matrix shows the capturable
    // classes fire HERE with a NON-NULL cmd).
    if (cmd == NULL || nh3d_error_gen() != genE) {
        if (cmd != NULL) wgpuCommandBufferRelease(cmd);
        return 1;
    }
    wgpuQueueSubmit(h->queue, 1, &cmd);
    return 0;
}

/// Arc C deepening part 26 (skinned CASCADE caster): the slot-0 wrapper over
/// nh3d_shadow_cascade_render_skin_at (the R108 wrapper pattern verbatim). See
/// the header's part-26 section for the FULL contract record (the P0 verdicts:
/// the static cascade caster's per-range loop over g_3d_shubc/g_3d_shviewc +
/// the band view-proj; the skin vout's compatibility - the SAME stride-8 f32
/// layout the shadow pipeline fetches, so the cascade path's vertex source
/// swaps exactly as the single-map path did in part 25; the ZERO buffer-layout
/// ripple - the per-range uniform/bind-group/view resources all exist since
/// round 109 and vertex/index buffers ride SetVertexBuffer/SetIndexBuffer).
int nh3d_shadow_cascade_render_skin(const Nh3dHost *h, int clear_first) {
    return nh3d_shadow_cascade_render_skin_at(h, clear_first, 0);
}

/// Arc C deepening part 26 (skinned CASCADE caster): render the skinning
/// COMPUTE lane's output into ONE slot's TWO cascade range targets from THAT
/// slot's light POV as a depth caster - the cascade counterpart of the part-25
/// skinned-as-caster. Shape: the part-25 skinned caster's depth-only pass (the
/// VERTEX SOURCE g_3d_skin_vout - Storage|VERTEX|COPY_SRC; stride-8 f32,
/// skinned pos3 @offset 0, the shadow pipeline's Float32x3 @0 / stride-32
/// fetch consumes it DIRECTLY - plus the INDEX SOURCE g_3d_skin_ib) wrapped in
/// the STATIC cascade caster's per-range loop (nh3d_shadow_cascade_render_at's
/// structure): per range r, the band view-proj over the band-extended z-range
/// lands in the range's DEDICATED 64B uniform g_3d_shubc[slot][r]; the range's
/// render bind group g_3d_shbgc[slot][r] binds it on the SHARED fragment-less
/// pipeline layout; the range's view g_3d_shviewc[slot][r] (Depth32Float - the
/// SAME format as the pipeline's depth-stencil state) is the pass's depth
/// attachment. NO new buffer/shader/pipeline/bind-group layout (the part-25
/// zero-ripple finding carries over verbatim). ORDERING: vout holds the LAST
/// POSE'S output; the PRE-POSE refusal below enforces the precondition and the
/// cross-submit dependency rides the queue ordering + wgpu v29's submit-time
/// barrier insertion (the part-25 contract - ONE pose feeds BOTH ranges; the
/// view-proj is PER-RANGE, the vertex source is pose-stable). Each range is a
/// separate depth-only submit through the SHARED pipeline with the range's
/// DEDICATED uniform + bind group; `clear_first` clears EACH range's target
/// independently (the static cascade caster's per-range clear policy extended
/// to the single-mesh form). The encode window carries the R127 gate (a dirty
/// Finish releases the handle and NEVER submits - the missing-VERTEX/INDEX-
/// usage class cannot fire here by construction: vout/ib carry the load-
/// bearing usage flags since part 5, PROVEN by the part-25 render lane's every
/// witness). Fail-closed BEFORE any GPU work: NULL host/device/queue,
/// clear_first outside {0,1}, slot out of range, lane NOT LIVE (pre-setup U2),
/// PRE-POSE U2. Returns 0 when the skinned mesh rendered into ALL ranges, 1 on
/// first failure or unready host. Single-threaded-main assumption matches the
/// module.
int nh3d_shadow_cascade_render_skin_at(const Nh3dHost *h, int clear_first, int slot) {
    if (h == NULL || h->device == NULL || h->queue == NULL) return 1;
    if (clear_first != 0 && clear_first != 1) return 1;
    // Slot validation BEFORE any GPU work (fail closed; the R108 form).
    if (slot < 0 || slot >= NH3D_MAX_SHADOW_LIGHTS) return 1;
    if (g_3d_skin_vin == NULL) return 1;   // lane not live (U2 precedent)
    if (g_3d_skin_nj == 0) return 1;       // pre-pose (U2 precedent)
    if (!nh3d_ensure(h)) return 1;         // standard draw-prerequisite class
    if (slot == 0) {
        if (!nh3d_shadow_ensure(h)) return 1;
    } else {
        if (!nh3d_shadow_ensure_slot1(h)) return 1;
    }
    if (!nh3d_shadow_ensure_cascade(h, slot)) return 1;
    // The split derives from the slot's CURRENT state at call time (one source
    // of truth - the static cascade caster's contract verbatim; a later volume
    // set retunes it automatically).
    float mid, band;
    nh3d_cascade_split(g_3d_shl_near[slot], g_3d_shl_far[slot],
                       g_3d_shl_casc_blend[slot], &mid, &band);
    // Range 0: [near, mid + band]; range 1: [mid - band, far] (the OVERLAP
    // extension - both maps cover the whole blend band; the static caster's
    // range geometry verbatim).
    float rzn[NH3D_CASCADE_RANGES], rzf[NH3D_CASCADE_RANGES];
    rzn[0] = g_3d_shl_near[slot];
    rzf[0] = mid + band;
    rzn[1] = mid - band;
    rzf[1] = g_3d_shl_far[slot];
    for (int r = 0; r < NH3D_CASCADE_RANGES; r++) {
        float vp[16];
        nh3d_shadow_band_viewproj_at(slot, rzn[r], rzf[r], vp);
        // Written once per range; identical for the single skinned mesh. The
        // DEDICATED per-range uniform (the R103 cross-lane-reuse lesson - the
        // static caster's shape verbatim).
        wgpuQueueWriteBuffer(h->queue, g_3d_shubc[slot][r], 0, vp, 64u);
        // Encode: ONE depth-only pass per range (the part-25 skinned caster's
        // verified shape - colorAttachmentCount 0, Depth32Float attachment,
        // clear/load per clear_first, clear value 1.0) with the vout vertex
        // source + the lane's index buffer over the SHARED pipeline.
        int genE = nh3d_error_gen();
        WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(h->device, &ced);
        if (enc == NULL) return 1;
        WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
        dsa.view = g_3d_shviewc[slot][r];
        dsa.depthLoadOp = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
        dsa.depthStoreOp = WGPUStoreOp_Store;
        dsa.depthClearValue = 1.0f;
        WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd.colorAttachmentCount = 0;      // depth-only pass (verified on real Metal)
        rpd.colorAttachments = NULL;
        rpd.depthStencilAttachment = &dsa;
        WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
        if (rp == NULL) { wgpuCommandEncoderRelease(enc); return 1; }
        wgpuRenderPassEncoderSetPipeline(rp, g_3d_shpipe);
        wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_shbgc[slot][r], 0, NULL);
        wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_skin_ib, WGPUIndexFormat_Uint16, 0, (size_t)g_3d_skin_ni * sizeof(uint16_t));
        wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_skin_vout, 0, (size_t)g_3d_skin_nv * 32u);
        wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)g_3d_skin_ni, 1, 0, 0, 0);
        wgpuRenderPassEncoderEnd(rp);
        WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
        // ENCODE-WINDOW GATE (the R127 discipline: a dirty Finish releases the
        // handle and NEVER submits it - the part-25 matrix shows the capturable
        // classes fire HERE with a NON-NULL cmd).
        if (cmd == NULL || nh3d_error_gen() != genE) {
            if (cmd != NULL) wgpuCommandBufferRelease(cmd);
            return 1;
        }
        wgpuQueueSubmit(h->queue, 1, &cmd);
    }
    return 0;
}
