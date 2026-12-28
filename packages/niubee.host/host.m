// NiubeeGame native host (M2b): minimal windowed renderer on top of
// wgpu-native (Metal backend) + AppKit/QuartzCore windowing.
//
// Design: the engine's RHI last mile lives here in C/ObjC (same placement as
// pkg/ui's mac host); Blood binds only these six symbols via `extern service`.
// Game logic, simulation and frame pacing stay in Blood.
//
// API:
//   int  nh_init(int w, int h, const char* title)   -> handle id (>0) or 0
//   int  nh_begin_frame(void)                       -> 0 ok, 1 skip frame
//   int  nh_submit_quads(const float* verts, uint64_t n) -> 0 ok, 1 skip
//        verts: interleaved [x, y, r, g, b, a] pixels, triangle list
//   uint32_t nh_keys(void)                          -> held-key bitmask
//   int  nh_should_quit(void)                       -> 1 when window closed/Esc
//   void nh_shutdown(void)
#include <webgpu/webgpu.h>
#include <webgpu/wgpu.h>
#include <stdlib.h>
#include <string.h>
#include <AppKit/AppKit.h>
#include <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define NH_MAX_QUADS_VERTS 65536u

enum {
    NH_KEY_LEFT = 1u << 0,
    NH_KEY_RIGHT = 1u << 1,
    NH_KEY_JUMP = 1u << 2,
};

typedef struct {
    WGPUInstance instance;
    WGPUAdapter adapter;
    WGPUDevice device;
    WGPUSurface surface;
    WGPUTextureFormat format;
    WGPURenderPipeline pipeline;
    WGPUBindGroupLayout bgl;
    WGPUPipelineLayout playout;
    WGPUBindGroup ubg;
    WGPUTexture atex;
    WGPUTextureView aview;
    WGPUSampler asamp;
    WGPUBuffer uq;
    WGPUBuffer ibuf[3];
    int ib_done[3];
    uint32_t ib_ix;
    WGPURenderPipeline ipipe;
    WGPURenderPipeline lpipe;
    WGPURenderPipeline cpipeline;
    WGPUBindGroupLayout cbgl;
    WGPUPipelineLayout cplayout;
    WGPUBindGroup cbg;
    WGPUTexture stex;
    WGPUTextureView stview;
    WGPUTexture ltex;
    WGPUTextureView ltview;
    float gi_amb;
    WGPUBuffer ambbuf;
    WGPUBuffer uniform;
    WGPUBuffer vbuf[2];
    int vb_done[2];
    uint32_t vb_ix;
    WGPUQueue queue;
    NSWindow *window;
    CAMetalLayer *layer;
    uint32_t keys;
    int quit;
    int ready;
    int configured;
    int ow;
    int oh;
} NHCtx;

static NHCtx g_ctx;

static WGPUStringView sv(const char *s) {
    WGPUStringView v;
    v.data = s;
    v.length = strlen(s);
    return v;
}

static void pump_events(void) {
    // Drain pending AppKit events (key monitors fire inside sendEvent) without
    // blocking; CAMetalLayer's nextDrawable paces frames instead.
    for (;;) {
        NSEvent *ev = [NSApp nextEventMatchingMask:NSEventMaskAny
                                          untilDate:[NSDate dateWithTimeIntervalSinceNow:0.0]
                                             inMode:NSDefaultRunLoopMode
                                            dequeue:YES];
        if (ev == nil) break;
        [NSApp sendEvent:ev];
    }
}

static void on_key(NSEvent *ev, BOOL down) {
    uint16_t code = [ev keyCode];
    switch (code) {
        case 123: if (down) g_ctx.keys |= NH_KEY_LEFT; else g_ctx.keys &= ~NH_KEY_LEFT; break;
        case 124: if (down) g_ctx.keys |= NH_KEY_RIGHT; else g_ctx.keys &= ~NH_KEY_RIGHT; break;
        case 49: if (down) g_ctx.keys |= NH_KEY_JUMP; else g_ctx.keys &= ~NH_KEY_JUMP; break;
        case 53: g_ctx.quit = 1; break;
        default: break;
    }
}

static NSEvent *key_monitor(NSEvent *ev) {
    if ([ev type] == NSEventTypeKeyDown) on_key(ev, YES);
    else if ([ev type] == NSEventTypeKeyUp) on_key(ev, NO);
    return ev;
}

static void on_work_done(WGPUQueueWorkDoneStatus st, WGPUStringView m, void *u1, void *u2) {
    (void)st; (void)m; (void)u2;
    g_ctx.vb_done[(uintptr_t)u1] = 1;
}

/// Picks the next vertex buffer, waiting (bounded) for its previous frame's
/// GPU work to finish so we never overwrite data still in flight.
static uint32_t nh_pick_vbuf(void) {
    uint32_t i = g_ctx.vb_ix;
    for (int k = 0; k < 1000000 && !g_ctx.vb_done[i]; k++) wgpuInstanceProcessEvents(g_ctx.instance);
    g_ctx.vb_done[i] = 0;
    g_ctx.vb_ix = i ^ 1u;
    return i;
}

static void nh_fence_vbuf(uint32_t i) {
    WGPUQueueWorkDoneCallbackInfo wi = WGPU_QUEUE_WORK_DONE_CALLBACK_INFO_INIT;
    wi.mode = WGPUCallbackMode_AllowSpontaneous;
    wi.callback = on_work_done;
    wi.userdata1 = (void *)(uintptr_t)i;
    wgpuQueueOnSubmittedWorkDone(g_ctx.queue, wi);
}

static void on_adapter(WGPURequestAdapterStatus st, WGPUAdapter a, WGPUStringView m, void *u1, void *u2) {
    (void)u1; (void)u2;
    if (st == WGPURequestAdapterStatus_Success) g_ctx.adapter = a;
    else fprintf(stderr, "nh: adapter failed\n");
}

static void on_device(WGPURequestDeviceStatus st, WGPUDevice d, WGPUStringView m, void *u1, void *u2) {
    (void)u1; (void)u2;
    if (st == WGPURequestDeviceStatus_Success) g_ctx.device = d;
    else fprintf(stderr, "nh: device failed\n");
}

static const char kWgsl[] =
    "struct VsOut { @builtin(position) pos: vec4f, @location(0) color: vec4f, @location(1) uv: vec2f };\n"
    "struct Res { res: vec2f, amb: f32 };\n"
    "@group(0) @binding(0) var<uniform> res: Res;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@vertex fn vs(@location(0) p: vec2f, @location(1) c: vec4f, @location(2) uv: vec2f) -> VsOut {\n"
    "  var o: VsOut;\n"
    "  let ndc = vec2f(p.x / res.res.x * 2.0 - 1.0, 1.0 - p.y / res.res.y * 2.0);\n"
    "  o.pos = vec4f(ndc, 0.0, 1.0);\n"
    "  o.color = c;\n"
    "  o.uv = uv;\n"
    "  return o;\n"
    "}\n"
    "@fragment fn fs(i: VsOut) -> @location(0) vec4f { return textureSample(tex, samp, i.uv) * i.color; }\n"
    "@fragment fn fs_light(i: VsOut) -> @location(0) vec4f { let t = textureSample(tex, samp, i.uv); return vec4f(t.rgb * t.a * i.color.rgb, t.a); }\n";
static const char kInstWgsl[] =
    "struct VsOut { @builtin(position) pos: vec4f, @location(0) color: vec4f, @location(1) uv: vec2f };\n"
    "struct Res { res: vec2f, amb: f32 };\n"
    "@group(0) @binding(0) var<uniform> res: Res;\n"
    "@group(0) @binding(1) var tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@vertex fn vs(@location(0) corner: vec2f, @location(1) cuv: vec2f,"
    " @location(2) center: vec2f, @location(3) half: vec2f,"
    " @location(4) col: vec3f, @location(5) uv0: vec2f) -> VsOut {\n"
    "  var o: VsOut;\n"
    "  let wp = center + corner * half;\n"
    "  let ndc = vec2f(wp.x / res.res.x * 2.0 - 1.0, 1.0 - wp.y / res.res.y * 2.0);\n"
    "  o.pos = vec4f(ndc, 0.0, 1.0);\n"
    "  o.color = vec4f(col, 1.0);\n"
    "  o.uv = uv0 + cuv * 0.125;\n"
    "  return o;\n"
    "}\n"
    "@fragment fn fs(i: VsOut) -> @location(0) vec4f { return textureSample(tex, samp, i.uv) * i.color; }\n"
    "@fragment fn fs_light(i: VsOut) -> @location(0) vec4f { let t = textureSample(tex, samp, i.uv); return vec4f(t.rgb * t.a * i.color.rgb, t.a); }\n";

static const char kCompWgsl[] =
    "struct VsOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f };\n"
    "struct Res { res: vec2f, amb: f32 };\n"
    "@group(0) @binding(0) var scene_tex: texture_2d<f32>;\n"
    "@group(0) @binding(1) var light_tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@group(0) @binding(3) var<uniform> res: Res;\n"
    "@vertex fn vs_comp(@location(0) corner: vec2f, @location(1) cuv: vec2f) -> VsOut {\n"
    "  var o: VsOut;\n"
    "  o.pos = vec4f(corner, 0.0, 1.0);\n"
    "  o.uv = vec2f(cuv.x, 1.0 - cuv.y);\n"
    "  return o;\n"
    "}\n"
    "@fragment fn fs_comp(i: VsOut) -> @location(0) vec4f {\n"
    "  let sc = textureSample(scene_tex, samp, i.uv);\n"
    "  let li = textureSample(light_tex, samp, i.uv);\n"
    "  let inten = max(li.r, max(li.g, li.b));\n"
    "  let k = clamp(res.amb + inten, 0.0, 1.0);\n"
    "  return vec4f(sc.rgb * k + li.rgb, 1.0);\n"
    "}\n";

