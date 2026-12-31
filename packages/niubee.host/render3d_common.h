#ifndef NIUBEE_RENDER3D_COMMON_H
#define NIUBEE_RENDER3D_COMMON_H

#include <webgpu/webgpu.h>

// Host-independent 3D mesh pipeline (perspective projection + depth buffer +
// Lambert lighting) shared by all native hosts. The module owns its depth
// texture, vertex/index/uniform buffers, bind group and render pipeline;
// the host supplies the device/queue plus the views it renders into and
// samples from. One renderer per process => module-internal static state.
typedef struct Nh3dHost {
    WGPUDevice device;
    WGPUQueue queue;
    WGPUTextureView scene_view;  // color target meshes draw into
    WGPUTextureView light_view;  // cleared black when clear_first starts a frame
    WGPUTextureView atlas_view;  // albedo texture sampled by the fragment stage
    WGPUSampler sampler;
    uint32_t width;              // scene target size (depth texture resolution)
    uint32_t height;
} Nh3dHost;

/// Draw one indexed mesh. `clear_first` = 1 clears color+depth (start of a
/// frame's 3D pass) and resets the light target to black; 0 preserves them so
/// multiple meshes compose. view_proj: column-major 16 floats; light:
/// normalized 3-float direction; ambient: Lambert floor. Returns 0 on success.
int nh3d_draw_mesh(const Nh3dHost *h, const float *verts, uint64_t nv,
                   const uint16_t *idx, uint64_t ni, const float *view_proj,
                   const float *light, float ambient, int clear_first);

// ---- U2 route B signed-off depth API (round 96) ---------------------------
// Additive surface exposing the host lane's depth-stencil path to Blood
// callers through the per-host wrappers (nh3d_depth_probe /
// nh3d_draw_mesh_list_3d in host.m / host_linux.c / host_win.c). The
// gpu-package contract lane stays status quo by design (see
// runtime/gpu_contract_tests.blood header); this is the maintained depth
// path for future GPU-lane features (shadow maps, post-FX depth input, PBR
// depth). Every symbol below is prefixed nh3d_ and sign-off purpose is
// documented per symbol. ADDITIVE ONLY: existing symbols/signatures are
// untouched; no existing code path changes behavior.

/// Maximum meshes per nh3d_draw_mesh_list batch (documented limit; mirrors
/// the HD_MAX_LIST_MESHES constant in host_depth.blood).
#define NH3D_MAX_LIST_MESHES 8

/// U2 route B (round 96) signed-off depth capability probe. Ensures the
/// shared 3D core is live (first call creates the depth texture, buffers,
/// bind group and depth-stencil pipeline - an init side effect) and returns
/// a capability bitmask:
///   bit0 (1) = depth-stencil attachment active: depth-tested draws work;
///   bit1 (2) = depth texture sampleable (round 98 U2 sign-off: the texture
///              is created with TextureBinding usage alongside
///              RenderAttachment, so shaders can sample it - shadow maps /
///              post-FX depth input / PBR depth can consume it; the sampling
///              pipeline itself is created lazily by nh3d_depth_sample and
///              fails closed THERE if a device rejects it);
///   bit2 (4) = depth copy-readback live (round 99 U2 sign-off: the texture
///              carries CopySrc usage alongside RenderAttachment|TextureBinding,
///              so nh3d_depth_readback can copy it into a staging buffer and
///              hand the caller exact f32 depths - no 8-bit quantization; the
///              staging buffer is created lazily by nh3d_depth_readback and
///              fails closed THERE if a device rejects it).
/// PRECONDITION: call AFTER host init and atlas upload - the depth-tested
/// pipeline binds the atlas texture, so before an atlas exists this returns
/// 0 (fail closed) exactly like a draw would refuse.
/// Returns 0 when the host/device is not ready or core init failed - callers
/// MUST fail closed on 0 (e.g. hosts without the offscreen/GPU family, or
/// pre-atlas state).
int nh3d_depth_caps(const Nh3dHost *h);

/// U2 route B (round 96) signed-off batched depth-tested draw: renders up to
/// NH3D_MAX_LIST_MESHES meshes given as sub-ranges of concatenated vertex /
/// index streams (vert_off/vert_n in vertices, idx_off/idx_n in indices),
/// through the SAME depth-stencil path as nh3d_draw_mesh - one queue-ordered
/// submit per mesh, so a later mesh's buffer write never races an earlier
/// mesh's draw. `clear_first` applies to the FIRST mesh only (subsequent
/// meshes preserve color+depth, composing in depth order). Every descriptor
/// is validated BEFORE any draw (fail closed: a bad range leaves the frame
/// untouched); per-mesh counts stay within MESH3D_MAX_VERTS/MAX_IDX.
/// INDEX CONTRACT (read before calling): each mesh's sub-range is copied to
/// the core vertex/index buffer at offset 0, so the indices inside a mesh's
/// idx sub-range MUST be 0-BASED RELATIVE to that sub-range (exactly what
/// the per-mesh builders in runtime/mesh3d.blood produce - every mesh's
/// indices start at 0). Absolute stream-wide indices would reference the
/// wrong buffer slots. vert_n/idx_n must be the EXACT per-mesh counts.
/// Returns 0 when all meshes drew, 1 on the first failure (remaining meshes
/// are skipped).
int nh3d_draw_mesh_list(const Nh3dHost *h, const float *verts, uint64_t nv,
                        const uint16_t *idx, uint64_t ni,
                        const uint64_t *vert_off, const uint64_t *vert_n,
                        const uint64_t *idx_off, const uint64_t *idx_n,
                        uint64_t nmesh, const float *view_proj,
                        const float *light, float ambient, int clear_first);

