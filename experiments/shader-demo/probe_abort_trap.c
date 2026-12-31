// PHASE 0 PROBE (Arc C — user-editable shaders): wgpu-native v29 abort-trap
// feasibility probe on macOS arm64 / real Metal.
//
// QUESTION: can a user-supplied device error callback (ddesc.
// uncapturedErrorCallbackInfo, the ONLY error-callback slot in the vendored
// v29 headers - WGPUInstanceDescriptor carries NONE) CAPTURE shader-module /
// pipeline validation errors instead of them reaching an uncaptured panic
// handler (SIGABRT)? Which error classes are capturable, which still abort?
// Is the error-scope mechanism (PushErrorScope/PopErrorScope) an alternative?
//
// Each mode runs ONE error class in ITS OWN process (aborts are observable as
// exit status 134 = 128+SIGABRT; survivors print [probe] lines and exit 0).
// Modes:
//   cb-<class>   : device WITH uncaptured error callback installed
//   nocb-<class> : device WITHOUT callback (historical comparison)
//   scope-<class>: device with callback AND an error scope pushed around the op
// Classes:
//   invalid-wgsl   : wgpuDeviceCreateShaderModule with a syntax-error source
//   missing-entry  : valid module + CreateRenderPipeline referencing an entry
//                    point the module does not define
//   bad-stride     : CreateRenderPipeline whose vertex attribute layout cannot
//                    fit the declared arrayStride (offset 28 + 8B > stride 32)
//   bg-too-small   : CreateBindGroup whose buffer range is smaller than the
//                    layout entry's minBindingSize
//   unmapped-read  : wgpuBufferGetMappedRange on an UNMAPPED buffer (the R98
//                    known-abort class; control)
//   no-copydst     : wgpuQueueWriteBuffer targeting a buffer without COPY_DST
//                    usage (the R109 probe finding #4 class; control)
//   valid          : full sanity flow (module + pipeline + bind group + draw +
//                    readback) - proves the harness itself works
#include <webgpu/webgpu.h>
#include <webgpu/wgpu.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <stdbool.h>

static WGPUInstance g_instance = NULL;
static WGPUAdapter g_adapter = NULL;
static WGPUDevice g_device = NULL;
static int g_cb_count = 0;          // uncaptured-error callback invocations
static int g_with_callback = 0;     // 1 when the device was created with a callback
static WGPUErrorType g_scope_type = WGPUErrorType_NoError; // scope-pop capture
static int g_scope_done = 0;

// Uncaptured error callback: count + log ONLY (the header warns calls into the
// webgpu.h API from this callback are unsafe; fprintf is not a wgpu call).
static void on_error(WGPUDevice const *device, WGPUErrorType type,
                     WGPUStringView message, void *u1, void *u2) {
    (void)device; (void)u1; (void)u2;
    g_cb_count++;
    char buf[512];
    size_t n = message.length < sizeof(buf) - 1 ? message.length : sizeof(buf) - 1;
    if (message.data != NULL && n > 0) memcpy(buf, message.data, n);
    else buf[0] = 0;
    if (n == 0) buf[0] = 0;
    printf("[probe] CB fired type=%d msg=%s\n", (int)type, buf);
    fflush(stdout);
}

static void on_pop(WGPUPopErrorScopeStatus status, WGPUErrorType type,
                   WGPUStringView message, void *u1, void *u2) {
    (void)u1; (void)u2;
    g_scope_type = type;
    g_scope_done = 1;
    char buf[512];
    size_t n = message.length < sizeof(buf) - 1 ? message.length : sizeof(buf) - 1;
    if (message.data != NULL && n > 0) memcpy(buf, message.data, n);
    if (n == 0) buf[0] = 0;
    printf("[probe] POP status=%d type=%d msg=%s\n", (int)status, (int)type, buf);
    fflush(stdout);
}

static void on_adapter(WGPURequestAdapterStatus status, WGPUAdapter adapter,
                       WGPUStringView message, void *u1, void *u2) {
    (void)status; (void)message; (void)u1; (void)u2;
    g_adapter = adapter;
}

static void on_device(WGPURequestDeviceStatus status, WGPUDevice device,
                      WGPUStringView message, void *u1, void *u2) {
    (void)status; (void)message; (void)u1; (void)u2;
    g_device = device;
}

// No-op map callback (the house pattern: kept non-NULL because mapAsync
// expects a callback slot; the blocking DevicePoll is what fences the map).
static void on_map_noop(WGPUMapAsyncStatus status, WGPUStringView message,
                        void *u1, void *u2) {
    (void)status; (void)message; (void)u1; (void)u2;
}

static WGPUStringView sv(const char *s) {
    WGPUStringView v;
    v.data = s;
    v.length = strlen(s);
    return v;
}