#define NH_INST_FLOATS 9u

static void on_work_done_ib(WGPUQueueWorkDoneStatus st, WGPUStringView m, void *u1, void *u2) {
    (void)st; (void)m; (void)u2;
    g_ctx.ib_done[(uintptr_t)u1] = 1;
}


/// Forward decl: defined below next to nh_init_offscreen; both init modes
/// share it so windowed mode gets the full instance/light pipeline set.
static int nh_build_inst_pipes(void);

int nh_init(int w, int h, const char *title) {
    if (g_ctx.ready) return 1;
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];

        NSRect rect = NSMakeRect(0, 0, w, h);
        g_ctx.window = [[NSWindow alloc] initWithContentRect:rect
                                                   styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
        g_ctx.window.title = [NSString stringWithUTF8String:title];
        NSView *view = [[NSView alloc] initWithFrame:rect];
        view.wantsLayer = YES;
        g_ctx.layer = [CAMetalLayer layer];
        g_ctx.layer.device = MTLCreateSystemDefaultDevice();
        g_ctx.layer.pixelFormat = MTLPixelFormatBGRA8Unorm /* match hardcoded pipeline targets; same gamma as mac offscreen */;
        CGFloat scale = [NSScreen mainScreen].backingScaleFactor;
        g_ctx.layer.contentsScale = scale;
        g_ctx.layer.drawableSize = CGSizeMake(rect.size.width * scale, rect.size.height * scale);
        view.layer = g_ctx.layer;
        [g_ctx.window setContentView:view];
        [g_ctx.window center];
        [g_ctx.window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        __block NHCtx *ctxp = &g_ctx;
        [NSEvent addLocalMonitorForEventsMatchingMask:(NSEventMaskKeyDown | NSEventMaskKeyUp) handler:^NSEvent *(NSEvent *e) {
            key_monitor(e);
            return e;
        }];

        // wgpu: instance -> adapter -> device (AllowSpontaneous + pump, the
        // pattern proven by experiments/m0-wgpu/probe.c).
        WGPUInstanceDescriptor idesc = WGPU_INSTANCE_DESCRIPTOR_INIT;
        g_ctx.instance = wgpuCreateInstance(&idesc);
        if (g_ctx.instance == NULL) return 0;
        WGPURequestAdapterCallbackInfo ai = WGPU_REQUEST_ADAPTER_CALLBACK_INFO_INIT;
        ai.mode = WGPUCallbackMode_AllowSpontaneous;
        ai.callback = on_adapter;
        wgpuInstanceRequestAdapter(g_ctx.instance, NULL, ai);
        for (int i = 0; i < 1000000 && g_ctx.adapter == NULL; i++) wgpuInstanceProcessEvents(g_ctx.instance);
        if (g_ctx.adapter == NULL) return 0;
        WGPUDeviceDescriptor ddesc = WGPU_DEVICE_DESCRIPTOR_INIT;
        WGPURequestDeviceCallbackInfo di = WGPU_REQUEST_DEVICE_CALLBACK_INFO_INIT;
        di.mode = WGPUCallbackMode_AllowSpontaneous;
        di.callback = on_device;
        wgpuAdapterRequestDevice(g_ctx.adapter, &ddesc, di);
        for (int i = 0; i < 1000000 && g_ctx.device == NULL; i++) wgpuInstanceProcessEvents(g_ctx.instance);
        if (g_ctx.device == NULL) return 0;
        g_ctx.queue = wgpuDeviceGetQueue(g_ctx.device);

        // Surface from the CAMetalLayer.
        WGPUSurfaceSourceMetalLayer src = WGPU_SURFACE_SOURCE_METAL_LAYER_INIT;
        src.chain.sType = WGPUSType_SurfaceSourceMetalLayer;
        src.layer = (void *)CFBridgingRetain(g_ctx.layer);
        WGPUSurfaceDescriptor sdesc = WGPU_SURFACE_DESCRIPTOR_INIT;
        sdesc.nextInChain = (WGPUChainedStruct *)&src;
        g_ctx.surface = wgpuInstanceCreateSurface(g_ctx.instance, &sdesc);
        if (g_ctx.surface == NULL) return 0;
        WGPUSurfaceCapabilities caps;
        wgpuSurfaceGetCapabilities(g_ctx.surface, g_ctx.adapter, &caps);
        g_ctx.format = caps.formats[0];
        fprintf(stderr, "nh: caps formats=%zu [0]=%d\n", caps.formatCount, (int)g_ctx.format);
        // Surface configuration is deferred to the first nh_begin_frame so the
        // window is fully on-screen and the event loop is running by then.

        // Uniform (resolution) + dynamic vertex buffer.
        WGPUBufferDescriptor bdesc = WGPU_BUFFER_DESCRIPTOR_INIT;
        bdesc.size = 16;
        bdesc.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
        g_ctx.uniform = wgpuDeviceCreateBuffer(g_ctx.device, &bdesc);
        bdesc.size = (uint64_t)NH_MAX_QUADS_VERTS * 6 * sizeof(float);
        bdesc.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
        g_ctx.vbuf[0] = wgpuDeviceCreateBuffer(g_ctx.device, &bdesc);
        g_ctx.vbuf[1] = wgpuDeviceCreateBuffer(g_ctx.device, &bdesc);
        g_ctx.vb_done[0] = 1;
        g_ctx.vb_done[1] = 1;
        g_ctx.vb_ix = 0;
        float res[4] = { (float)w, (float)h, 0, 0 };
        wgpuQueueWriteBuffer(g_ctx.queue, g_ctx.uniform, 0, res, 16);

        // Pipeline bind group layout: three bindings matching the fragment
        // shader (which samples the atlas) and the Windows host — uniform@0
        // (vertex), texture@1 + sampler@2 (fragment). Declaring only the uniform
        // made wgpu reject the pipeline ("Error matching ShaderStages(FRAGMENT)").
        // The bind group itself is built by nh_upload_atlas (which binds the real
        // atlas texture + sampler), so it is not created here.
        WGPUBindGroupLayoutEntry entries[3];
        entries[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex,
            .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform, .minBindingSize = 16 } };
        entries[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
            .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
        entries[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
            .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
        WGPUBindGroupLayoutDescriptor bgld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
        bgld.entries = entries;
        bgld.entryCount = 3;
        g_ctx.bgl = wgpuDeviceCreateBindGroupLayout(g_ctx.device, &bgld);
        WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
        pld.bindGroupLayouts = &g_ctx.bgl;
        pld.bindGroupLayoutCount = 1;
        g_ctx.playout = wgpuDeviceCreatePipelineLayout(g_ctx.device, &pld);

        WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
        wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
        wsl.code = sv(kWgsl);
        WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
        smd.nextInChain = (WGPUChainedStruct *)&wsl;
        WGPUShaderModule mod = wgpuDeviceCreateShaderModule(g_ctx.device, &smd);
        if (mod == NULL) return 0;
        WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
        vstate.module = mod;
        vstate.entryPoint = sv("vs");
        // The vertex shader reads three inputs (p: vec2f @loc0, c: vec4f @loc1,
        // uv: vec2f @loc2), so the layout needs three attributes at stride 32
        // (8 + 16 + 8). Declaring only two while setting attributeCount = 3 made
        // wgpu read an uninitialised third attribute (invalid vertex format).
        // Matches the Windows host's quad pipeline.
        WGPUVertexAttribute attrs[3];
        attrs[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 0 };
        attrs[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x4, .offset = 8, .shaderLocation = 1 };
        attrs[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
        WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
        vbl.arrayStride = 32;
        vbl.stepMode = WGPUVertexStepMode_Vertex;
        vbl.attributeCount = 3;
        vbl.attributes = attrs;
        vstate.bufferCount = 1;
        vstate.buffers = &vbl;
        WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
        cts.format = g_ctx.format;
        WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
        fstate.module = mod;
        fstate.entryPoint = sv("fs");
        fstate.targetCount = 1;
        fstate.targets = &cts;
        WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
        rpd.label = sv("nh-quad-pipeline");
        rpd.layout = g_ctx.playout;
        rpd.vertex = vstate;
        rpd.fragment = &fstate;
        rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
        g_ctx.pipeline = wgpuDeviceCreateRenderPipeline(g_ctx.device, &rpd);
        if (g_ctx.pipeline == NULL) return 0;

        // Full instance/light pipeline set + fixed scene extents so the lazy
        // GI/composite ensure works in windowed mode too (win-demo path).
        g_ctx.ow = (uint32_t)w;
        g_ctx.oh = (uint32_t)h;
        if (!nh_build_inst_pipes()) return 0;
        g_ctx.ready = 1;
        return 1;
    }
}

/// Present mode selection: NIUBEE_PRESENT env override (fifo|mailbox|immediate|
/// relaxed); default Immediate = uncapped, so the fps counter shows the engine's
/// true render rate instead of the panel refresh rate (demo tradeoff: tearing
/// allowed; set NIUBEE_PRESENT=fifo for classic vsync pacing).
static WGPUPresentMode nh_present_mode(void) {
    static WGPUPresentMode cached = WGPUPresentMode_Fifo;
    static int resolved = 0;
    if (resolved) return cached;
    resolved = 1;
    const char *ev = getenv("NIUBEE_PRESENT");
    if (ev == NULL || strcmp(ev, "immediate") == 0) cached = WGPUPresentMode_Immediate;
    else if (strcmp(ev, "fifo") == 0) cached = WGPUPresentMode_Fifo;
    else if (strcmp(ev, "mailbox") == 0) cached = WGPUPresentMode_Mailbox;
    else if (strcmp(ev, "relaxed") == 0) cached = WGPUPresentMode_FifoRelaxed;
    return cached;
}

int nh_begin_frame(void) {
    if (!g_ctx.ready) return 1;
    @autoreleasepool {
        pump_events();
        if (g_ctx.quit) return 1;
        if (!g_ctx.configured) {
            g_ctx.configured = 1;
            CGSize ds = g_ctx.layer.drawableSize;
            WGPUSurfaceConfiguration scfg = WGPU_SURFACE_CONFIGURATION_INIT;
            scfg.device = g_ctx.device;
            scfg.format = g_ctx.format;
            scfg.usage = WGPUTextureUsage_RenderAttachment;
            scfg.alphaMode = WGPUCompositeAlphaMode_Auto;
            scfg.presentMode = nh_present_mode();
            scfg.width = (uint32_t)ds.width;
            scfg.height = (uint32_t)ds.height;
            wgpuSurfaceConfigure(g_ctx.surface, &scfg);
            fprintf(stderr, "nh: lazy configure %ux%u fmt=%d\n", (unsigned)ds.width, (unsigned)ds.height, (int)g_ctx.format);
        }
        CGSize sz = g_ctx.layer.drawableSize;
        if (sz.width > 0 && sz.height > 0) {
            float res[4] = { (float)sz.width, (float)sz.height, 0, 0 };
            wgpuQueueWriteBuffer(g_ctx.queue, g_ctx.uniform, 0, res, 16);
        }
    }
    return 0;
}

int nh_submit_quads(const float *verts, uint64_t n) {
    if (!g_ctx.ready || n == 0) return 1;
    @autoreleasepool {
        WGPUSurfaceTexture st = WGPU_SURFACE_TEXTURE_INIT;
        wgpuSurfaceGetCurrentTexture(g_ctx.surface, &st);
        static int dbg_printed = 0;
        if (!dbg_printed) {
            fprintf(stderr, "nh: get_texture status=%d tex=%p\n", (int)st.status, (void *)st.texture);
            dbg_printed = 1;
        }
        if ((st.status != WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal && st.status != WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal) || st.texture == NULL) return 1;
        uint64_t bytes = n * 6 * sizeof(float);
        if (bytes > (uint64_t)NH_MAX_QUADS_VERTS * 6 * sizeof(float)) bytes = (uint64_t)NH_MAX_QUADS_VERTS * 6 * sizeof(float);
        uint32_t vi = nh_pick_vbuf();
        wgpuQueueWriteBuffer(g_ctx.queue, g_ctx.vbuf[vi], 0, verts, (size_t)bytes);

        WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(g_ctx.device, &ced);
        WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad.view = wgpuTextureCreateView(st.texture, NULL);
        cad.loadOp = WGPULoadOp_Clear;
        cad.storeOp = WGPUStoreOp_Store;
        cad.clearValue = (WGPUColor){ 0.063f, 0.071f, 0.110f, 1.0f };
        WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd.colorAttachmentCount = 1;
        rpd.colorAttachments = &cad;
        WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
        wgpuRenderPassEncoderSetPipeline(rp, g_ctx.pipeline);
        wgpuRenderPassEncoderSetBindGroup(rp, 0, g_ctx.ubg, 0, NULL);
        wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_ctx.vbuf[vi], 0, bytes);
        wgpuRenderPassEncoderDraw(rp, (uint32_t)n, 1, 0, 0);
        wgpuRenderPassEncoderEnd(rp);
        WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
        wgpuQueueSubmit(g_ctx.queue, 1, &cmd);
        nh_fence_vbuf(vi);
        wgpuSurfacePresent(g_ctx.surface);
        wgpuTextureRelease(st.texture);
    }
    return 0;
}

// --- Offscreen render target (M2b presentation path) -----------------------
// The wgpu-native backend renders the whole frame into a persistent texture
// and copies it into a permanently-mapped readback buffer. The host layer
// (pkg/ui) uploads those bytes as a texture for display, so no CAMetalLayer
// swapchain and no AppKit window are involved in this path.
static uint8_t *g_px = NULL;
static uint64_t g_px_len = 0;
static WGPUTexture g_otex = NULL;

// Windowed render/present decoupling: composite renders into a small pool of
// textures; the caller presents the latest completed frame once per loop
// iteration (nh_present_latest) instead of every pass, so the demo can run
// several full pipelines per presented frame and report its true render rate.
#define NH_POOL 4
static WGPUTexture g_pool[NH_POOL] = { 0 };
static WGPUTextureView g_poolview[NH_POOL] = { 0 };
static WGPUBindGroup g_pbg[NH_POOL] = { 0 };
static WGPURenderPipeline g_bpipe = NULL;
static WGPUPipelineLayout g_bplayout = NULL;
static uint32_t g_comp_slot = 0;
static int g_pool_ready = 0;
static WGPUBindGroupLayout g_bplayout_layout = NULL;
static WGPUBuffer g_orb = NULL;
static volatile int g_map_done = 0;

static void on_map_cb(WGPUMapAsyncStatus st, WGPUStringView m, void *u1, void *u2) {
    (void)m; (void)u1; (void)u2;
    g_map_done = (st == WGPUMapAsyncStatus_Success) ? 1 : -1;
}

/// Headless init: wgpu device + quad pipeline + persistent offscreen target.
/// Touches no AppKit object, so exit never trips the scene-lifecycle check.
/// Shared GPU setup for the instance/light render path: unit-quad vertex
/// buffer, triple instance buffers, instanced WGSL module, and the two
/// pipelines (scene opaque, light additive). Called by BOTH windowed and
/// offscreen init so every mode gets the full win-demo pipeline set.
static int nh_build_inst_pipes(void) {
    // Unit quad (corner, corner-uv) + instance triple buffers + instanced pipeline.
    {
        static const float uqverts[6 * 4] = {
            -1, -1, 0, 0,   1, -1, 1, 0,   1, 1, 1, 1,
            -1, -1, 0, 0,   1, 1, 1, 1,   -1, 1, 0, 1,
        };
        WGPUBufferDescriptor qd = WGPU_BUFFER_DESCRIPTOR_INIT;
        qd.size = sizeof(uqverts);
        qd.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
        g_ctx.uq = wgpuDeviceCreateBuffer(g_ctx.device, &qd);
        wgpuQueueWriteBuffer(g_ctx.queue, g_ctx.uq, 0, uqverts, sizeof(uqverts));
        WGPUBufferDescriptor id = WGPU_BUFFER_DESCRIPTOR_INIT;
        id.size = (uint64_t)NH_MAX_QUADS_VERTS * NH_INST_FLOATS * sizeof(float);
        id.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
        for (int b = 0; b < 3; b++) {
            g_ctx.ibuf[b] = wgpuDeviceCreateBuffer(g_ctx.device, &id);
            g_ctx.ib_done[b] = 1;
        }
        g_ctx.ib_ix = 0;
        WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
        wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
        wsl.code = sv(kInstWgsl);
        WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
        smd.nextInChain = (WGPUChainedStruct *)&wsl;
        WGPUShaderModule imod = wgpuDeviceCreateShaderModule(g_ctx.device, &smd);
        if (imod == NULL) return 0;
        WGPUVertexAttribute ia[6];
        ia[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 0 };
        ia[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 8, .shaderLocation = 1 };
        ia[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 2 };
        ia[3] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 8, .shaderLocation = 3 };
        ia[4] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 16, .shaderLocation = 4 };
        ia[5] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 28, .shaderLocation = 5 };
        WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
        vbl.arrayStride = 16;
        vbl.stepMode = WGPUVertexStepMode_Vertex;
        vbl.attributeCount = 2;
        vbl.attributes = ia;
        WGPUVertexBufferLayout vbl2 = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
        vbl2.arrayStride = 36;
        vbl2.stepMode = WGPUVertexStepMode_Instance;
        vbl2.attributeCount = 4;
        vbl2.attributes = &ia[2];
        WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
        vstate.module = imod;
        vstate.entryPoint = sv("vs");
        WGPUVertexBufferLayout bufs[2] = { vbl, vbl2 };
        vstate.bufferCount = 2;
        vstate.buffers = bufs;
        WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
        cts.format = WGPUTextureFormat_BGRA8Unorm;
        WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
        fstate.module = imod;
        fstate.entryPoint = sv("fs");
        fstate.targetCount = 1;
        fstate.targets = &cts;
        WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
        rpd.label = sv("nh-inst-pipeline");
        rpd.layout = g_ctx.playout;
        rpd.vertex = vstate;
        rpd.fragment = &fstate;
        rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
        g_ctx.ipipe = wgpuDeviceCreateRenderPipeline(g_ctx.device, &rpd);
        if (g_ctx.ipipe == NULL) return 0;
        WGPUBlendComponent bc = WGPU_BLEND_COMPONENT_INIT;
        bc.srcFactor = WGPUBlendFactor_One;
        bc.dstFactor = WGPUBlendFactor_One;
        bc.operation = WGPUBlendOperation_Add;
        WGPUBlendState bs = WGPU_BLEND_STATE_INIT;
        bs.color = bc;
        bs.alpha = bc;
        WGPUColorTargetState lcts = WGPU_COLOR_TARGET_STATE_INIT;
        lcts.format = WGPUTextureFormat_BGRA8Unorm;
        lcts.blend = &bs;
        WGPUFragmentState lfstate = WGPU_FRAGMENT_STATE_INIT;
        lfstate.module = imod;
        lfstate.entryPoint = sv("fs_light");
        lfstate.targetCount = 1;
        lfstate.targets = &lcts;
        WGPURenderPipelineDescriptor lrpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
        lrpd.label = sv("nh-light-pipeline");
        lrpd.layout = g_ctx.playout;
        lrpd.vertex = vstate;
        lrpd.fragment = &lfstate;
        lrpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
        g_ctx.lpipe = wgpuDeviceCreateRenderPipeline(g_ctx.device, &lrpd);
    }
    return 1;
}

