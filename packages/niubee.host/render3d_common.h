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

#endif /* NIUBEE_RENDER3D_COMMON_H */