// --- WGSL sources -----------------------------------------------------------
// Valid minimal fragment+vertex pair matching the engine's conventions
// (vs_mesh shape: stride 32, Float32x3@0/12 + Float32x2@24, locations 0/1/2).
static const char kWgslValid[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f };\n"
    "struct VP { m: mat4x4f };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@vertex fn vs_mesh(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    return o;\n"
    "}\n"
    "@fragment fn fs_user(i: VsOut) -> @location(0) vec4f {\n"
    "    return vec4f(i.nrm * 0.5 + 0.5, 1.0);\n"
    "}\n";

// Syntax error: missing semicolon + garbage token.
static const char kWgslInvalid[] =
    "@fragment fn fs_user(i: f32) -> @location(0) vec4f {\n"
    "    return vec4f(1.0, 0.0, 0.0, 1.0)\n"
    "!!!\n"
    "}\n";

// Valid module WITHOUT the fs_user entry (for the missing-entry class).
// WELL-FORMED (module creation must SUCCEED so the missing-entry error
// surfaces at PIPELINE creation - the intended class).
static const char kWgslNoEntry[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f };\n"
    "struct VP { m: mat4x4f };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@vertex fn vs_mesh(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    return o;\n"
    "}\n"
    "@fragment fn fs_other(i: VsOut) -> @location(0) vec4f {\n"
    "    return vec4f(i.nrm * 0.5 + 0.5, 1.0);\n"
    "}\n";

// Subset-binding variant: declares ONLY binding 0 (the VP uniform) out of a
// 6-entry layout - probes whether a shader may use a SUBSET of its pipeline
// layout's bindings (the friendly user-shader convention) or must declare the
// full table.
static const char kWgslSubset[] =
    "struct VsIn { @location(0) pos: vec3f, @location(1) nrm: vec3f, @location(2) uv: vec2f };\n"
    "struct VsOut { @builtin(position) clip: vec4f, @location(0) nrm: vec3f };\n"
    "struct VP { m: mat4x4f };\n"
    "@group(0) @binding(0) var<uniform> vp: VP;\n"
    "@vertex fn vs_mesh(i: VsIn) -> VsOut {\n"
    "    var o: VsOut;\n"
    "    o.clip = vp.m * vec4f(i.pos, 1.0);\n"
    "    o.nrm = i.nrm;\n"
    "    return o;\n"
    "}\n"
    "@fragment fn fs_user(i: VsOut) -> @location(0) vec4f {\n"
    "    return vec4f(i.nrm * 0.5 + 0.5, 1.0);\n"
    "}\n";

// --- Harness -----------------------------------------------------------------
static int init_device(int with_callback) {
    WGPUInstanceDescriptor idesc = WGPU_INSTANCE_DESCRIPTOR_INIT;
    g_instance = wgpuCreateInstance(&idesc);
    if (g_instance == NULL) { fprintf(stderr, "[probe] FAIL: no instance\n"); return 1; }
    WGPURequestAdapterCallbackInfo ai = WGPU_REQUEST_ADAPTER_CALLBACK_INFO_INIT;
    ai.mode = WGPUCallbackMode_AllowSpontaneous;
    ai.callback = on_adapter;
    wgpuInstanceRequestAdapter(g_instance, NULL, ai);
    for (int i = 0; i < 1000000 && g_adapter == NULL; i++) {
        wgpuInstanceProcessEvents(g_instance);
    }
    if (g_adapter == NULL) { fprintf(stderr, "[probe] FAIL: no adapter\n"); return 2; }
    WGPUDeviceDescriptor ddesc = WGPU_DEVICE_DESCRIPTOR_INIT;
    if (with_callback) {
        ddesc.uncapturedErrorCallbackInfo.callback = on_error;
        ddesc.uncapturedErrorCallbackInfo.userdata1 = NULL;
        ddesc.uncapturedErrorCallbackInfo.userdata2 = NULL;
        g_with_callback = 1;
    }
    WGPURequestDeviceCallbackInfo di = WGPU_REQUEST_DEVICE_CALLBACK_INFO_INIT;
    di.mode = WGPUCallbackMode_AllowSpontaneous;
    di.callback = on_device;
    wgpuAdapterRequestDevice(g_adapter, &ddesc, di);
    for (int i = 0; i < 1000000 && g_device == NULL; i++) {
        wgpuInstanceProcessEvents(g_instance);
    }
    if (g_device == NULL) { fprintf(stderr, "[probe] FAIL: no device\n"); return 3; }
    return 0;
}

// Build the standard 1-binding uniform pipeline layout (VP mat4x4f at binding
// 0, Vertex|Fragment visibility - the engine's main-pipeline shape).
// `min64` sets minBindingSize 64 on the buffer entry (the use-badbg class
// needs the pipeline's layout to MATCH the undersized bind group's layout so
// the ONLY anomaly is the undersized binding). Returns the pipeline layout or
// NULL; stores the bind group layout in *out_blay when non-NULL.
static WGPUPipelineLayout make_layout(int min64, WGPUBindGroupLayout *out_blay) {
    WGPUBindGroupLayoutEntry be = WGPU_BIND_GROUP_LAYOUT_ENTRY_INIT;
    be.binding = 0;
    be.visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment;
    be.buffer.type = WGPUBufferBindingType_Uniform;
    if (min64) be.buffer.minBindingSize = 64;
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = &be; bld.entryCount = 1;
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(g_device, &bld);
    if (blay == NULL) return NULL;
    if (out_blay != NULL) *out_blay = blay;
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    return wgpuDeviceCreatePipelineLayout(g_device, &pld);
}