int nh_init_offscreen(int w, int h) {
    if (g_ctx.ready) return 1;
    WGPUInstanceDescriptor idesc = WGPU_INSTANCE_DESCRIPTOR_INIT;
    g_ctx.instance = wgpuCreateInstance(&idesc);
    if (g_ctx.instance == NULL) return 0;
    WGPURequestAdapterCallbackInfo ai = WGPU_REQUEST_ADAPTER_CALLBACK_INFO_INIT;
    ai.mode = WGPUCallbackMode_AllowSpontaneous;
    ai.callback = on_adapter;
    wgpuInstanceRequestAdapter(g_ctx.instance, NULL, ai);
    for (int i = 0; i < 1000000 && g_ctx.adapter == NULL; i++) wgpuInstanceProcessEvents(g_ctx.instance);
    if (g_ctx.adapter == NULL) return 0;
    WGPUDeviceDescriptor ddesc = WGPU_DEVICE_DESCRIPTOR_INIT;
    WGPURequestDeviceCallbackInfo di = WGPU_REQUEST_DEVICE_CALLBACK_INFO_INIT;
    di.mode = WGPUCallbackMode_AllowSpontaneous;
    di.callback = on_device;
    wgpuAdapterRequestDevice(g_ctx.adapter, &ddesc, di);
    for (int i = 0; i < 1000000 && g_ctx.device == NULL; i++) wgpuInstanceProcessEvents(g_ctx.instance);
    if (g_ctx.device == NULL) return 0;
    g_ctx.queue = wgpuDeviceGetQueue(g_ctx.device);

    WGPUBufferDescriptor bdesc = WGPU_BUFFER_DESCRIPTOR_INIT;
    bdesc.size = 16;
    bdesc.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_ctx.uniform = wgpuDeviceCreateBuffer(g_ctx.device, &bdesc);
    bdesc.size = (uint64_t)NH_MAX_QUADS_VERTS * 8 * sizeof(float);
    bdesc.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
    g_ctx.vbuf[0] = wgpuDeviceCreateBuffer(g_ctx.device, &bdesc);
    g_ctx.vbuf[1] = wgpuDeviceCreateBuffer(g_ctx.device, &bdesc);
    g_ctx.vb_done[0] = 1;
    g_ctx.vb_done[1] = 1;
    g_ctx.vb_ix = 0;
    g_ctx.gi_amb = 0.22f;
    float res[4] = { (float)w, (float)h, 0.22f, 0 };
    wgpuQueueWriteBuffer(g_ctx.queue, g_ctx.uniform, 0, res, 16);

    WGPUBindGroupLayoutEntry entries[3];
    entries[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Vertex,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform, .minBindingSize = 16 } };
    entries[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    entries[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    WGPUBindGroupLayoutDescriptor bgld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bgld.entries = entries;
    bgld.entryCount = 3;
    g_ctx.bgl = wgpuDeviceCreateBindGroupLayout(g_ctx.device, &bgld);
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayouts = &g_ctx.bgl;
    pld.bindGroupLayoutCount = 1;
    g_ctx.playout = wgpuDeviceCreatePipelineLayout(g_ctx.device, &pld);

    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv(kWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(g_ctx.device, &smd);
    if (mod == NULL) return 0;
    WGPUVertexAttribute attrs[3];
    attrs[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 0 };
    attrs[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x4, .offset = 8, .shaderLocation = 1 };
    attrs[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32;
    vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3;
    vbl.attributes = attrs;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod;
    vstate.entryPoint = sv("vs");
    vstate.bufferCount = 1;
    vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod;
    fstate.entryPoint = sv("fs");
    fstate.targetCount = 1;
    fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv("nh-offscreen-pipeline");
    rpd.layout = g_ctx.playout;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    g_ctx.pipeline = wgpuDeviceCreateRenderPipeline(g_ctx.device, &rpd);
    if (g_ctx.pipeline == NULL) return 0;

    WGPUTextureDescriptor tdesc = WGPU_TEXTURE_DESCRIPTOR_INIT;
    tdesc.size = (WGPUExtent3D){ .width = (uint32_t)w, .height = (uint32_t)h, .depthOrArrayLayers = 1 };
    tdesc.format = WGPUTextureFormat_BGRA8Unorm;
    tdesc.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_CopySrc;
    g_otex = wgpuDeviceCreateTexture(g_ctx.device, &tdesc);
    if (g_otex == NULL) return 0;
    WGPUBufferDescriptor rdesc = WGPU_BUFFER_DESCRIPTOR_INIT;
    rdesc.size = (uint64_t)w * h * 4;
    rdesc.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_MapRead;
    g_orb = wgpuDeviceCreateBuffer(g_ctx.device, &rdesc);
    if (g_orb == NULL) return 0;
    // g_px is a plain CPU buffer; the GPU-mapped range is transient per frame
    // (wgpu forbids copying into a mapped buffer).
    g_px = (uint8_t *)malloc((size_t)(w * h * 4));
    if (g_px == NULL) return 0;
    g_px_len = (uint64_t)w * h * 4;
    g_ctx.ow = w;
    g_ctx.oh = h;

    if (!nh_build_inst_pipes()) return 0;


    g_ctx.ready = 1;
    return 1;
}

/// Renders one frame of `n` triangle-list vertices into the offscreen target
/// and blocks until the readback buffer holds the result.
int nh_draw_offscreen(const float *verts, uint64_t n) {
    if (!g_ctx.ready || n == 0 || g_px == NULL) return 1;
    uint64_t bytes = n * 8 * sizeof(float);
    if (bytes > (uint64_t)NH_MAX_QUADS_VERTS * 8 * sizeof(float)) return 1;
    uint32_t vi = nh_pick_vbuf();
    wgpuQueueWriteBuffer(g_ctx.queue, g_ctx.vbuf[vi], 0, verts, (size_t)bytes);
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(g_ctx.device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = wgpuTextureCreateView(g_otex, NULL);
    cad.loadOp = WGPULoadOp_Clear;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.063f, 0.071f, 0.110f, 1.0f };
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_ctx.pipeline);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_ctx.ubg, 0, NULL);
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_ctx.vbuf[vi], 0, bytes);
    wgpuRenderPassEncoderDraw(rp, (uint32_t)n, 1, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUTexelCopyTextureInfo src = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
    src.texture = g_otex;
    src.mipLevel = 0;
    src.origin = (WGPUOrigin3D){ 0, 0, 0 };
    WGPUTexelCopyBufferInfo dst = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
    dst.buffer = g_orb;
    dst.layout.bytesPerRow = (uint32_t)g_ctx.ow * 4;
    dst.layout.rowsPerImage = (uint32_t)g_ctx.oh;
    WGPUExtent3D extent = { .width = (uint32_t)g_ctx.ow, .height = (uint32_t)g_ctx.oh, .depthOrArrayLayers = 1 };
    wgpuCommandEncoderCopyTextureToBuffer(enc, &src, &dst, &extent);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(g_ctx.queue, 1, &cmd);
    nh_fence_vbuf(vi);
    // No blocking device poll: the mapAsync below fences on the copy itself,
    // so the CPU overlaps with whatever GPU work is still in flight.
    // Transient map -> CPU copy -> unmap.
    g_map_done = 0;
    WGPUBufferMapCallbackInfo mi = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
    mi.mode = WGPUCallbackMode_AllowSpontaneous;
    mi.callback = on_map_cb;
    wgpuBufferMapAsync(g_orb, WGPUMapMode_Read, 0, (size_t)g_px_len, mi);
    for (int i = 0; i < 1000000 && g_map_done == 0; i++) wgpuInstanceProcessEvents(g_ctx.instance);
    if (g_map_done != 1) return 1;
    const uint8_t *src_px = (const uint8_t *)wgpuBufferGetMappedRange(g_orb, 0, (size_t)g_px_len);
    if (src_px == NULL) { wgpuBufferUnmap(g_orb); return 1; }
    memcpy(g_px, src_px, (size_t)g_px_len);
    wgpuBufferUnmap(g_orb);
    return 0;
}

/// Copies the latest rendered frame (BGRA8 bytes) into `dst`, up to `n` bytes.
int nh_copy_pixels(uint8_t *dst, size_t n) {
    if (g_px == NULL) return 1;
    size_t cp = n < g_px_len ? n : (size_t)g_px_len;
    memcpy(dst, g_px, cp);
    return 0;
}

uint64_t nh_pixel_bytes(void) { return g_px_len; }


/// Main display's maximum refresh rate in Hz (0 when unavailable).
double nh_display_hz(void) {
    __block double hz = 0.0;
    @autoreleasepool {
        NSScreen *scr = [NSScreen mainScreen];
        if (scr != nil) hz = [scr maximumFramesPerSecond];
    }
    return hz;
}

/// One-shot SFX playback (macOS): keeps a few NSSound refs alive so async
/// playback survives until it finishes.
static NSSound *g_sounds[8];
static int g_sound_n = 0;

int nh_play(const char *path) {
    @autoreleasepool {
        NSString *p = [NSString stringWithUTF8String:path];
        if (!p) return 0;
        NSSound *snd = [[NSSound alloc] initWithContentsOfFile:p byReference:YES];
        if (!snd) return 0;
        if (g_sound_n < 8) g_sounds[g_sound_n++] = snd;
        [snd setVolume:0.6];
        [snd play];
        return 1;
    }
}


/// Uploads an RGBA8 atlas texture and (re)binds group 0 with tex+sampler.
int nh_upload_atlas(const uint8_t *px, uint32_t w, uint32_t h) {
    if (!g_ctx.ready || px == NULL || w == 0 || h == 0) return 0;
    WGPUTextureDescriptor tdesc = WGPU_TEXTURE_DESCRIPTOR_INIT;
    tdesc.size = (WGPUExtent3D){ .width = w, .height = h, .depthOrArrayLayers = 1 };
    tdesc.format = WGPUTextureFormat_RGBA8Unorm;
    tdesc.usage = WGPUTextureUsage_CopyDst | WGPUTextureUsage_TextureBinding;
    WGPUTexture tex = wgpuDeviceCreateTexture(g_ctx.device, &tdesc);
    if (tex == NULL) return 0;
    WGPUBufferDescriptor bdesc = WGPU_BUFFER_DESCRIPTOR_INIT;
    bdesc.size = (uint64_t)w * h * 4;
    bdesc.usage = WGPUBufferUsage_CopySrc | WGPUBufferUsage_CopyDst;
    WGPUBuffer buf = wgpuDeviceCreateBuffer(g_ctx.device, &bdesc);
    if (buf == NULL) { wgpuTextureRelease(tex); return 0; }
    wgpuQueueWriteBuffer(g_ctx.queue, buf, 0, px, (size_t)(w * h * 4));
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(g_ctx.device, &ced);
    WGPUTexelCopyBufferInfo src = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
    src.buffer = buf;
    src.layout.bytesPerRow = w * 4;
    src.layout.rowsPerImage = h;
    WGPUTexelCopyTextureInfo dst = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
    dst.texture = tex;
    WGPUExtent3D extent = { .width = w, .height = h, .depthOrArrayLayers = 1 };
    wgpuCommandEncoderCopyBufferToTexture(enc, &src, &dst, &extent);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(g_ctx.queue, 1, &cmd);
    wgpuDevicePoll(g_ctx.device, true, NULL);
    g_ctx.atex = tex;
    g_ctx.aview = wgpuTextureCreateView(tex, NULL);
    WGPUSamplerDescriptor sdesc = WGPU_SAMPLER_DESCRIPTOR_INIT;
    sdesc.minFilter = WGPUFilterMode_Linear;
    sdesc.magFilter = WGPUFilterMode_Linear;
    g_ctx.asamp = wgpuDeviceCreateSampler(g_ctx.device, &sdesc);
    WGPUBindGroupEntry e0 = WGPU_BIND_GROUP_ENTRY_INIT;
    e0.binding = 0; e0.buffer = g_ctx.uniform; e0.offset = 0; e0.size = 16;
    WGPUBindGroupEntry e1 = WGPU_BIND_GROUP_ENTRY_INIT;
    e1.binding = 1; e1.textureView = g_ctx.aview;
    WGPUBindGroupEntry e2 = WGPU_BIND_GROUP_ENTRY_INIT;
    e2.binding = 2; e2.sampler = g_ctx.asamp;
    WGPUBindGroupEntry entries[3] = { e0, e1, e2 };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = g_ctx.bgl;
    bgd.entries = entries;
    bgd.entryCount = 3;
    g_ctx.ubg = wgpuDeviceCreateBindGroup(g_ctx.device, &bgd);
    wgpuBufferRelease(buf);
    return g_ctx.ubg != NULL ? 1 : 0;
}


/// Instanced draw: `inst` holds n * 9 floats (center xy, half xy, rgb, uv0 xy).
/// `offscreen` 1 renders into the readback target (mac path), 0 presents the
/// window swapchain (Windows path).
/// Lazily creates the GI scene/light textures and composite pipeline once the
/// render target size is known (g_ctx.ow/oh). Idempotent.
static int g_gi_ready = 0;
static const char kBlitWgsl[] =
    "struct VsOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f };\n"
    "@group(0) @binding(0) var pool_tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@vertex fn vs_blit(@location(0) corner: vec2f, @location(1) cuv: vec2f) -> VsOut {\n"
    "    var o: VsOut; o.pos = vec4f(corner, 0.0, 1.0); o.uv = cuv; return o;\n"
    "}\n"
    "@fragment fn fs_blit(i: VsOut) -> @location(0) vec4f { return textureSample(pool_tex, samp, vec2f(i.uv.x, 1.0 - i.uv.y)); }\n";

/// One-time windowed pool + blit pipeline setup for decoupled presentation.
static int nh_pool_ensure(void) {
    if (g_pool_ready) return 1;
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    td.size = (WGPUExtent3D){ .width = (uint32_t)g_ctx.ow, .height = (uint32_t)g_ctx.oh, .depthOrArrayLayers = 1 };
    // Pool must match the composite pipeline's target (= surface format in
    // windowed mode); sampling it back through the blit pass round-trips
    // sRGB->linear->sRGB identically to writing the surface directly.
    td.format = g_ctx.format;
    td.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_TextureBinding;
    WGPUBindGroupLayoutEntry be[2];
    be[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    be[1] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    WGPUBindGroupLayoutDescriptor bld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bld.entries = be; bld.entryCount = 2;
    g_bplayout_layout = wgpuDeviceCreateBindGroupLayout(g_ctx.device, &bld);
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &g_bplayout_layout;
    g_bplayout = wgpuDeviceCreatePipelineLayout(g_ctx.device, &pld);
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv(kBlitWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(g_ctx.device, &smd);
    if (mod == NULL) return 0;
    WGPUVertexAttribute ba[2];
    ba[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 0 };
    ba[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 8, .shaderLocation = 1 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 16; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 2; vbl.attributes = ba;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv("vs_blit");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = g_ctx.format;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv("fs_blit");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv("nh-blit-pipeline");
    rpd.layout = g_bplayout;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    g_bpipe = wgpuDeviceCreateRenderPipeline(g_ctx.device, &rpd);
    if (g_bpipe == NULL) return 0;
    for (int s = 0; s < NH_POOL; s++) {
        g_pool[s] = wgpuDeviceCreateTexture(g_ctx.device, &td);
        if (g_pool[s] == NULL) return 0;
        g_poolview[s] = wgpuTextureCreateView(g_pool[s], NULL);
        WGPUBindGroupEntry ge[2];
        ge[0] = (WGPUBindGroupEntry){ .binding = 0, .textureView = g_poolview[s] };
        ge[1] = (WGPUBindGroupEntry){ .binding = 2, .sampler = g_ctx.asamp };
        WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
        bgd.layout = g_bplayout_layout; bgd.entries = ge; bgd.entryCount = 2;
        g_pbg[s] = wgpuDeviceCreateBindGroup(g_ctx.device, &bgd);
        if (g_pbg[s] == NULL) return 0;
    }
    g_pool_ready = 1;
    return 1;
}

static void nh_gi_ensure(void) {
    if (g_gi_ready || g_ctx.ow == 0 || g_ctx.oh == 0) return;
    g_gi_ready = 1;
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    td.size = (WGPUExtent3D){ .width = (uint32_t)g_ctx.ow, .height = (uint32_t)g_ctx.oh, .depthOrArrayLayers = 1 };
    td.format = WGPUTextureFormat_BGRA8Unorm;
    td.usage = WGPUTextureUsage_RenderAttachment | WGPUTextureUsage_TextureBinding | WGPUTextureUsage_CopySrc;
    g_ctx.stex = wgpuDeviceCreateTexture(g_ctx.device, &td);
    g_ctx.ltex = wgpuDeviceCreateTexture(g_ctx.device, &td);
    if (g_ctx.stex == NULL || g_ctx.ltex == NULL) { g_gi_ready = 0; return; }
    g_ctx.stview = wgpuTextureCreateView(g_ctx.stex, NULL);
    g_ctx.ltview = wgpuTextureCreateView(g_ctx.ltex, NULL);
    WGPUBindGroupLayoutEntry ce[4];
    ce[0] = (WGPUBindGroupLayoutEntry){ .binding = 0, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    ce[1] = (WGPUBindGroupLayoutEntry){ .binding = 1, .visibility = WGPUShaderStage_Fragment,
        .texture = (WGPUTextureBindingLayout){ .sampleType = WGPUTextureSampleType_Float, .viewDimension = WGPUTextureViewDimension_2D } };
    ce[2] = (WGPUBindGroupLayoutEntry){ .binding = 2, .visibility = WGPUShaderStage_Fragment,
        .sampler = (WGPUSamplerBindingLayout){ .type = WGPUSamplerBindingType_Filtering } };
    ce[3] = (WGPUBindGroupLayoutEntry){ .binding = 3, .visibility = WGPUShaderStage_Fragment,
        .buffer = (WGPUBufferBindingLayout){ .type = WGPUBufferBindingType_Uniform, .minBindingSize = 16 } };
    WGPUBindGroupLayoutDescriptor cbl = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    cbl.entries = ce;
    cbl.entryCount = 4;
    g_ctx.cbgl = wgpuDeviceCreateBindGroupLayout(g_ctx.device, &cbl);
    WGPUPipelineLayoutDescriptor cpld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    cpld.bindGroupLayouts = &g_ctx.cbgl;
    cpld.bindGroupLayoutCount = 1;
    g_ctx.cplayout = wgpuDeviceCreatePipelineLayout(g_ctx.device, &cpld);
    if (g_ctx.cplayout == NULL) { g_gi_ready = 0; return; }
    WGPUPipelineLayoutDescriptor cpl = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    cpl.bindGroupLayouts = &g_ctx.cbgl;
    cpl.bindGroupLayoutCount = 1;
    WGPUShaderSourceWGSL cws = WGPU_SHADER_SOURCE_WGSL_INIT;
    cws.chain.sType = WGPUSType_ShaderSourceWGSL;
    cws.code = sv(kCompWgsl);
    WGPUShaderModuleDescriptor csmd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    csmd.nextInChain = (WGPUChainedStruct *)&cws;
    WGPUShaderModule cmod = wgpuDeviceCreateShaderModule(g_ctx.device, &csmd);
    if (cmod == NULL) { g_gi_ready = 0; return; }
    WGPUVertexAttribute ca[2];
    ca[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 0, .shaderLocation = 0 };
    ca[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 8, .shaderLocation = 1 };
    WGPUVertexBufferLayout cvbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    cvbl.arrayStride = 16;
    cvbl.stepMode = WGPUVertexStepMode_Vertex;
    cvbl.attributeCount = 2;
    cvbl.attributes = ca;
    WGPUVertexState cvstate = WGPU_VERTEX_STATE_INIT;
    cvstate.module = cmod;
    cvstate.entryPoint = sv("vs_comp");
    cvstate.bufferCount = 1;
    cvstate.buffers = &cvbl;
    WGPUColorTargetState ccts = WGPU_COLOR_TARGET_STATE_INIT;
    // Composite target must match the presentation surface's format: windowed
    // presents into the CAMetalLayer surface (sRGB on mac), offscreen reads back
    // into the BGRA8Unorm g_otex. Mismatch = validation error at encoder finish.
    ccts.format = g_ctx.surface != NULL ? g_ctx.format : WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState cfstate = WGPU_FRAGMENT_STATE_INIT;
    cfstate.module = cmod;
    cfstate.entryPoint = sv("fs_comp");
    cfstate.targetCount = 1;
    cfstate.targets = &ccts;
    WGPURenderPipelineDescriptor crpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    crpd.label = sv("nh-comp-pipeline");
    crpd.layout = g_ctx.cplayout;
    crpd.vertex = cvstate;
    crpd.fragment = &cfstate;
    crpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    g_ctx.cpipeline = wgpuDeviceCreateRenderPipeline(g_ctx.device, &crpd);
    if (g_ctx.cpipeline == NULL) { g_gi_ready = 0; return; }
    if (g_ctx.asamp == NULL) {
        WGPUSamplerDescriptor sdesc = WGPU_SAMPLER_DESCRIPTOR_INIT;
        sdesc.minFilter = WGPUFilterMode_Linear;
        sdesc.magFilter = WGPUFilterMode_Linear;
        g_ctx.asamp = wgpuDeviceCreateSampler(g_ctx.device, &sdesc);
    }
    WGPUBindGroupEntry e0 = WGPU_BIND_GROUP_ENTRY_INIT;
    e0.binding = 0; e0.textureView = g_ctx.stview;
    WGPUBindGroupEntry e1 = WGPU_BIND_GROUP_ENTRY_INIT;
    e1.binding = 1; e1.textureView = g_ctx.ltview;
    WGPUBindGroupEntry e2 = WGPU_BIND_GROUP_ENTRY_INIT;
    e2.binding = 2; e2.sampler = g_ctx.asamp;
    WGPUBufferDescriptor abd = WGPU_BUFFER_DESCRIPTOR_INIT;
    abd.size = 16;
    abd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_ctx.ambbuf = wgpuDeviceCreateBuffer(g_ctx.device, &abd);
    if (g_ctx.ambbuf == NULL) { g_gi_ready = 0; return; }
    float au[4] = { 0.0f, 0.0f, g_ctx.gi_amb, 0.0f };
    wgpuQueueWriteBuffer(g_ctx.queue, g_ctx.ambbuf, 0, au, 16);
    WGPUBindGroupEntry e3 = WGPU_BIND_GROUP_ENTRY_INIT;
    e3.binding = 3; e3.buffer = g_ctx.ambbuf; e3.offset = 0; e3.size = 16;
    WGPUBindGroupEntry centries[4] = { e0, e1, e2, e3 };
    WGPUBindGroupDescriptor cbgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    cbgd.layout = g_ctx.cbgl;
    cbgd.entries = centries;
    cbgd.entryCount = 4;
    g_ctx.cbg = wgpuDeviceCreateBindGroup(g_ctx.device, &cbgd);
    if (g_ctx.cbg == NULL) { g_gi_ready = 0; }
}

/// Windowed pass 3: composite into the swapchain and present (no readback).
int nh_present(void) {
    if (!g_ctx.ready || g_ctx.cpipeline == NULL || g_ctx.cbg == NULL) return 1;
    WGPUSurfaceTexture st = WGPU_SURFACE_TEXTURE_INIT;
    wgpuSurfaceGetCurrentTexture(g_ctx.surface, &st);
    if ((st.status != WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal &&
         st.status != WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal) || st.texture == NULL) {
        return 1;
    }
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(g_ctx.device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = wgpuTextureCreateView(st.texture, NULL);
    cad.loadOp = WGPULoadOp_Clear;
    cad.storeOp = WGPUStoreOp_Store;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_ctx.cpipeline);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_ctx.cbg, 0, NULL);
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_ctx.uq, 0, 6 * 4 * sizeof(float));
    wgpuRenderPassEncoderDraw(rp, 6, 1, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(g_ctx.queue, 1, &cmd);
    wgpuSurfacePresent(g_ctx.surface);
    wgpuTextureRelease(st.texture);
    return 0;
}

/// Capability probe: the mac windowed host supports decoupled presentation
/// (composite into pool, nh_present_latest blits the newest frame).
int nh_has_decoupled(void) { return 1; }

// ---- 3D mesh pipeline: perspective projection + depth buffer + Lambert ----
// Backend-agnostic wgpu C API; implemented here (mac) first, Windows gets a
// stub until hosts share a 3D core. Draws indexed meshes into the scene target
// (stex) so the existing composite/present flow shows 3D scenes unchanged.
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

static int nh_3d_ensure(void) {
    if (g_3d_ready) return 1;
    nh_gi_ensure();
    if (g_ctx.stex == NULL || g_ctx.aview == NULL) return 0;
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    td.size = (WGPUExtent3D){ .width = (uint32_t)g_ctx.ow, .height = (uint32_t)g_ctx.oh, .depthOrArrayLayers = 1 };
    td.format = WGPUTextureFormat_Depth32Float;
    td.usage = WGPUTextureUsage_RenderAttachment;
    g_3d_depth = wgpuDeviceCreateTexture(g_ctx.device, &td);
    if (g_3d_depth == NULL) return 0;
    g_3d_dview = wgpuTextureCreateView(g_3d_depth, NULL);
    WGPUBufferDescriptor bd = WGPU_BUFFER_DESCRIPTOR_INIT;
    bd.size = MESH3D_MAX_VERTS * 32;
    bd.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
    g_3d_vbuf = wgpuDeviceCreateBuffer(g_ctx.device, &bd);
    bd.size = MESH3D_MAX_IDX * 2;
    bd.usage = WGPUBufferUsage_Index | WGPUBufferUsage_CopyDst;
    g_3d_ibuf = wgpuDeviceCreateBuffer(g_ctx.device, &bd);
    bd.size = 96;
    bd.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_3d_ubuf = wgpuDeviceCreateBuffer(g_ctx.device, &bd);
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
    WGPUBindGroupLayout blay = wgpuDeviceCreateBindGroupLayout(g_ctx.device, &bld);
    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayoutCount = 1; pld.bindGroupLayouts = &blay;
    WGPUPipelineLayout play = wgpuDeviceCreatePipelineLayout(g_ctx.device, &pld);
    WGPUShaderSourceWGSL wsl = WGPU_SHADER_SOURCE_WGSL_INIT;
    wsl.chain.sType = WGPUSType_ShaderSourceWGSL;
    wsl.code = sv(kMesh3dWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.nextInChain = (WGPUChainedStruct *)&wsl;
    WGPUShaderModule mod = wgpuDeviceCreateShaderModule(g_ctx.device, &smd);
    if (mod == NULL) return 0;
    WGPUVertexAttribute va[3];
    va[0] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 0, .shaderLocation = 0 };
    va[1] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x3, .offset = 12, .shaderLocation = 1 };
    va[2] = (WGPUVertexAttribute){ .format = WGPUVertexFormat_Float32x2, .offset = 24, .shaderLocation = 2 };
    WGPUVertexBufferLayout vbl = WGPU_VERTEX_BUFFER_LAYOUT_INIT;
    vbl.arrayStride = 32; vbl.stepMode = WGPUVertexStepMode_Vertex;
    vbl.attributeCount = 3; vbl.attributes = va;
    WGPUVertexState vstate = WGPU_VERTEX_STATE_INIT;
    vstate.module = mod; vstate.entryPoint = sv("vs_mesh");
    vstate.bufferCount = 1; vstate.buffers = &vbl;
    WGPUColorTargetState cts = WGPU_COLOR_TARGET_STATE_INIT;
    cts.format = WGPUTextureFormat_BGRA8Unorm;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod; fstate.entryPoint = sv("fs_mesh");
    fstate.targetCount = 1; fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv("nh-3d-pipeline");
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
    g_3d_pipe = wgpuDeviceCreateRenderPipeline(g_ctx.device, &rpd);
    if (g_3d_pipe == NULL) return 0;
    WGPUBindGroupEntry ge[3];
    ge[0] = (WGPUBindGroupEntry){ .binding = 0, .buffer = g_3d_ubuf, .offset = 0, .size = 96 };
    ge[1] = (WGPUBindGroupEntry){ .binding = 1, .textureView = g_ctx.aview };
    ge[2] = (WGPUBindGroupEntry){ .binding = 2, .sampler = g_ctx.asamp };
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = blay; bgd.entries = ge; bgd.entryCount = 3;
    g_3d_bg = wgpuDeviceCreateBindGroup(g_ctx.device, &bgd);
    if (g_3d_bg == NULL) return 0;
    g_3d_ready = 1;
    return 1;
}

/// Draw one indexed mesh with perspective + depth + Lambert into the scene
/// target. `clear_first` = 1 clears color+depth (start of a frame's 3D pass);
/// 0 preserves them so multiple meshes compose in one frame. view_proj is a
/// column-major 16-float matrix; light a normalized 3-float direction;
/// ambient the Lambert floor. Returns 0 on success.
int nh_draw_mesh_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                    const float *view_proj, const float *light, float ambient, int clear_first) {
    if (!g_ctx.ready || verts == NULL || idx == NULL || view_proj == NULL || light == NULL) return 1;
    if (nv == 0 || ni == 0 || nv > MESH3D_MAX_VERTS || ni > MESH3D_MAX_IDX) return 1;
    if (!nh_3d_ensure()) return 1;
    wgpuQueueWriteBuffer(g_ctx.queue, g_3d_vbuf, 0, verts, (size_t)(nv * 32));
    wgpuQueueWriteBuffer(g_ctx.queue, g_3d_ibuf, 0, idx, (size_t)(ni * 2));
    float ub[24];
    memcpy(ub, view_proj, 64u);
    ub[16] = light[0]; ub[17] = light[1]; ub[18] = light[2]; ub[19] = 0.0f;
    // WGSL packs vec3f at 12 bytes (component alignment), so light sits at
    // bytes 64..75 and ambient belongs at byte 76 = ub[19]. Writing it at
    // ub[20] (byte 80) made the shader read our zero padding => ambient 0.
    ub[19] = ambient; ub[20] = 0.0f; ub[21] = 0.0f; ub[22] = 0.0f; ub[23] = 0.0f;
    wgpuQueueWriteBuffer(g_ctx.queue, g_3d_ubuf, 0, ub, 96u);
    if (clear_first) {
        // fs_comp computes scene*(gi_amb+light_intensity) + light_rgb, so a
        // 3D-only flow must start from a BLACK light target (stale content
        // would tint/dim the scene) and pair it with gi_amb=1 for a pure
        // passthrough. Clear ltex to black here.
        WGPUCommandEncoderDescriptor ced0 = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc0 = wgpuDeviceCreateCommandEncoder(g_ctx.device, &ced0);
        WGPURenderPassColorAttachment cad0 = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad0.view = g_ctx.ltview;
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
        wgpuQueueSubmit(g_ctx.queue, 1, &cmd0);
    }
    WGPULoadOp lop = clear_first ? WGPULoadOp_Clear : WGPULoadOp_Load;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(g_ctx.device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = g_ctx.stview;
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
    wgpuQueueSubmit(g_ctx.queue, 1, &cmd);
    return 0;
}

/// Present the most recently composited pool frame into the window surface.
/// Blocks only until a drawable is available (compositor pace); returns 1 when
/// nothing can be presented (occluded window etc.) - callers ignore the rc.
int nh_present_latest(void) {
    if (!g_ctx.ready || g_bpipe == NULL || !g_pool_ready) return 1;
    WGPUSurfaceTexture st = WGPU_SURFACE_TEXTURE_INIT;
    wgpuSurfaceGetCurrentTexture(g_ctx.surface, &st);
    if ((st.status != WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal &&
         st.status != WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal) || st.texture == NULL) {
        return 1;
    }
    uint32_t slot = (g_comp_slot == 0u) ? 0u : (g_comp_slot - 1u) % NH_POOL;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(g_ctx.device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = wgpuTextureCreateView(st.texture, NULL);
    cad.loadOp = WGPULoadOp_Clear;
    cad.storeOp = WGPUStoreOp_Store;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_bpipe);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_pbg[slot], 0, NULL);
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_ctx.uq, 0, 6 * 4 * sizeof(float));
    wgpuRenderPassEncoderDraw(rp, 6, 1, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(g_ctx.queue, 1, &cmd);
    wgpuSurfacePresent(g_ctx.surface);
    wgpuTextureRelease(st.texture);
    return 0;
}

/// Pass 3: multiply-composite scene x light into the presentation target
/// (offscreen readback buffer on mac), then hand pixels to the caller.
int nh_composite(void) {
    // Windowed mode: composite presents straight into the window surface
    // (mirrors host_win.c, where present == composite); ensure the GI and
    // composite resources exist first. Offscreen mode keeps the readback
    // buffer path used by pkg/ui consumers (m2-window).
    if (g_ctx.surface != NULL) {
        // Decoupled presentation: composite into the next pool slot; the caller
        // presents the latest completed frame once per iteration via
        // nh_present_latest(), so several pipelines can run per presented frame.
        nh_gi_ensure();
        if (!nh_pool_ensure()) return 1;
        uint32_t slot = g_comp_slot % NH_POOL;
        WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
        WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(g_ctx.device, &ced);
        WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
        cad.view = g_poolview[slot];
        cad.loadOp = WGPULoadOp_Clear;
        cad.storeOp = WGPUStoreOp_Store;
        cad.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
        WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
        rpd.colorAttachmentCount = 1;
        rpd.colorAttachments = &cad;
        WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
        wgpuRenderPassEncoderSetPipeline(rp, g_ctx.cpipeline);
        wgpuRenderPassEncoderSetBindGroup(rp, 0, g_ctx.cbg, 0, NULL);
        wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_ctx.uq, 0, 6 * 4 * sizeof(float));
        wgpuRenderPassEncoderDraw(rp, 6, 1, 0, 0);
        wgpuRenderPassEncoderEnd(rp);
        WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
        WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
        wgpuQueueSubmit(g_ctx.queue, 1, &cmd);
        g_comp_slot++;
        return 0;
    }
    if (!g_ctx.ready || g_ctx.cpipeline == NULL || g_ctx.cbg == NULL || g_otex == NULL) return 1;
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(g_ctx.device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = wgpuTextureCreateView(g_otex, NULL);
    cad.loadOp = WGPULoadOp_Clear;
    cad.storeOp = WGPUStoreOp_Store;
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_ctx.cpipeline);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_ctx.cbg, 0, NULL);
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_ctx.uq, 0, 6 * 4 * sizeof(float));
    wgpuRenderPassEncoderDraw(rp, 6, 1, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUTexelCopyTextureInfo src = WGPU_TEXEL_COPY_TEXTURE_INFO_INIT;
    src.texture = g_otex;
    src.mipLevel = 0;
    src.origin = (WGPUOrigin3D){ 0, 0, 0 };
    WGPUTexelCopyBufferInfo dst = WGPU_TEXEL_COPY_BUFFER_INFO_INIT;
    dst.buffer = g_orb;
    dst.layout.bytesPerRow = (uint32_t)g_ctx.ow * 4;
    dst.layout.rowsPerImage = (uint32_t)g_ctx.oh;
    WGPUExtent3D extent = { .width = (uint32_t)g_ctx.ow, .height = (uint32_t)g_ctx.oh, .depthOrArrayLayers = 1 };
    wgpuCommandEncoderCopyTextureToBuffer(enc, &src, &dst, &extent);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(g_ctx.queue, 1, &cmd);
    g_map_done = 0;
    WGPUBufferMapCallbackInfo mi = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
    mi.mode = WGPUCallbackMode_AllowSpontaneous;
    mi.callback = on_map_cb;
    wgpuBufferMapAsync(g_orb, WGPUMapMode_Read, 0, (size_t)g_px_len, mi);
    for (int k = 0; k < 1000000 && g_map_done == 0; k++) wgpuInstanceProcessEvents(g_ctx.instance);
    if (g_map_done == 1 && g_px != NULL) {
        const uint8_t *sp = (const uint8_t *)wgpuBufferGetMappedRange(g_orb, 0, (size_t)g_px_len);
        if (sp != NULL) memcpy(g_px, sp, (size_t)g_px_len);
        wgpuBufferUnmap(g_orb);
    }
    return 0;
}

