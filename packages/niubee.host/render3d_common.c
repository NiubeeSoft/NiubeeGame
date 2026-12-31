#include "render3d_common.h"
#include <string.h>

// Local string-view helper (same shape as the hosts' internal sv()).
static WGPUStringView sv3(const char *s) {
    WGPUStringView v;
    v.data = s;
    v.length = strlen(s);
    return v;
}

// ---- Shared 3D mesh core: perspective + depth buffer + Lambert ----
// Host-independent wgpu C API shared by every native host (mac .m, win .c);
// see render3d_common.h for the interface. Draws indexed meshes into the
// host-provided scene target so each host's composite/present flow shows 3D
// scenes unchanged. The color-target format is BGRA8Unorm on all current
// hosts (their nh_gi_ensure creates the scene/light targets that way).
static const char kMesh3dWgsl[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f, @location(1) uv: vec2f };\n"
    "struct VP { m: mat4x4f, light: vec3f, ambient: f32 };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@vertex fn vs_mesh(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    o.uv = i.uv;\n"
    "    return o;\n"
    "}\n"
    "@fragment fn fs_mesh(i: VsOut) -> @location(0) vec4f {\n"
    "    let albedo = textureSample(tex, samp, i.uv);\n"
    "    let n = normalize(i.nrm);\n"
    "    let lam = max(dot(n, vp.light), 0.0);\n"
    "    let c = albedo.rgb * (vp.ambient + (1.0 - vp.ambient) * lam);\n"
    "    return vec4f(c, 1.0);\n"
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

static int nh3d_ensure(const Nh3dHost *h) {
    if (g_3d_ready) return 1;
    if (h->scene_view == NULL || h->atlas_view == NULL || h->sampler == NULL) return 0;
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    td.size = (WGPUExtent3D){ .width = (uint32_t)h->width, .height = (uint32_t)h->height, .depthOrArrayLayers = 1 };
    td.format = WGPUTextureFormat_Depth32Float;
    td.usage = WGPUTextureUsage_RenderAttachment;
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
    bd.size = 96;
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_ubuf = wgpuDeviceCreateBuffer(h->device, &bd);
    if (g_3d_vbuf == NULL || g_3d_ibuf == NULL || g_3d_ubuf == NULL) return 0;
    WGPUBindGroupLayoutEntry be[3];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 3;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(h->device, &bld);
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
    WGPUBindGroupEntry ge[3];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 96 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = h->atlas_view };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = h->sampler };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 3;
    g_3d_bg = wgpuDeviceCreateBindGroup(h->device, &bgd);
    if (g_3d_bg == NULL) return 0;
    g_3d_ready = 1;
    return 1;
}

/// Draw one indexed mesh with perspective + depth + Lambert into the scene
/// target. `clear_first` = 1 clears color+depth (start of a frame's 3D pass);
/// 0 preserves them so multiple meshes compose in one frame. view_proj is a
/// column-major 16-float matrix; light a normalized 3-float direction;
/// ambient the Lambert floor. Returns 0 on success.
int nh3d_draw_mesh(const Nh3dHost *h, const float *verts, uint64_t nv,
                   const uint16_t *idx, uint64_t ni, const float *view_proj,
                   const float *light, float ambient, int clear_first) {
    if (verts == NULL || idx == NULL || view_proj == NULL || light == NULL) return 1;
    if (nv == 0 || ni == 0 || nv > MESH3D_MAX_VERTS || ni > MESH3D_MAX_IDX) return 1;
    if (!nh3d_ensure(h)) return 1;
    wgpuQueueWriteBuffer(h->queue, g_3d_vbuf, 0, verts, (size_t)(nv * 32));
    wgpuQueueWriteBuffer(h->queue, g_3d_ibuf, 0, idx, (size_t)(ni * 2));
    float ub[24];
    memcpy(ub, view_proj, 64u);
    ub[16] = light[0]; ub[17] = light[1]; ub[18] = light[2]; ub[19] = 0.0f;
    // WGSL packs vec3f at 12 bytes (component alignment), so light sits at
    // bytes 64..75 and ambient belongs at byte 76 = ub[19]. Writing it at
    // ub[20] (byte 80) made the shader read our zero padding => ambient 0.
    ub[19] = ambient; ub[20] = 0.0f; ub[21] = 0.0f; ub[22] = 0.0f; ub[23] = 0.0f;
    wgpuQueueWriteBuffer(h->queue, g_3d_ubuf, 0, ub, 96u);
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
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_3d_pipe);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_3d_bg, 0, NULL);
    wgpuRenderPassEncoderSetIndexBuffer(rp, g_3d_ibuf, WGPUIndexFormat_Uint16, 0, (size_t)(ni * 2));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_3d_vbuf, 0, (size_t)(nv * 32));
    wgpuRenderPassEncoderDrawIndexed(rp, (uint32_t)ni, 1, 0, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(h->queue, 1, &cmd);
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
    // nh3d_draw_mesh_list work on this device. bit1/bit2 stay 0 until a
    // future round makes the depth texture sampleable / copy-readable.
    if (g_3d_depth != NULL && g_3d_dview != NULL && g_3d_pipe != NULL) return 1;
    return 0;
}

int nh3d_draw_mesh_list(const Nh3dHost *h, const float *verts, uint64_t nv,
                        const uint16_t *idx, uint64_t ni,
                        const uint64_t *vert_off, const uint64_t *vert_n,
                        const uint64_t *idx_off, const uint64_t *idx_n,
                        uint64_t nmesh, const float *view_proj,
                        const float *light, float ambient, int clear_first) {
    if (h == NULL || verts == NULL || idx == NULL) return 1;
    if (vert_off == NULL || vert_n == NULL || idx_off == NULL || idx_n == NULL) return 1;
    if (view_proj == NULL || light == NULL) return 1;
    if (nmesh == 0 || nmesh > NH3D_MAX_LIST_MESHES) return 1;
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
        int rc = nh3d_draw_mesh(h, verts + vert_off[i] * 8, vert_n[i],
                                idx + idx_off[i], idx_n[i],
                                view_proj, light, ambient,
                                (i == 0) ? clear_first : 0);
        if (rc != 0) return 1;
        i = i + 1;
    }
    return 0;
}