static WGPUShaderModule make_module(const char *wgsl) {
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code.data = wgsl;
    wsl.code.length = strlen(wgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    return wgpuDeviceCreateShaderModule(g_device, &smd);
}

// Minimal real-Metal draw through the GIVEN pipeline (+ optional bind group;
// NULL bg binds nothing). Used by the use-bad* classes to observe what happens
// when a FAILED handle is consumed. 64x64 color+depth targets, one triangle.
static void run_draw_with(WGPURenderPipeline p, WGPUBindGroup bg) {
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    td.size = (WGPUExtent3D){ .width = 64, .height = 64, .depthOrArrayLayers = 1 };
    td.format = WGPUTextureFormat_BGRA8Unorm;
    td.usage = WGPUTextureUsage_RenderAttachment;
    WGPUTexture ctex = wgpuDeviceCreateTexture(g_device, &td);
    WGPUTextureView cview = wgpuTextureCreateView(ctex, NULL);
    WGPUTextureDescriptor dd = td;
    dd.format = WGPUTextureFormat_Depth32Float;
    dd.usage = WGPUTextureUsage_RenderAttachment;
    WGPUTexture dtex = wgpuDeviceCreateTexture(g_device, &dd);
    WGPUTextureView dview = wgpuTextureCreateView(dtex, NULL);
    float verts[24] = {
        -1.0f, -1.0f, 0.0f,   0.0f, 1.0f, 0.0f,   0.0f, 0.0f,
         1.0f, -1.0f, 0.0f,   1.0f, 0.0f, 0.0f,   1.0f, 0.0f,
         0.0f,  1.0f, 0.0f,   0.0f, 0.0f, 1.0f,   0.5f, 1.0f,
    };
    WGPUBufferDescriptor vbd = WGPU_BUFFER_DESCRIPTOR_INIT;
    vbd.size = sizeof(verts);
    vbd.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
    WGPUBuffer vbuf = wgpuDeviceCreateBuffer(g_device, &vbd);
    if (vbuf == NULL) { printf("[probe] FAIL: vbuf\n"); return; }
    wgpuQueueWriteBuffer(wgpuDeviceGetQueue(g_device), vbuf, 0, verts, sizeof(verts));
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(g_device, &ced);
    if (enc == NULL) { printf("[probe] FAIL: enc\n"); return; }
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = cview; cad.loadOp = WGPULoadOp_Clear; cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0, 0, 0, 1 };
    WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
    dsa.view = dview; dsa.depthLoadOp = WGPULoadOp_Clear; dsa.depthStoreOp = WGPUStoreOp_Store;
    dsa.depthClearValue = 1.0f;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1; rpd.colorAttachments = &cad;
    rpd.depthStencilAttachment = &dsa;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, p);
    if (bg != NULL) wgpuRenderPassEncoderSetBindGroup(rp, 0, bg, 0, NULL);
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, vbuf, 0, sizeof(verts));
    wgpuRenderPassEncoderDraw(rp, 3, 1, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(wgpuDeviceGetQueue(g_device), 1, &cmd);
    for (int i = 0; i < 1000000; i++) {
        if (wgpuDevicePoll(g_device, WGPU_FALSE, NULL)) break;
    }
    printf("[probe] draw submitted+polled\n");
    fflush(stdout);
}