int nh_draw_instances(const float *inst, uint64_t n, int offscreen) {
    if (!g_ctx.ready || n == 0 || inst == NULL || g_ctx.ipipe == NULL || g_ctx.ubg == NULL) return 1;
    nh_gi_ensure();
    uint64_t bytes = n * NH_INST_FLOATS * sizeof(float);
    if (bytes > (uint64_t)NH_MAX_QUADS_VERTS * NH_INST_FLOATS * sizeof(float)) return 1;
    uint32_t i = g_ctx.ib_ix;
    for (int k = 0; k < 200 && !g_ctx.ib_done[i]; k++) wgpuInstanceProcessEvents(g_ctx.instance);
    g_ctx.ib_done[i] = 0;
    g_ctx.ib_ix = (i + 1u) % 3u;
    wgpuQueueWriteBuffer(g_ctx.queue, g_ctx.ibuf[i], 0, inst, (size_t)bytes);

    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(g_ctx.device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = g_ctx.stview;
    cad.loadOp = WGPULoadOp_Clear;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.012f, 0.012f, 0.024f, 1.0f };
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_ctx.ipipe);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_ctx.ubg, 0, NULL);
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_ctx.uq, 0, 6 * 4 * sizeof(float));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 1, g_ctx.ibuf[i], 0, bytes);
    wgpuRenderPassEncoderDraw(rp, 6, (uint32_t)n, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(g_ctx.queue, 1, &cmd);
    WGPUQueueWorkDoneCallbackInfo wi = WGPU_QUEUE_WORK_DONE_CALLBACK_INFO_INIT;
    wi.mode = WGPUCallbackMode_AllowSpontaneous;
    wi.callback = on_work_done_ib;
    wi.userdata1 = (void *)(uintptr_t)i;
    wgpuQueueOnSubmittedWorkDone(g_ctx.queue, wi);
    (void)offscreen;
    return 0;
}