/// U2 sampleable-depth sign-off (round 98): renders the shared depth texture
/// through a minimal depth-sampling pass into the host's scene target as
/// grayscale normalized depth (after the existing composite passthrough the
/// readback bytes are R=G=B=round(depth*255)). The pass SAMPLES the depth
/// texture only - its content is untouched (read-only channel for future
/// shadow-map / post-FX consumers), and it overwrites scene COLOR, so call it
/// AFTER the depth-tested draws whose depth you want to read. PRECONDITIONS
/// for a pure passthrough through fs_comp: gi_amb=1 plus a black light target
/// (any clear_first=1 draw establishes that); fetch the result via the
/// host's nh_composite + nh_copy_pixels readback path. REQUIRES caps bit1
/// (HD_CAP_DEPTH_SAMPLED). The sampling pipeline/sampler/vertex buffer are
/// created lazily on the first call - the existing init path (nh3d_ensure)
/// gains no new failure modes. Returns 0 on success, 1 on failure or unready
/// host (fail closed).
int nh3d_depth_sample(const Nh3dHost *h);

/// U2 depth-readback sign-off (round 99): copies the shared depth texture
/// (created with CopySrc usage since round 99 - cap bit2) into a lazily
/// created MAP_READ staging buffer and hands the caller EXACT f32 depth
/// values (WebGPU NDC-z, [0,1]; cleared background reads exactly 1.0) - no
/// 8-bit BGRA quantization, unlike the nh3d_depth_sample grayscale path.
/// COPY GEOMETRY (documented): ALWAYS the FULL texture (mip 0, origin 0,
/// depth aspect, full extent) copied row-major into the staging buffer with
/// bytesPerRow rounded up to the WebGPU COPY_BYTES_PER_ROW_ALIGNMENT (256)
/// requirement; `max_samples` only LIMITS how many row-major samples are
/// exposed to the caller (a truncation guard, never a sub-rect copy). The
/// caller's array must hold at least `max_samples` floats.
/// WAITING: submit + wgpuDevicePoll(wait=true) fence the copy before mapping
/// (no instance handle is available here, so the queue-work-done callback
/// path cannot be pumped; DevicePoll blocks the device's queues directly).
/// ERROR HANDLING (documented assumptions, probed on macOS arm64 /
/// wgpu-native v29 during the round): the copy geometry is derived 1:1 from
/// the depth texture's own dimensions at lazy-ensure time, so a validation
/// failure would require device loss or a backend bug; such errors surface
/// through wgpu-native's uncaptured error handler (default: log to stderr -
/// the WGSL-parse-abort trap does not apply here because this entry adds NO
/// shaders). NOTE: TWO abort-trap classes were found and probed during the
/// round: (1) wgpuBufferGetMappedRange on an UNMAPPED buffer panics and
/// aborts ("Buffer is not mapped"); (2) a command touching a STILL-MAPPED
/// buffer panics and aborts at submit ("Buffer ... is still mapped"). This
/// entry follows the host.m nh_draw_offscreen ordering - submit the copy
/// FIRST, then mapAsync(Read), then one blocking DevicePoll(wait=true) that
/// resolves both the copy and the map - so neither trap is reachable. A NULL
/// mapped range is still caught and returned as failure rc.
/// RETURN FORM (this file's mixed convention, documented): POSITIVE = number
/// of samples written (min(max_samples, width*height)); 0 = failure or
/// refusal (NULL/unready host, out == NULL, max_samples == 0, or a copy/map
/// failure) - callers MUST treat 0 as closed (fail closed; 0 samples never
/// means success because max_samples == 0 is refused). Total-sample counts
/// above INT32_MAX are refused (the i32 return form cannot represent them).
/// REQUIRES caps bit2 (HD_CAP_DEPTH_READBACK). Single-threaded-main
/// assumption matches the rest of the module.
int nh3d_depth_readback(const Nh3dHost *h, float *out, uint64_t max_samples);

#endif /* NIUBEE_RENDER3D_COMMON_H */