// Render pipeline with the engine's vertex layout (stride 32) and the given
// entry points. `bad_stride` shifts the uv attribute offset so offset+size
// exceeds the stride (the bad-stride class); `frag_entry` names the fragment
// entry to reference.
static WGPURenderPipeline make_pipeline(WGPUShaderModule mod,
                                        const char *frag_entry, int bad_stride,
                                        int min64) {
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = bad_stride ? 28 : 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv("vs_mesh");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv(frag_entry);
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv("phase0-probe-pipeline");
    rpd.layout = make_layout(min64, NULL);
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
    return wgpuDeviceCreateRenderPipeline(g_device, &rpd);
}

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: probe <mode>\n"); return 64; }
    const char *mode = argv[1];
    int with_cb = strncmp(mode, "cb-", 3) == 0;
    int with_scope = strncmp(mode, "scope-", 6) == 0;
    const char *cls = with_cb ? mode + 3 : (with_scope ? mode + 6 : mode + 5); // nocb-
    if (init_device(with_cb) != 0) return 1;
    printf("[probe] mode=%s device_ready=1 with_callback=%d\n", mode, g_with_callback);
    fflush(stdout);

    // Optional error scope (scope- modes): push around the operation.
    if (with_scope) {
        // v29 filters are per-class (no ALL); Validation is the class that
        // covers naga parse + pipeline/bind-group validation errors.
        wgpuDevicePushErrorScope(g_device, WGPUErrorFilter_Validation);
        printf("[probe] scope pushed\n");
        fflush(stdout);
    }

    int rc = 0;
    if (strcmp(cls, "invalid-wgsl") == 0) {
        WGPUShaderModule m = make_module(kWgslInvalid);
        printf("[probe] create_shader_module(invalid) -> %s (ptr=%p)\n", m == NULL ? "NULL" : "non-NULL", (void *)m);
        if (m != NULL) wgpuShaderModuleRelease(m);
    } else if (strcmp(cls, "missing-entry") == 0) {
        WGPUShaderModule m = make_module(kWgslNoEntry);
        printf("[probe] create_shader_module(valid,no-entry) -> %s (ptr=%p) cb=%d\n", m == NULL ? "NULL" : "non-NULL", (void *)m, g_cb_count);
        if (m == NULL) { rc = 1; }
        else {
            WGPURenderPipeline p = make_pipeline(m, "fs_user", 0, 0);
            printf("[probe] create_render_pipeline(fs_user missing) -> %s (ptr=%p) cb=%d\n", p == NULL ? "NULL" : "non-NULL", (void *)p, g_cb_count);
            if (p != NULL) wgpuRenderPipelineRelease(p);
            wgpuShaderModuleRelease(m);
        }
    } else if (strcmp(cls, "bad-stride") == 0) {
        WGPUShaderModule m = make_module(kWgslValid);
        if (m == NULL) { printf("[probe] FAIL: valid module refused\n"); return 1; }
        WGPURenderPipeline p = make_pipeline(m, "fs_user", 1, 0); // uv offset 28+8 > stride 32
        printf("[probe] create_render_pipeline(bad stride) -> %s (ptr=%p) cb=%d\n", p == NULL ? "NULL" : "non-NULL", (void *)p, g_cb_count);
        if (p != NULL) wgpuRenderPipelineRelease(p);
        wgpuShaderModuleRelease(m);
    } else if (strcmp(cls, "bg-too-small") == 0) {
        WGPUBindGroupLayoutEntry be = WGPU_BIND_GROUP_LAYOUT_ENTRY_INIT;
        be.binding = 0;
        be.visibility = WGPUShaderStage_Fragment;
        be.buffer.type = WGPUBufferBindingType_Uniform;
        be.buffer.minBindingSize = 64; // mat4x4f needs 64B
        WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
        bld.entries = &be; bld.entryCount = 1;
        WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(g_device, &bld);
        WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
        bd.size = 64;
        bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
        WGPUBuffer buf = wgpuDeviceCreateBuffer(g_device, &bd);
        if (buf == NULL || blay == NULL) { printf("[probe] FAIL: setup\n"); return 1; }
        WGPUBindGroupEntry ge = WGPU_BIND_GROUP_ENTRY_INIT;
        ge.binding = 0; ge.buffer = buf; ge.offset = 0; ge.size = 16; // UNDERSIZED
        WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
        bgd.layout = blay; bgd.entries = &ge; bgd.entryCount = 1;
        WGPUBindGroup bg = wgpuDeviceCreateBindGroup(g_device, &bgd);
        printf("[probe] create_bind_group(undersized) -> %s (ptr=%p) cb=%d\n", bg == NULL ? "NULL" : "non-NULL", (void *)bg, g_cb_count);
        if (bg != NULL) wgpuBindGroupRelease(bg);
        wgpuBufferRelease(buf);
    } else if (strcmp(cls, "use-badpipe") == 0) {
        // USE a failed pipeline handle: create bad-stride pipeline (expect
        // non-NULL + CB), then SetPipeline + Draw in a real pass. Does using
        // a failed handle abort, render garbage, or fail silently?
        // The bind group is VALID (matching layout) so the pipeline is the
        // ONLY anomaly.
        WGPUShaderModule m = make_module(kWgslValid);
        if (m == NULL) { printf("[probe] FAIL: valid module refused\n"); return 1; }
        WGPURenderPipeline p = make_pipeline(m, "fs_user", 1, 0);
        printf("[probe] bad-stride pipeline -> %s cb=%d; USING it now\n", p == NULL ? "NULL" : "non-NULL", g_cb_count);
        fflush(stdout);
        if (p == NULL) { printf("[probe] refused - nothing to use\n"); return 0; }
        // Valid uniform buffer + bind group (layout WITHOUT minBindingSize,
        // matching the pipeline's layout).
        WGPUBindGroupLayout blay = NULL;
        make_layout(0, &blay);
        WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
        bd.size = 64;
        bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
        WGPUBuffer buf = wgpuDeviceCreateBuffer(g_device, &bd);
        float ident[16] = { 1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1 };
        wgpuQueueWriteBuffer(wgpuDeviceGetQueue(g_device), buf, 0, ident, 64);
        WGPUBindGroupEntry ge = WGPU_BIND_GROUP_ENTRY_INIT;
        ge.binding = 0; ge.buffer = buf; ge.offset = 0; ge.size = 64;
        WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
        bgd.layout = blay; bgd.entries = &ge; bgd.entryCount = 1;
        WGPUBindGroup bg = wgpuDeviceCreateBindGroup(g_device, &bgd);
        printf("[probe] valid companion bind group -> %s cb=%d\n", bg == NULL ? "NULL" : "non-NULL", g_cb_count);
        run_draw_with(p, bg);
        printf("[probe] survived using bad pipeline\n");
    } else if (strcmp(cls, "use-badbg") == 0) {
        // USE a failed bind group handle: undersized bind group (expect
        // non-NULL + CB), then SetBindGroup + Draw in a real pass.
        // The pipeline is VALID and its layout MATCHES the undersized bind
        // group's layout (minBindingSize 64) so the binding is the ONLY
        // anomaly.
        WGPUShaderModule m = make_module(kWgslValid);
        if (m == NULL) { printf("[probe] FAIL: valid module refused\n"); return 1; }
        WGPURenderPipeline p = make_pipeline(m, "fs_user", 0, 1);
        if (p == NULL) { printf("[probe] FAIL: valid pipeline refused\n"); return 1; }
        WGPUBindGroupLayoutEntry be = WGPU_BIND_GROUP_LAYOUT_ENTRY_INIT;
        be.binding = 0;
        be.visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment;
        be.buffer.type = WGPUBufferBindingType_Uniform;
        be.buffer.minBindingSize = 64;
        WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
        bld.entries = &be; bld.entryCount = 1;
        WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(g_device, &bld);
        WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
        bd.size = 64;
        bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
        WGPUBuffer buf = wgpuDeviceCreateBuffer(g_device, &bd);
        float ident[16] = { 1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1 };
        wgpuQueueWriteBuffer(wgpuDeviceGetQueue(g_device), buf, 0, ident, 64);
        WGPUBindGroupEntry ge = WGPU_BIND_GROUP_ENTRY_INIT;
        ge.binding = 0; ge.buffer = buf; ge.offset = 0; ge.size = 16; // UNDERSIZED
        WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
        bgd.layout = blay; bgd.entries = &ge; bgd.entryCount = 1;
        WGPUBindGroup bg = wgpuDeviceCreateBindGroup(g_device, &bgd);
        printf("[probe] undersized bind group -> %s cb=%d; USING it now\n", bg == NULL ? "NULL" : "non-NULL", g_cb_count);
        fflush(stdout);
        if (bg == NULL) { printf("[probe] refused - nothing to use\n"); return 0; }
        run_draw_with(p, bg);
        printf("[probe] survived using bad bind group\n");
    } else if (strcmp(cls, "use-badmod") == 0) {
        // USE a failed shader module handle: invalid WGSL module (expect
        // non-NULL + CB), then build a pipeline from it and draw.
        WGPUShaderModule m = make_module(kWgslInvalid);
        printf("[probe] invalid module -> %s cb=%d; building pipeline from it\n", m == NULL ? "NULL" : "non-NULL", g_cb_count);
        fflush(stdout);
        if (m == NULL) { printf("[probe] refused - nothing to use\n"); return 0; }
        WGPURenderPipeline p = make_pipeline(m, "fs_user", 0, 0);
        printf("[probe] pipeline from invalid module -> %s cb=%d\n", p == NULL ? "NULL" : "non-NULL", g_cb_count);
        fflush(stdout);
        if (p != NULL) {
            // Valid companion bind group so the draw isolates the module
            // anomaly (an unbound group would add a second error class).
            WGPUBindGroupLayout blay = NULL;
            make_layout(0, &blay);
            WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
            bd.size = 64;
            bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
            WGPUBuffer buf = wgpuDeviceCreateBuffer(g_device, &bd);
            float ident[16] = { 1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1 };
            wgpuQueueWriteBuffer(wgpuDeviceGetQueue(g_device), buf, 0, ident, 64);
            WGPUBindGroupEntry ge = WGPU_BIND_GROUP_ENTRY_INIT;
            ge.binding = 0; ge.buffer = buf; ge.offset = 0; ge.size = 64;
            WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
            bgd.layout = blay; bgd.entries = &ge; bgd.entryCount = 1;
            WGPUBindGroup bg = wgpuDeviceCreateBindGroup(g_device, &bgd);
            run_draw_with(p, bg);
            printf("[probe] survived drawing through invalid-module pipeline\n");
        }
    } else if (strcmp(cls, "unmapped-read") == 0) {
        WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
        bd.size = 64;
        bd.usage = WGPUBufferUsage_MapRead; // never mapped
        WGPUBuffer buf = wgpuDeviceCreateBuffer(g_device, &bd);
        if (buf == NULL) { printf("[probe] FAIL: buffer\n"); return 1; }
        uint8_t *p = wgpuBufferGetMappedRange(buf, 0, 16);
        printf("[probe] get_mapped_range(unmapped) -> %s\n", p == NULL ? "NULL" : "non-NULL");
        wgpuBufferRelease(buf);
    } else if (strcmp(cls, "gate-demo") == 0) {
        // The shipping gate pattern: snapshot the error counter, run a
        // failing creation, compare - the counter MUST differ (the CB fires
        // synchronously inside the call on the calling thread).
        int before = g_cb_count;
        WGPUShaderModule m = make_module(kWgslInvalid);
        int after = g_cb_count;
        printf("[probe] gate: before=%d after=%d module=%s -> gate_fires=%d\n",
               before, after, m == NULL ? "NULL" : "non-NULL", after != before);
        if (m != NULL) wgpuShaderModuleRelease(m);
        // Control: a VALID creation leaves the counter untouched.
        int b2 = g_cb_count;
        WGPUShaderModule mv = make_module(kWgslValid);
        int a2 = g_cb_count;
        printf("[probe] gate control: before=%d after=%d module=%s -> gate_clean=%d\n",
               b2, a2, mv == NULL ? "NULL" : "non-NULL", a2 == b2 && mv != NULL);
        if (mv != NULL) wgpuShaderModuleRelease(mv);
    } else if (strcmp(cls, "subset-bindings") == 0) {
        // Shader declaring ONLY binding 0, under a FULL 6-entry pipeline
        // layout + 6-entry bind group (bindings 1-5 bound to plausible
        // resources). Does the subset shader run?
        WGPUShaderModule m = make_module(kWgslSubset);
        if (m == NULL) { printf("[probe] FAIL: subset module refused\n"); return 1; }
        WGPUBindGroupLayoutEntry be[6];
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
        WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
        bld.entries = be; bld.entryCount = 6;
        WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(g_device, &bld);
        WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
        pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
        WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(g_device, &pld);
        WGPUVertexAttribute va[3];
        va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
        va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
        va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
        WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
        vbl.arrayStride = 32; vbl.stepMode = WGPUVertexStepMode_Vertex;
        vbl.attributeCount = 3; vbl.attributes = va;
        WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
        vstate.module = m; vstate.entryPoint = sv("vs_mesh");
        vstate.bufferCount = 1; vstate.buffers = &vbl;
        WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
        cts.format = WGPUTextureFormat_BGRA8Unorm;
        WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
        fstate.module = m; fstate.entryPoint = sv("fs_user");
        fstate.targetCount = 1; fstate.targets = &cts;
        WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
        rpd.label = sv("phase0-subset-pipeline");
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
        WGPURenderPipeline p = wgpuDeviceCreateRenderPipeline(g_device, &rpd);
        printf("[probe] subset pipeline under 6-entry layout -> %s cb=%d\n", p == NULL ? "NULL" : "non-NULL", g_cb_count);
        if (p == NULL) { printf("[probe] SUBSET DECLARATION REFUSED at pipeline creation\n"); return 0; }
        WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
        bd.size = 64;
        bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
        WGPUBuffer ubuf = wgpuDeviceCreateBuffer(g_device, &bd);
        float ident[16] = { 1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1 };
        wgpuQueueWriteBuffer(wgpuDeviceGetQueue(g_device), ubuf, 0, ident, 64);
        WGPUBufferDescriptor bbd = bd;
        bbd.size = 8;
        WGPUBuffer biasub = wgpuDeviceCreateBuffer(g_device, &bbd);
        WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
        td.size = (WGPUExtent3D){ .width = 4, .height = 4, .depthOrArrayLayers = 1 };
        td.format = WGPUTextureFormat_RGBA8Unorm;
        td.usage = WGPUTextureUsage_TextureBinding | WGPUTextureUsage_CopyDst;
        WGPUTexture atex = wgpuDeviceCreateTexture(g_device, &td);
        WGPUTextureView aview = wgpuTextureCreateView(atex, NULL);
        WGPUTextureDescriptor dd = td;
        dd.format = WGPUTextureFormat_Depth32Float;
        dd.usage = WGPUTextureUsage_TextureBinding;
        WGPUTexture dtex = wgpuDeviceCreateTexture(g_device, &dd);
        WGPUTextureView dview = wgpuTextureCreateView(dtex, NULL);
        WGPUSamplerDescriptor sd = WGPU_SAMPLER_DESCRIPTOR_INIT;
        sd.minFilter = WGPUFilterMode_Linear; // Filtering binding type needs a filtering sampler
        sd.magFilter = WGPUFilterMode_Linear;
        WGPUSampler asamp = wgpuDeviceCreateSampler(g_device, &sd);
        WGPUSamplerDescriptor csd = sd;
        csd.compare = WGPUCompareFunction_Less;
        WGPUSampler csamp = wgpuDeviceCreateSampler(g_device, &csd);
        WGPUBindGroupEntry ge[6];
        ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = ubuf, .offset = 0, .size = 64 };
        ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = aview };
        ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = asamp };
        ge[3] = (WGPUBindGroupEntry){ .binding = 3, .textureView = dview };
        ge[4] = (WGPUBindGroupEntry){ .binding = 4, .sampler = csamp };
        ge[5] = (WGPUBindGroupEntry){ .binding = 5, .buffer = biasub, .offset = 0, .size = 8 };
        WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
        bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 6;
        WGPUBindGroup bg = wgpuDeviceCreateBindGroup(g_device, &bgd);
        printf("[probe] 6-entry bind group -> %s cb=%d\n", bg == NULL ? "NULL" : "non-NULL", g_cb_count);
        if (bg == NULL) { printf("[probe] SUBSET BIND GROUP REFUSED\n"); return 0; }
        run_draw_with(p, bg);
        printf("[probe] SUBSET-BINDINGS FLOW SURVIVED cb=%d\n", g_cb_count);
    } else if (strcmp(cls, "no-copydst") == 0) {
        WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
        bd.size = 64;
        bd.usage = WGPUBufferUsage_Uniform; // NO CopyDst
        WGPUBuffer buf = wgpuDeviceCreateBuffer(g_device, &bd);
        if (buf == NULL) { printf("[probe] FAIL: buffer\n"); return 1; }
        float data[16] = { 0 };
        wgpuQueueWriteBuffer(wgpuDeviceGetQueue(g_device), buf, 0, data, 64);
        printf("[probe] queue_write_buffer(no COPY_DST) survived\n");
        wgpuBufferRelease(buf);
    } else if (strcmp(cls, "valid") == 0) {
        // Full sanity flow: module + pipeline + bind group + clear-draw + readback.
        WGPUShaderModule m = make_module(kWgslValid);
        if (m == NULL) { printf("[probe] FAIL: valid module refused\n"); return 1; }
        WGPURenderPipeline p = make_pipeline(m, "fs_user", 0, 0);
        if (p == NULL) { printf("[probe] FAIL: valid pipeline refused\n"); return 1; }
        WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
        bd.size = 64;
        bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
        WGPUBuffer ubuf = wgpuDeviceCreateBuffer(g_device, &bd);
        float ident[16] = { 1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1 };
        wgpuQueueWriteBuffer(wgpuDeviceGetQueue(g_device), ubuf, 0, ident, 64);
        // Bind group through the SAME layout shape as the pipeline.
        WGPUBindGroupLayoutEntry be = WGPU_BIND_GROUP_LAYOUT_ENTRY_INIT;
        be.binding = 0;
        be.visibility = WGPUShaderStage_Vertex | WGPUShaderStage_Fragment;
        be.buffer.type = WGPUBufferBindingType_Uniform;
        WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
        bld.entries = &be; bld.entryCount = 1;
        WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(g_device, &bld);
        WGPUBindGroupEntry ge = WGPU_BIND_GROUP_ENTRY_INIT;
        ge.binding = 0; ge.buffer = ubuf; ge.offset = 0; ge.size = 64;
        WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
        bgd.layout = blay; bgd.entries = &ge; bgd.entryCount = 1;
        WGPUBindGroup bg = wgpuDeviceCreateBindGroup(g_device, &bgd);
        if (bg == NULL) { printf("[probe] FAIL: bind group\n"); return 1; }
        // 64x64 color target + depth target, one triangle covering the screen.
        WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
        td.size = (WGPUExtent3D){ .width = 64, .height = 64, .depthOrArrayLayers = 1 };
        td.format = WGPUTextureFormat_BGRA8Unorm;
        td.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_CopySrc;
        WGPUTexture ctex = wgpuDeviceCreateTexture(g_device, &td);
        WGPUTextureView cview = wgpuTextureCreateView(ctex, NULL);
        WGPUTextureDescriptor dd = td;
        dd.format = WGPUTextureFormat_Depth32Float;
        dd.usage = WGPUTextureUsage_RenderAttachment;
        WGPUTexture dtex = wgpuDeviceCreateTexture(g_device, &dd);
        WGPUTextureView dview = wgpuTextureCreateView(dtex, NULL);
        // Staging readback buffer (256-aligned bytesPerRow for 64px).
        WGPUBufferDescriptor sbd = bd;
        sbd.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_MapRead;
        sbd.size = 256 * 64;
        WGPUBuffer staging = wgpuDeviceCreateBuffer(g_device, &sbd);
        WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(g_device, &ced);
        WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad.view = cview; cad.loadOp = WGPULoadOp_Clear; cad.storeOp = WGPUStoreOp_Store;
        cad.clearValue = (WGPUColor){ 0, 0, 0, 1 };
        WGPURenderPassDepthStencilAttachment dsa = WGPU_RENDER_PASS_DEPTH_STENCIL_ATTACHMENT_INIT;
        dsa.view = dview; dsa.depthLoadOp = WGPULoadOp_Clear; dsa.depthStoreOp = WGPUStoreOp_Store;
        dsa.depthClearValue = 1.0f;
        WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd.colorAttachmentCount = 1; rpd.colorAttachments = &cad;
        rpd.depthStencilAttachment = &dsa;
        WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
        wgpuRenderPassEncoderSetPipeline(rp, p);
        wgpuRenderPassEncoderSetBindGroup(rp, 0, bg, 0, NULL);
        // Fullscreen triangle: normals drive the output color (fs_user returns
        // nrm*0.5+0.5). Vertices: stride 32 (pos/nrm/uv).
        float verts[24] = {
            -1.0f, -1.0f, 0.0f,   0.0f, 1.0f, 0.0f,   0.0f, 0.0f,
             1.0f, -1.0f, 0.0f,   1.0f, 0.0f, 0.0f,   1.0f, 0.0f,
             0.0f,  1.0f, 0.0f,   0.0f, 0.0f, 1.0f,   0.5f, 1.0f,
        };
        WGPUBufferDescriptor vbd = bd;
        vbd.size = sizeof(verts);
        vbd.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
        WGPUBuffer vbuf = wgpuDeviceCreateBuffer(g_device, &vbd);
        wgpuQueueWriteBuffer(wgpuDeviceGetQueue(g_device), vbuf, 0, verts, sizeof(verts));
        wgpuRenderPassEncoderSetVertexBuffer(rp, 0, vbuf, 0, sizeof(verts));
        wgpuRenderPassEncoderDraw(rp, 3, 1, 0, 0);
        wgpuRenderPassEncoderEnd(rp);
        // Copy to staging.
        WGPUTexelCopyTextureInfo src = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
        src.texture = ctex;
        src.mipLevel = 0;
        src.origin = (WGPUOrigin3D){ 0, 0, 0 };
        WGPUTexelCopyBufferInfo dst = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
        dst.buffer = staging;
        dst.layout.offset = 0;
        dst.layout.bytesPerRow = 256;
        dst.layout.rowsPerImage = 64;
        WGPUExtent3D extent = { .width = 64, .height = 64, .depthOrArrayLayers = 1 };
        wgpuCommandEncoderCopyTextureToBuffer(enc, &src, &dst, &extent);
        WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
        wgpuQueueSubmit(wgpuDeviceGetQueue(g_device), 1, &cmd);
        // HOUSE ORDERING (the R99 abort-trap discipline): submit FIRST, then
        // mapAsync(Read), then ONE blocking DevicePoll(wait=true) resolving
        // both the copy and the map - GetMappedRange never sees an unmapped
        // buffer (that class panics regardless of the error callback).
        WGPUBufferMapCallbackInfo mi = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
        mi.mode = WGPUCallbackMode_AllowSpontaneous;
        mi.callback = on_map_noop;
        wgpuBufferMapAsync(staging, WGPUMapMode_Read, 0, (size_t)(256 * 64), mi);
        for (int i = 0; i < 1000000; i++) {
            if (wgpuDevicePoll(g_device, true, NULL)) break;
        }
        uint8_t *mapped = wgpuBufferGetMappedRange(staging, 0, 256 * 64);
        if (mapped == NULL) { printf("[probe] FAIL: staging map\n"); return 1; }
        // Centroid pixel (32,32): row 32, x 32 -> byte offset 32*256 + 32*4.
        // Expected: interpolated normal ~ (1/3,1/3,1/3) -> color ~(0.667)*255 = 170.
        unsigned char *px = mapped + 32 * 256 + 32 * 4;
        printf("[probe] centroid BGRA=(%d,%d,%d,%d) expect~(170,170,170,255)\n",
               px[0], px[1], px[2], px[3]);
        wgpuBufferUnmap(staging);
        printf("[probe] VALID FLOW OK cb_count=%d\n", g_cb_count);
        rc = 0;
    } else {
        printf("[probe] unknown class\n");
        rc = 64;
    }

    // Drain: if an error scope was pushed, pop it and report what it captured.
    if (with_scope) {
        WGPUPopErrorScopeCallbackInfo pi = WGPU_POP_ERROR_SCOPE_CALLBACK_INFO_INIT;
        pi.mode = WGPUCallbackMode_AllowSpontaneous;
        pi.callback = on_pop;
        wgpuDevicePopErrorScope(g_device, pi);
        for (int i = 0; i < 1000000 && !g_scope_done; i++) {
            wgpuInstanceProcessEvents(g_instance);
            wgpuDevicePoll(g_device, WGPU_FALSE, NULL);
        }
        printf("[probe] scope popped done=%d type=%d\n", g_scope_done, (int)g_scope_type);
    }

    printf("[probe] mode=%s DONE cb_count=%d survived=1\n", mode, g_cb_count);
    fflush(stdout);
    return rc;
}