// --- Gamepad polling via IOHIDManager (macOS) ------------------------------
// Elements are classified by usage page/usage (buttons 0x09, axes 0x01/0x30+),
// never by element-type enums. With no controller attached every call returns
// zeros, so keyboard-only behaviour is unchanged and nothing can crash.
#include <IOKit/hid/IOHIDManager.h>

static IOHIDManagerRef g_hid_mgr = NULL;
static IOHIDDeviceRef g_pad = NULL;
static IOHIDElementRef g_pad_axis_elems[4];
static IOHIDElementRef g_pad_btn_elems[64];
static int g_pad_axis_n = 0;
static int g_pad_btn_n = 0;
static long g_hid_poll = 0;

static void hid_scan_elements(void) {
    g_pad_axis_n = 0;
    g_pad_btn_n = 0;
    for (int i = 0; i < 4; i++) g_pad_axis_elems[i] = NULL;
    for (int i = 0; i < 64; i++) g_pad_btn_elems[i] = NULL;
    CFArrayRef elems = IOHIDDeviceCopyMatchingElements(g_pad, NULL, kIOHIDOptionsTypeNone);
    if (elems == NULL) return;
    for (CFIndex e = 0; e < CFArrayGetCount(elems); e++) {
        IOHIDElementRef el = (IOHIDElementRef)CFArrayGetValueAtIndex(elems, e);
        uint32_t page = IOHIDElementGetUsagePage(el);
        uint32_t usage = IOHIDElementGetUsage(el);
        if (page == 0x09 && usage >= 1 && usage <= 64 && g_pad_btn_n < 64) {
            g_pad_btn_elems[g_pad_btn_n++] = (IOHIDElementRef)CFRetain(el);
        } else if (page == 0x01 && usage >= 0x30 && usage <= 0x33 && g_pad_axis_n < 4) {
            g_pad_axis_elems[g_pad_axis_n++] = (IOHIDElementRef)CFRetain(el);
        }
    }
    CFRelease(elems);
}

static void hid_refresh(void) {
    if (g_hid_mgr == NULL) {
        g_hid_mgr = IOHIDManagerCreate(kCFAllocatorDefault, kIOHIDOptionsTypeNone);
        if (g_hid_mgr == NULL) return;
        IOHIDManagerOpen(g_hid_mgr, kIOHIDOptionsTypeNone);
    }
    if ((g_hid_poll++ % 60) != 0 && g_pad != NULL) return;
    CFSetRef devs = IOHIDManagerCopyDevices(g_hid_mgr);
    if (devs == NULL) return;
    static CFStringRef k_page = NULL;
    static CFStringRef k_usage = NULL;
    if (k_page == NULL) {
        k_page = CFStringCreateWithCString(kCFAllocatorDefault, kIOHIDPrimaryUsagePageKey, kCFStringEncodingUTF8);
        k_usage = CFStringCreateWithCString(kCFAllocatorDefault, kIOHIDPrimaryUsageKey, kCFStringEncodingUTF8);
    }
    CFIndex ndev = CFSetGetCount(devs);
    IOHIDDeviceRef *buf = (IOHIDDeviceRef *)malloc((size_t)ndev * sizeof(IOHIDDeviceRef));
    IOHIDDeviceRef found = NULL;
    if (buf != NULL && ndev > 0) {
        CFSetGetValues(devs, (const void **)buf);
        for (CFIndex d = 0; d < ndev && found == NULL; d++) {
            IOHIDDeviceRef dev = buf[d];
            SInt32 page = 0, usage = 0;
            CFTypeRef pp = IOHIDDeviceGetProperty(dev, k_page);
            if (pp != NULL) CFNumberGetValue((CFNumberRef)pp, kCFNumberSInt32Type, &page);
            CFTypeRef pu = IOHIDDeviceGetProperty(dev, k_usage);
            if (pu != NULL) CFNumberGetValue((CFNumberRef)pu, kCFNumberSInt32Type, &usage);
            if (page == 0x01 && (usage == 0x04 || usage == 0x05)) found = dev;
        }
    }
    free(buf);
    if (found != g_pad) {
        if (g_pad != NULL) {
            for (int i = 0; i < g_pad_axis_n; i++) CFRelease(g_pad_axis_elems[i]);
            for (int i = 0; i < g_pad_btn_n; i++) CFRelease(g_pad_btn_elems[i]);
            CFRelease(g_pad);
        }
        g_pad = found != NULL ? (IOHIDDeviceRef)CFRetain(found) : NULL;
        if (g_pad != NULL) hid_scan_elements();
    }
    CFRelease(devs);
}

static float hid_read_axis(IOHIDElementRef el) {
    if (el == NULL) return 0.0f;
    IOHIDValueRef val = NULL;
    if (IOHIDDeviceGetValue(g_pad, el, &val) != kIOReturnSuccess || val == NULL) return 0.0f;
    long long raw = IOHIDValueGetIntegerValue(val);
    CFRelease(val);
    float v = (float)raw / 32768.0f;
    if (v > 1.0f) v = 1.0f;
    if (v < -1.0f) v = -1.0f;
    return v;
}

uint64_t nh_gamepad_buttons(void) {
    hid_refresh();
    if (g_pad == NULL) return 0;
    uint64_t mask = 0;
    for (int i = 0; i < g_pad_btn_n; i++) {
        IOHIDValueRef val = NULL;
        if (IOHIDDeviceGetValue(g_pad, g_pad_btn_elems[i], &val) != kIOReturnSuccess || val == NULL) continue;
        if (IOHIDValueGetIntegerValue(val) != 0) mask |= (1ull << i);
        CFRelease(val);
    }
    return mask;
}

int nh_gamepad_axes(float *out, int n) {
    hid_refresh();
    for (int i = 0; i < n; i++) out[i] = 0.0f;
    if (g_pad == NULL) return 0;
    int wrote = 0;
    for (int i = 0; i < g_pad_axis_n && i < n; i++) {
        out[i] = hid_read_axis(g_pad_axis_elems[i]);
        wrote++;
    }
    return wrote;
}


/// Additive light pass: same instance layout as nh_draw_instances but with an
/// additive blend pipeline, drawn with LoadOp::Load over the existing target.
/// Used for radial glows (atlas tile 7) around entities.
int nh_draw_lights(const float *inst, uint64_t n) {
    if (!g_ctx.ready || n == 0 || inst == NULL || g_ctx.lpipe == NULL || g_ctx.ubg == NULL) return 1;
    nh_gi_ensure();
    uint64_t bytes = n * NH_INST_FLOATS * sizeof(float);
    if (bytes > (uint64_t)NH_MAX_QUADS_VERTS * NH_INST_FLOATS * sizeof(float)) return 1;
    uint32_t i = g_ctx.ib_ix;
    for (int k = 0; k < 200 && !g_ctx.ib_done[i]; k++) wgpuInstanceProcessEvents(g_ctx.instance);
    g_ctx.ib_done[i] = 0;
    g_ctx.ib_ix = (i + 1u) % 3u;
    wgpuQueueWriteBuffer(g_ctx.queue, g_ctx.ibuf[i], 0, inst, (size_t)bytes);

    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder enc = wgpuDeviceCreateCommandEncoder(g_ctx.device, &ced);
    WGPURenderPassColorAttachment cad = WGPU_RENDER_PASS_COLOR_ATTACHMENT_INIT;
    cad.view = g_ctx.ltview;
    cad.loadOp = WGPULoadOp_Clear;
    cad.storeOp = WGPUStoreOp_Store;
    cad.clearValue = (WGPUColor){ 0.0f, 0.0f, 0.0f, 1.0f };
    WGPURenderPassDescriptor rpd = WGPU_RENDER_PASS_DESCRIPTOR_INIT;
    rpd.colorAttachmentCount = 1;
    rpd.colorAttachments = &cad;
    WGPURenderPassEncoder rp = wgpuCommandEncoderBeginRenderPass(enc, &rpd);
    wgpuRenderPassEncoderSetPipeline(rp, g_ctx.lpipe);
    wgpuRenderPassEncoderSetBindGroup(rp, 0, g_ctx.ubg, 0, NULL);
    wgpuRenderPassEncoderSetVertexBuffer(rp, 0, g_ctx.uq, 0, 6 * 4 * sizeof(float));
    wgpuRenderPassEncoderSetVertexBuffer(rp, 1, g_ctx.ibuf[i], 0, bytes);
    wgpuRenderPassEncoderDraw(rp, 6, (uint32_t)n, 0, 0);
    wgpuRenderPassEncoderEnd(rp);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(enc, &cbd);
    wgpuQueueSubmit(g_ctx.queue, 1, &cmd);
    WGPUQueueWorkDoneCallbackInfo wi = WGPU_QUEUE_WORK_DONE_CALLBACK_INFO_INIT;
    wi.mode = WGPUCallbackMode_AllowSpontaneous;
    wi.callback = on_work_done_ib;
    wi.userdata1 = (void *)(uintptr_t)i;
    wgpuQueueOnSubmittedWorkDone(g_ctx.queue, wi);
    return 0;
}

/// Sets the GI ambient floor (0..1); rewrites the shared uniform buffer.
void nh_set_gi(float amb) {
    g_ctx.gi_amb = amb;
    if (!g_ctx.ready || g_ctx.ambbuf == NULL) return;
    float u[4] = { 0.0f, 0.0f, amb, 0.0f };
    wgpuQueueWriteBuffer(g_ctx.queue, g_ctx.ambbuf, 0, u, 16);
}

uint32_t nh_keys(void) { return g_ctx.keys; }
/// No-op on macOS: dual-rumble is a Windows XInput feature. Defined here so the
/// shared Blood bindings (host.blood / package.blood) link on every platform.
void nh_rumble(int ms, float strong, float weak) { (void)ms; (void)strong; (void)weak; }

int nh_should_quit(void) { return g_ctx.quit; }
void nh_shutdown(void) { g_ctx.ready = 0; }
