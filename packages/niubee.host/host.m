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
#include <ApplicationServices/ApplicationServices.h>
#include "render3d_common.h"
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
    NH_KEY_FWD = 1u << 3,
    NH_KEY_BACK = 1u << 4,
    NH_KEY_STRAFE_L = 1u << 5,
    NH_KEY_STRAFE_R = 1u << 6,
    NH_KEY_RELOAD = 1u << 7,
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

// Swallows key events at the responder level. Without a first responder that
// handles keys, NSApplication treats every keystroke (and repeat) as unhandled
// and plays the system alert beep - the "dong per keypress" noise players
// reported. The game reads keys via event monitors, so swallowing here is safe.
@interface NhGameView : NSView
@end
@implementation NhGameView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {}
- (void)keyUp:(NSEvent *)event {}
- (void)flagsChanged:(NSEvent *)event {}
@end

static id g_key_monitor = nil;
static id g_mouse_monitor = nil;

// Pointer lock (FPS feel): while locked the cursor is hidden and raw mouse
// deltas drive the view; unlocked on Tab or when the window resigns key so
// the user always gets their cursor back.
static int g_mouse_locked = 0;

// Mouse look state (FPS input): accumulated screen-space deltas reset on read.
static float g_mouse_dx = 0.0f;
static float g_mouse_dy = 0.0f;
static double g_mouse_px = 0.0;
static double g_mouse_py = 0.0;
static int g_mouse_have_prev = 0;
static uint32_t g_mouse_btns = 0;

static void nh_lock_mouse(void) {
    if (g_mouse_locked) return;
    g_mouse_locked = 1;
    // NOTE: we deliberately do NOT call CGAssociateMouseAndMouseCursorPosition
    // (false): freezing the cursor kills the position-delta path the view uses.
    // Confinement comes from hiding the cursor + warping it to window center
    // every frame (nh_warp_center), which keeps deltas flowing and the cursor
    // inside the window.
    fprintf(stderr, "nh: mouse lock requested (warp confinement)\n");
    CGDisplayHideCursor(kCGDirectMainDisplay);
    g_mouse_have_prev = 0;
}

static void nh_unlock_mouse(const char *why) {
    if (!g_mouse_locked) return;
    g_mouse_locked = 0;
    fprintf(stderr, "nh: mouse unlocked (%s)\n", why);
    CGDisplayShowCursor(kCGDirectMainDisplay);
    g_mouse_have_prev = 0;
}


// Accumulate one cursor-position sample into the look-delta accumulators.
// Called from the per-frame poll (see nh_begin_frame): polling the global
// cursor position is focus/key/monitor-delivery independent, unlike event
// monitors which silently stop delivering in several focus states.
static void nh_accum_location(NSPoint p) {
    if (g_mouse_have_prev) {
        float ddx = (float)(p.x - g_mouse_px);
        float ddy = (float)(p.y - g_mouse_py);
        if (ddx > 200.0f) ddx = 200.0f;
        if (ddx < -200.0f) ddx = -200.0f;
        if (ddy > 200.0f) ddy = 200.0f;
        if (ddy < -200.0f) ddy = -200.0f;
        g_mouse_dx += ddx;
        // mouseLocation is y-up; contract is screen-down-positive.
        g_mouse_dy -= ddy;
    }
    g_mouse_px = p.x;
    g_mouse_py = p.y;
    g_mouse_have_prev = 1;
}

static NSEvent *mouse_monitor(NSEvent *ev) {
    NSEventType t = [ev type];
    if (t == NSEventTypeMouseMoved || t == NSEventTypeLeftMouseDragged ||
        t == NSEventTypeRightMouseDragged || t == NSEventTypeOtherMouseDragged) {
        NSPoint p = [NSEvent mouseLocation];
        if (g_mouse_have_prev) {
            float ddx = (float)(p.x - g_mouse_px);
            float ddy = (float)(p.y - g_mouse_py);
            // Clamp single-event jumps: teleports/warps must never inject
            // huge rotations (safety net on top of baseline syncing).
            if (ddx > 200.0f) ddx = 200.0f;
            if (ddx < -200.0f) ddx = -200.0f;
            if (ddy > 200.0f) ddy = 200.0f;
            if (ddy < -200.0f) ddy = -200.0f;
            g_mouse_dx += ddx;
            // mouseLocation is y-up; sim applies pitch -= mdy, so raw y-up
            // accumulation already yields mouse-up -> look-up. (An earlier
            // normalization here inverted vertical on mac only.)
            // Contract: mdy positive = screen-DOWN. mouseLocation is y-up,
            // so negate here; sim applies pitch -= mdy => mouse-up looks up.
            // (Locked by the cs-sim look-convention unit test.)
            g_mouse_dy -= ddy;
        }
        g_mouse_px = p.x;
        g_mouse_py = p.y;
        g_mouse_have_prev = 1;
    } else if (t == NSEventTypeLeftMouseDown) {
        g_mouse_btns |= 1u;
        nh_lock_mouse();
    } else if (t == NSEventTypeLeftMouseUp) {
        g_mouse_btns &= ~1u;
    } else if (t == NSEventTypeRightMouseDown) {
        g_mouse_btns |= 2u;
    } else if (t == NSEventTypeRightMouseUp) {
        g_mouse_btns &= ~2u;
    }
    return ev;
}

static void on_key(NSEvent *ev, BOOL down) {
    uint16_t code = [ev keyCode];
    switch (code) {
        case 123: if (down) g_ctx.keys |= NH_KEY_LEFT; else g_ctx.keys &= ~NH_KEY_LEFT; break;
        case 124: if (down) g_ctx.keys |= NH_KEY_RIGHT; else g_ctx.keys &= ~NH_KEY_RIGHT; break;
        case 49: if (down) g_ctx.keys |= NH_KEY_JUMP; else g_ctx.keys &= ~NH_KEY_JUMP; break;
        case 13:
            if (down && ([ev modifierFlags] & NSAlternateKeyMask)) {
                // Option+Return: fullscreen toggle (F11 alone is consumed by
                // macOS system shortcuts on default settings).
                fprintf(stderr, "nh: fullscreen toggle (alt-return)\n");
                [g_ctx.window toggleFullScreen:nil];
                g_mouse_have_prev = 0;
            } else if (down) { g_ctx.keys |= NH_KEY_FWD; } else { g_ctx.keys &= ~NH_KEY_FWD; }
            break;
        case 126: if (down) g_ctx.keys |= NH_KEY_FWD; else g_ctx.keys &= ~NH_KEY_FWD; break;
        case 1: case 125: if (down) g_ctx.keys |= NH_KEY_BACK; else g_ctx.keys &= ~NH_KEY_BACK; break;
        case 0: if (down) g_ctx.keys |= NH_KEY_STRAFE_L; else g_ctx.keys &= ~NH_KEY_STRAFE_L; break;
        case 2: if (down) g_ctx.keys |= NH_KEY_STRAFE_R; else g_ctx.keys &= ~NH_KEY_STRAFE_R; break;
        case 15: if (down) g_ctx.keys |= NH_KEY_RELOAD; else g_ctx.keys &= ~NH_KEY_RELOAD; break;
        case 48: if (down) nh_unlock_mouse("tab"); break;
        case 103: if (down) {
            // F11: native fullscreen toggle. The resize notification below
            // reconfigures the swapchain for the new drawable size.
            fprintf(stderr, "nh: F11 fullscreen toggle\n");
            [g_ctx.window toggleFullScreen:nil];
            g_mouse_have_prev = 0;
        } break;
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
                                                   styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable)
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
        g_ctx.window.title = [NSString stringWithUTF8String:title];
        NhGameView *view = [[NhGameView alloc] initWithFrame:rect];
        view.wantsLayer = YES;
        g_ctx.layer = [CAMetalLayer layer];
        g_ctx.layer.device = MTLCreateSystemDefaultDevice();
        g_ctx.layer.pixelFormat = MTLPixelFormatBGRA8Unorm /* match hardcoded pipeline targets; same gamma as mac offscreen */;
        CGFloat scale = [NSScreen mainScreen].backingScaleFactor;
        g_ctx.layer.contentsScale = scale;
        g_ctx.layer.drawableSize = CGSizeMake(rect.size.width * scale, rect.size.height * scale);
        view.layer = g_ctx.layer;
        [g_ctx.window setContentView:view];
        [g_ctx.window makeFirstResponder:view];
        [g_ctx.window center];
        [g_ctx.window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        __block NHCtx *ctxp = &g_ctx;
        // Retain the monitors: addLocalMonitorForEventsMatchingMask returns an
        // object that must be kept alive; dropping it lets ARC free it and the
        // monitor silently stops delivering events (dead input state).
        g_key_monitor = [NSEvent addLocalMonitorForEventsMatchingMask:(NSEventMaskKeyDown | NSEventMaskKeyUp) handler:^NSEvent *(NSEvent *e) {
            key_monitor(e);
            return e;
        }];
        g_mouse_monitor = [NSEvent addLocalMonitorForEventsMatchingMask:(NSEventMaskMouseMoved | NSEventMaskLeftMouseDragged | NSEventMaskRightMouseDragged | NSEventMaskOtherMouseDragged | NSEventMaskLeftMouseDown | NSEventMaskLeftMouseUp | NSEventMaskRightMouseDown | NSEventMaskRightMouseUp) handler:^NSEvent *(NSEvent *e) {
            mouse_monitor(e);
            return e;
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidResizeNotification
                                                          object:g_ctx.window
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            // Fullscreen toggles and manual resizes change the drawable size;
            // drop the configured flag so begin_frame reconfigures the surface
            // at the new dimensions (stale sizes render black/garbage).
            NSView *cv = g_ctx.window.contentView;
            CGFloat sc = g_ctx.layer.contentsScale;
            g_ctx.layer.drawableSize = CGSizeMake(cv.bounds.size.width * sc, cv.bounds.size.height * sc);
            g_ctx.configured = 0;
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowDidResignKeyNotification
                                                          object:g_ctx.window
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            nh_unlock_mouse("resign-key");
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
        // Arc C: install the engine-wide uncaptured-error callback (the v29
        // slot lives on the DEVICE descriptor - see render3d_common.h's
        // section note). ADDITIVE robustness change: Path-A errors that
        // previously aborted the process now log loudly + keep the counter;
        // fail-closed lanes gate on nh3d_error_gen().
        ddesc.uncapturedErrorCallbackInfo.callback = nh3d_device_error_cb;
        // GPU texture compression arc 3 wave W2: request the compression
        // families the ADAPTER supports (O-10a: v29 gates compressed creation
        // on the DEVICE feature bits - a device created without them rejects
        // compressed textures even when the adapter supports them, probe-
        // pinned). Adapter-derived, never unconditional: an adapter lacking
        // ETC2/ASTC requests nothing and keeps today's device creation
        // identical. Also stores the adapter + caches the family bitmask for
        // nh3d_query_compressed_features. See render3d_common.c's W2 section.
        WGPUFeatureName comp_req[3];
        uint32_t comp_n = nh3d_compressed_feature_request(g_ctx.adapter, comp_req);
        if (comp_n > 0u) {
            ddesc.requiredFeatureCount = comp_n;
            ddesc.requiredFeatures = comp_req;
        }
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

// While locked, keep re-centering the cursor so it cannot escape the window
// even if the OS ignores the associate call (belt-and-braces confinement).
static void nh_warp_center(void) {
    if (!g_mouse_locked || g_ctx.window == nil) return;
    NSRect scr = [g_ctx.window convertRectToScreen:[g_ctx.window frame]];
    // On-demand confinement: only intervene when the cursor leaves the window
    // (or strays far from center). Warping every frame fought the OS cursor
    // and polluted the delta stream; free movement inside the window is fine.
    // Confine ONLY on true escape (cursor outside the window rect). An earlier
    // ">80px from center" rule fought fast drags: the warp snapped the cursor
    // back mid-motion so every delivered event read as a zero delta and the
    // view ignored the user entirely (telemetry: 8000 frames of 0.0 during an
    // active drag). Free roaming inside the window keeps deltas flowing.
    NSPoint loc = [NSEvent mouseLocation];
    BOOL outside = loc.x < scr.origin.x || loc.x > scr.origin.x + scr.size.width || loc.y < scr.origin.y || loc.y > scr.origin.y + scr.size.height;
    if (!outside) return;
    // AppKit screen coords are bottom-left origin; CGWarpMouseCursorPosition
    // takes top-left origin coords - feeding it AppKit Y mirrors the warp
    // target vertically and injects a huge constant delta every frame (the
    // "view spins / black sky" bug). Flip Y for the CG call only; the delta
    // baseline stays in AppKit coords because NSEvent mouseLocation is too.
    CGFloat sh = [NSScreen mainScreen].frame.size.height;
    CGPoint c = CGPointMake(NSMidX(scr), NSMidY(scr));
    CGWarpMouseCursorPosition(CGPointMake(c.x, sh - c.y));
    g_mouse_px = c.x;
    g_mouse_py = c.y;
    g_mouse_have_prev = 1;
}

int nh_begin_frame(void) {
    nh_warp_center();
    // Poll the global cursor position every frame while locked (or while the
    // window is key): independent of event-monitor delivery and focus states.
    if (g_mouse_locked || (g_ctx.window != nil && [g_ctx.window isKeyWindow])) {
        nh_accum_location([NSEvent mouseLocation]);
    }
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
    // Arc C: engine-wide uncaptured-error callback (see the windowed init's
    // copy of this note; render3d_common.h documents the mechanism).
    ddesc.uncapturedErrorCallbackInfo.callback = nh3d_device_error_cb;
    // GPU texture compression arc 3 wave W2: adapter-derived compression
    // family requests (the windowed init's copy of this note; O-10a probe-
    // pinned). See render3d_common.c's W2 section.
    WGPUFeatureName comp_req[3];
    uint32_t comp_n = nh3d_compressed_feature_request(g_ctx.adapter, comp_req);
    if (comp_n > 0u) {
        ddesc.requiredFeatureCount = comp_n;
        ddesc.requiredFeatures = comp_req;
    }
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
        [snd setVolume:0.9];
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


/// Arc C seam (post-R155 mipgen consumption): uploads an RGBA8 atlas WITH its
/// full mipmap chain and (re)binds group 0 with tex+sampler - the SIBLING of
/// nh_upload_atlas whose texture carries mipLevelCount = nlevels (level 0 +
/// the generated levels 1..nlevels-1 concatenated, floor-halving dimensions
/// derived host-side; see render3d_common.h's FULL MIPMAP-CHAIN UPLOAD
/// section for the payload shape + validation battery). The core lives in
/// render3d_common.c (ONE implementation for all three hosts - the abort-
/// prone alignment/subresource logic is NOT replicated per host); this
/// wrapper is the mechanical g_ctx plumbing only. SAMPLER: the default is
/// IDENTICAL to nh_upload_atlas's (LINEAR/LINEAR, INIT defaults -> the
/// mipmapFilter sentinel resolves Nearest) - sampler application stays the
/// part-13 setter family's job (nh3d_set_atlas_sampler_3d builds the
/// (minFilter, mipmapFilter) pair from the raw glTF enums; the mipmapFilter
/// only becomes meaningful once levels exist, which is this entry's whole
/// contribution). LIFECYCLE: mirrors nh_upload_atlas EXACTLY (the old
/// atex/aview/asamp/ubg are NOT released - live bind groups may still capture
/// the old view until a rebuild-forcing setter recaptures; the deferred-
/// cleanup safety profile is the sibling's, by construction). ORDERING: like
/// nh_upload_atlas, this entry replaces the atlas view WITHOUT triggering a
/// 3D-lane bind-group rebuild - consumers order a rebuild-forcing setter
/// (nh3d_set_atlas_sampler_3d or a slot set) after the upload (the demo's
/// documented discipline). Same g_ctx fill shape as the R96 wrappers (the
/// per-host field audit - R102: this mac context carries ow/oh, cast to u32).
/// Returns 1 when the texture bind group is ready, 0 on refusal/failure.
int nh_upload_atlas_mips(const uint8_t *px, size_t px_len, uint32_t w, uint32_t h, uint32_t nlevels) {
    if (!g_ctx.ready || px == NULL || w == 0 || h == 0 || nlevels == 0) return 0;
    Nh3dHost hh;
    hh.device = g_ctx.device;
    hh.queue = g_ctx.queue;
    hh.scene_view = g_ctx.stview;
    hh.light_view = g_ctx.ltview;
    hh.atlas_view = g_ctx.aview;
    hh.sampler = g_ctx.asamp;
    hh.width = (uint32_t)g_ctx.ow;
    hh.height = (uint32_t)g_ctx.oh;
    WGPUTexture ntex = NULL;
    WGPUTextureView nview = NULL;
    if (!nh3d_upload_atlas_chain(&hh, px, (uint64_t)px_len, w, h, nlevels, &ntex, &nview)) return 0;
    g_ctx.atex = ntex;
    g_ctx.aview = nview;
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

// ---- 3D mesh pipeline: shared core (render3d_common.c) ----
int nh_draw_mesh_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                    const float *view_proj, const float *light, float ambient, int clear_first) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_draw_mesh(&h, verts, nv, idx, ni, view_proj, light, ambient, clear_first);
}

// Arc C part 12: the GPU TANGENT-lane draw entry (stride-48 stream from
// runtime/mesh3d.blood's mesh_flatten_tan; split-when-inert routing - see
// render3d_common.h's ARC-C-PART-12 section). Same g_ctx fill shape as the
// R96 wrappers (the per-host field audit - R102: mac/linux ow/oh CAST, win
// client_w/client_h NO cast). ADDITIVE ONLY - no existing symbol changes.
int nh_draw_mesh_tan_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                        const float *view_proj, const float *light, float ambient, int clear_first) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_draw_mesh_tan(&h, verts, nv, idx, ni, view_proj, light, ambient, clear_first);
}

// Arc C part 12: the NRM SCALE setter (glTF normalTexture.scale; DEFAULT 1.0 =
// the spec default; consumed by fs_mesh_pbr_tbn via MatU.pad2). Same g_ctx
// fill shape + validation convention as nh3d_set_material_occ_strength_3d.
int nh3d_set_material_nrm_scale_3d(float scale) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_nrm_scale(&h, scale);
}

// Arc C part 14: the GPU MULTI-UV-lane draw entry (stride-60 stream from
// runtime/mesh3d.blood's mesh_flatten_uv1; split-when-inert routing + the
// refuse-on-requested-but-failed activation - see render3d_common.h's
// ARC-C-PART-14 section). Same g_ctx fill shape as the R96 wrappers (the
// per-host field audit - R102: mac/linux ow/oh CAST, win client_w/client_h NO
// cast). ADDITIVE ONLY - no existing symbol changes.
int nh_draw_mesh_uv1_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                        const float *view_proj, const float *light, float ambient, int clear_first) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_draw_mesh_uv1(&h, verts, nv, idx, ni, view_proj, light, ambient, clear_first);
}

// Arc C part 14: the per-slot-kind UV1 ROUTING setter (glTF texCoord == 1
// routing; kinds 0/2/3 accepted; kind 1 (NRM) accepted since Arc C part 15 -
// the composed tan+uv1 variant lifted the deferral). Pure module state (per-
// draw UvcU upload contents - no bind-group rebuild). Same g_ctx fill shape +
// validation convention as nh3d_set_material_nrm_scale_3d.
int nh3d_set_slot_uv1_3d(int kind, int on) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_slot_uv1(&h, kind, on);
}

// Arc C part 16: the base-color texCoord routing setter wrapper (the R102
// field audit: mac ow/oh CAST to u32 - the sibling shape verbatim).
int nh3d_set_material_base_tex_uv1_3d(int on) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_base_tex_uv1(&h, on);
}

// Arc C deepening part 22 (W3 closure): the base-texture-presence setter wrapper
// for the texCoord-0 third state (the sibling shape verbatim; the R102 field
// audit: mac ow/oh CAST to u32).
int nh3d_set_material_base_tex0_3d(int on) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_base_tex0(&h, on);
}

// ---- U2 route B signed-off depth lane (round 96): Blood-facing wrappers ----
// Same g_ctx fill shape as nh_draw_mesh_3d above; the sign-off contract lives
// in render3d_common.h. ADDITIVE ONLY - no existing symbol changes.

/// Signed-off depth capability probe (bit0 = depth-stencil path live; 0 =
/// unavailable, fail closed). Returns 0 before offscreen/window init.
int nh3d_depth_probe(void) {
    if (!g_ctx.ready) return 0;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_depth_caps(&h);
}

/// Signed-off batched depth-tested mesh-list draw (see render3d_common.h).
/// Returns 0 when all meshes drew, 1 on first failure or unready host.
int nh3d_draw_mesh_list_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                           const uint64_t *vert_off, const uint64_t *vert_n,
                           const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                           const float *view_proj, const float *light, float ambient, int clear_first) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_draw_mesh_list(&h, verts, nv, idx, ni, vert_off, vert_n,
                               idx_off, idx_n, nmesh, view_proj, light, ambient, clear_first);
}

/// U2 sampleable-depth sign-off, round 98: depth-sampling pass into the scene
/// target (see render3d_common.h nh3d_depth_sample). Returns 0 on success,
/// 1 on failure or unready host. Same g_ctx fill shape as the R96 wrappers.
int nh3d_depth_sample_3d(void) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_depth_sample(&h);
}

/// U2 depth-readback sign-off, round 99: exact f32 depth copy-readback (see
/// render3d_common.h nh3d_depth_readback). Returns the number of samples
/// written (>0) on success, 0 on failure/refusal (fail closed). Same g_ctx
/// fill shape as the R96/R98 wrappers.
int nh3d_depth_readback_3d(float *out, uint64_t max_samples) {
    if (!g_ctx.ready) return 0;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_depth_readback(&h, out, max_samples);
}

// ---- U2 GPU shadow map (round 100): Blood-facing wrappers ------------------
// Same g_ctx fill shape as the R96-R99 wrappers; the sign-off contract lives
// in render3d_common.h. ADDITIVE ONLY - no existing symbol changes.

/// Round 100 shadow-map capability rides on nh3d_depth_probe's bit3 (the
/// probe lazily creates the light-POV target best-effort); there is no
/// separate probe entry. Renders the SAME mesh-list streams from the
/// documented light POV into the independent 512x512 shadow depth target
/// (see render3d_common.h nh3d_shadow_render). Returns 0 when all meshes
/// rendered, 1 on first failure or unready host.
int nh3d_shadow_render_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                          const uint64_t *vert_off, const uint64_t *vert_n,
                          const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                          int clear_first) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_render(&h, verts, nv, idx, ni, vert_off, vert_n,
                              idx_off, idx_n, nmesh, clear_first);
}

/// Round 100: exact f32 light-space depth readback of the SHADOW texture (see
/// render3d_common.h nh3d_shadow_readback). Returns the number of samples
/// written (>0) on success, 0 on failure/refusal (fail closed). Same g_ctx
/// fill shape as the R96-R99 wrappers.
int nh3d_shadow_readback_3d(float *out, uint64_t max_samples) {
    if (!g_ctx.ready) return 0;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_readback(&h, out, max_samples);
}

/// Round 100 Phase B: comparison-sampling shadow visualization pass (see
/// render3d_common.h nh3d_shadow_viz). Renders one screen-space quad per
/// world-space probe at the probe's main-view screen position; each fragment
/// samples the shadow texture via textureSampleCompare (Less + documented
/// light-ward bias) and writes the shadow factor as grayscale into the scene
/// target. Returns 0 on success, 1 on failure or unready host. Same g_ctx
/// fill shape as the R96-R99 wrappers.
int nh3d_shadow_viz_3d(const float *probes, uint64_t nprobes, const float *view_proj) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_viz(&h, probes, nprobes, view_proj);
}

// ---- Shadow light/volume configurability (post-round-100 follow-up) --------
// Same g_ctx fill shape as the R96-R100 wrappers above; the sign-off contract
// lives in render3d_common.h (nh3d_shadow_set_light / nh3d_shadow_set_volume).
// ADDITIVE ONLY - no existing symbol changes. Parameter names avoid the
// windows.h near/far macros (z_near/z_far) so the mirrored win/linux copies
// stay textually identical.

/// Post-round-100: configure the SHADOW light direction (module state; the
/// shading light stays PER-DRAW via the draw entries' `light` parameter -
/// callers wanting consistent shadows pass the same direction to both). Any
/// nonzero direction toward the light, normalized C-side; a successful set
/// clears the shadow target to all-lit when the resources are live (documented
/// invalidation policy). Returns 0 on success, 1 on refusal (unready host,
/// NULL/zero-length/non-finite direction) or post-update clear failure.
int nh3d_shadow_set_light_3d(const float *dir) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_set_light(&h, dir);
}

/// Post-round-100: configure the ORTHOGRAPHIC light volume (explicit
/// parameters - predictability over auto-fit; see render3d_common.h).
/// half_extent > 0, z_near >= 0, z_far > z_near; defaults (8/8/40) apply
/// until called. Same invalidation policy as nh3d_shadow_set_light_3d (clear
/// to all-lit on success). Returns 0 on success, 1 on refusal (unready host,
/// invalid parameters) or post-update clear failure.
int nh3d_shadow_set_volume_3d(float half_extent, float z_near, float z_far) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_set_volume(&h, half_extent, z_near, z_far);
}

/// Round 102 core-mediated depth-consuming post-FX: depth-based fog (see
/// render3d_common.h nh3d_postfx_depth_fog). Samples the scene depth texture,
/// linearizes each fragment's stored depth to view distance, and blends the
/// scene color toward `fog_rgb` by the documented linear-ramp factor into the
/// scene target (premultiplied blend; loadOp=Load). Returns 0 on success, 1 on
/// refusal or unready host. Same g_ctx fill shape as the R96-R100 wrappers.
/// Parameter names avoid the windows.h near/far macros so the mirrored win/linux
/// copies stay textually identical.
int nh3d_postfx_depth_fog_3d(float density, float fog_z_near, float fog_z_far,
                             float proj_z_near, float proj_z_far,
                             const float *fog_rgb) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_postfx_depth_fog(&h, density, fog_z_near, fog_z_far,
                                 proj_z_near, proj_z_far, fog_rgb);
}

// ---- U2 PCF soft shadows (round 103) ----------------------------------------
// Same g_ctx fill shape as the R96-R102 wrappers above; the sign-off contract
// lives in render3d_common.h (nh3d_shadow_set_pcf / nh3d_shadow_viz_pcf).
// ADDITIVE ONLY - no existing symbol changes. Parameter names avoid the
// windows.h macro namespace (the z_near/z_far lesson) so the mirrored
// win/linux copies stay textually identical. FIELD-NAME NOTE (the round-102
// lesson): this host's context carries the offscreen/window size as ow/oh
// (int) - verified against THIS file's NHCtx struct; the Windows context
// uses client_w/client_h instead and its copy reflects that.

/// Round 103: PCF soft-shadow state knob (module state; DEFAULT OFF = the
/// binary pipeline everywhere, byte-identical). enabled: 0 = off, 1 = on
/// (other values refused); radius: texel units in [0, 2], finite, rounded
/// half-up C-side (effective kernel (2*round(radius)+1)^2). A successful set
/// needs NO GPU work and NO invalidation clear (PCF changes how the shadow map
/// is CONSUMED, not its contents). Returns 0 on success, 1 on refusal
/// (unready host, invalid parameters).
int nh3d_shadow_set_pcf_3d(int enabled, float radius) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_set_pcf(&h, enabled, radius);
}

/// Round 103: PCF shadow visualization (measurement/debug lane): mirrors
/// nh3d_shadow_viz_3d's probe contract but writes the SOFT factor (box average
/// of the binary textureSampleCompare results over the clamped (2r+1)^2 texel
/// neighborhood) as grayscale - penumbra probes read strictly intermediate
/// bytes where the binary pass reads 0/255. `radius` is PER-CALL (finite,
/// [0, 2], rounded half-up C-side), independent of the nh3d_shadow_set_pcf_3d
/// state. Returns 0 on success, 1 on failure or unready host.
int nh3d_shadow_viz_pcf_3d(const float *probes, uint64_t nprobes, const float *view_proj, float radius) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_viz_pcf(&h, probes, nprobes, view_proj, radius);
}

// ---- U2 GPU-lane PBR (round 107): Blood-facing wrappers ---------------------
// Same g_ctx fill shape as the R96-R104 wrappers (width/height from THIS
// file's NHCtx ow/oh - verified against the struct, NOT a mechanical copy:
// the Windows context uses client_w/client_h instead); the sign-off contract
// lives in render3d_common.h's PBR section. ADDITIVE ONLY - no existing
// symbol changes.

/// Round 107: configure the GPU-lane MATERIAL parameters (module state;
/// defaults white/m=0/r=1 - byte-identical until called; consumed by the PBR
/// pipeline variant only). albedo accepts ANY finite value (pass-through,
/// mirroring mat_set_albedo); metallic/roughness accept any FINITE value and
/// are CLAMPED to [0,1] in the shader exactly like pbr_shade (:121-122 -
/// documented deviation from the refuse-out-of-domain convention: the parity
/// target's contract IS the clamp). NO invalidation clear (consumption, not
/// contents). Returns 0 on success, 1 on refusal (unready host, non-finite
/// component).
int nh3d_set_material_3d(float ar, float ag, float ab, float metallic, float roughness) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material(&h, ar, ag, ab, metallic, roughness);
}

/// Round 112: configure the GPU-lane EMISSION triplet (module state; DEFAULTS
/// ZERO - byte-inert until called; closes the R108 PBR-arc residual by exposing
/// mat_shade_pbr:199's "+emission convention" GPU-side). Consumed by the PBR
/// pipeline variant only. DOMAIN (mirrors the CPU contract EXACTLY): ANY finite
/// value accepted - PASS-THROUGH with NO clamp (material.blood:199 adds the raw
/// f32 fields verbatim; negative/>1 shade verbatim, the UNORM store clamps -
/// DIFFERENT from metallic/roughness, which pbr_shade:121-122 clamps). Sibling
/// entry (additive-only discipline - no existing signature changes). NO
/// invalidation clear (consumption, not contents). Returns 0 on success, 1 on
/// refusal (unready host, non-finite component). Same g_ctx fill shape as the
/// round-107 wrappers above (FIELD-NAME NOTE, the round-102 lesson: this mac
/// context carries ow/oh, cast to u32 - the Windows context uses client_w/
/// client_h instead); the sign-off contract lives in render3d_common.h's PBR
/// section. ADDITIVE ONLY - no existing symbol changes.
int nh3d_set_material_emission_3d(float er, float eg, float eb) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_emission(&h, er, eg, eb);
}

/// Round 107: the GPU-lane PBR opt-in knob (module state; DEFAULT OFF = the
/// round-100..104 Lambert+shadow pipeline everywhere, byte-identical). enabled:
/// 0 = off, 1 = on (other values refused); while ON the PBR pipeline variant
/// supersedes the PCF variant (documented precedence). A successful set needs
/// NO GPU work and NO invalidation clear. Returns 0 on success, 1 on refusal
/// (unready host, enabled outside {0,1}).
int nh3d_set_material_pbr_3d(int enabled) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_pbr(&h, enabled);
}

/// Round-134: the KHR_materials_unlit flag setter (module state; DEFAULT OFF =
/// byte-inert). Sibling entry (additive-only discipline - the R112 emission-
/// setter precedent). CONSUMED BY BOTH main-pipeline fragment stages: fs_mesh
/// bypasses the lighting term AND the shadow modulation when ON (out =
/// albedo-factor x texel + emission - the sw3d lane's unlit semantics);
/// fs_mesh_pbr returns base + emission directly. enabled: 0 = off, 1 = on
/// (other values refused - the nh3d_set_material_pbr convention). NO
/// invalidation clear (consumption, not contents). Returns 0 on success, 1 on
/// refusal (unready host, out-of-domain enabled). Same g_ctx fill shape as the
/// round-107 wrappers above (FIELD-NAME NOTE, the round-102 lesson: this mac
/// context carries ow/oh, cast to u32 - the Windows context uses client_w/
/// client_h instead); the sign-off contract lives in render3d_common.h's
/// ROUND-134 section. ADDITIVE ONLY - no existing symbol changes.
int nh3d_set_material_unlit_3d(int enabled) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_unlit(&h, enabled);
}

/// Round-135: the GPU-lane albedo ALPHA factor setter (module state; DEFAULT
/// 1.0 = byte-inert). Sibling entry (additive-only discipline - the R112
/// emission / R134 unlit setter precedents). CONSUMPTION: alpha < 1.0 routes
/// the binary-default-stage draws through the transparent pipeline variant
/// (src-over blend + depth-write OFF); the effective coverage composes
/// clamp(alpha x texel_alpha, 0, 1) per fragment (the sw3d lane's ea). Any
/// finite value accepted (out-of-domain clamps fail-safe in the shader);
/// non-finite refuses closed. NO invalidation clear (consumption, not
/// contents). Returns 0 on success, 1 on refusal (unready host, non-finite
/// alpha). Same g_ctx fill shape as the round-107 wrappers above (FIELD-NAME
/// NOTE, the round-102 lesson: this mac context carries ow/oh, cast to u32 -
/// the Windows context uses client_w/client_h instead); the sign-off contract
/// lives in render3d_common.h's ROUND-135 section. ADDITIVE ONLY - no
/// existing symbol changes.
int nh3d_set_material_alpha_3d(float alpha) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_alpha(&h, alpha);
}

// Arc C part 11: the GPU-lane OCCLUSION STRENGTH setter (module state; DEFAULT
// 1.0 = the glTF spec default AND the byte-neutral value with the white-default
// OCC texture). Sibling entry (additive-only discipline - the R134/R135 setter
// precedents). DOMAIN (mirrors the sw3d lane's contract EXACTLY): ANY FINITE
// value accepted - PASS-THROUGH with NO clamp (the sw3d lane applies strength
// verbatim in ao = 1 + (texel.r/255 - 1) * strength). NON-FINITE refuses
// closed. NO invalidation clear (consumption, not contents). Same g_ctx fill
// shape as the R96 wrappers (the per-host field audit: this host's width/
// height source - R102). Returns 0 on success, 1 on refusal.
int nh3d_set_material_occ_strength_3d(float strength) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_occ_strength(&h, strength);
}

// Arc C part 11: the GPU-lane SLOT-TEXTURE setter (per-kind user texture
// REPLACES the white default; kind mirrors the runtime GLTF_SLOT_* numbering -
// 0 = MR, 2 = OCC, 3 = EMI; 1 = NRM REFUSES CLOSED - the tangent prerequisite
// deferral pinned at the API surface). The int-domain dimension guard runs
// BEFORE the u32 cast (negative/zero refuse closed here; the core re-validates
// independently - defense in depth). Pixels are RGBA8 row-major top-row-first
// (the GltfTex.rgba convention). Lifecycle: rollback-safe (the old state
// survives any failure byte-identically); the upload aligns bytesPerRow
// structurally (the P0 errrow abort class). Same g_ctx fill shape as the R96
// wrappers (the per-host field audit - R102). Returns 0 on success, 1 on
// refusal/failure.
int nh3d_set_slot_texture_3d(int kind, const uint8_t *px, int w, int h) {
    if (!g_ctx.ready) return 1;
    if (w <= 0 || h <= 0) return 1;
    nh_gi_ensure();
    Nh3dHost hh;
    hh.device = g_ctx.device;
    hh.queue = g_ctx.queue;
    hh.scene_view = g_ctx.stview;
    hh.light_view = g_ctx.ltview;
    hh.atlas_view = g_ctx.aview;
    hh.sampler = g_ctx.asamp;
    hh.width = (uint32_t)g_ctx.ow;
    hh.height = (uint32_t)g_ctx.oh;
    return nh3d_set_slot_texture(&hh, kind, px, (uint32_t)w, (uint32_t)h);
}

// Arc C/A seam (post-R156 hostmip, SECOND consumer): the SLOT-LANE FULL
// mipmap-chain setter (per-kind; the sibling of nh3d_set_slot_texture_3d
// whose texture carries mipLevelCount = nlevels - level 0 + the generated
// levels 1..nlevels-1 CONCATENATED in `px`, the SAME payload shape as
// nh_upload_atlas_mips; per-level dimensions derived host-side by floor-
// halving). The upload core lives ONCE in render3d_common.c
// (nh3d_set_slot_texture_chain -> nh3d_upload_atlas_chain reuse); this
// wrapper is the mechanical g_ctx plumbing only. The part-13 slot sampler
// pair's mipmapFilter becomes MEANINGFUL on the slot bindings once levels
// exist (inert on the single-level textures nh3d_set_slot_texture_3d
// uploads). LIFECYCLE: rollback-safe (the old state survives any failure
// byte-identically; a stale view can never survive into a draw). The int-
// domain dimension guard runs BEFORE the u32 cast (negative/zero refuse
// closed here; the core re-validates independently - defense in depth).
// Same g_ctx fill shape as the R96 wrappers (the per-host field audit -
// R102: this mac context carries ow/oh, cast to u32). Returns 0 on success,
// 1 on refusal/failure. See render3d_common.h's SLOT-LANE FULL MIPMAP-CHAIN
// UPLOAD section.
int nh3d_set_slot_texture_mips_3d(int kind, const uint8_t *px, size_t px_len, int w, int h, int nlevels) {
    if (!g_ctx.ready) return 1;
    if (w <= 0 || h <= 0 || nlevels <= 0) return 1;
    nh_gi_ensure();
    Nh3dHost hh;
    hh.device = g_ctx.device;
    hh.queue = g_ctx.queue;
    hh.scene_view = g_ctx.stview;
    hh.light_view = g_ctx.ltview;
    hh.atlas_view = g_ctx.aview;
    hh.sampler = g_ctx.asamp;
    hh.width = (uint32_t)g_ctx.ow;
    hh.height = (uint32_t)g_ctx.oh;
    return nh3d_set_slot_texture_chain(&hh, kind, px, (uint64_t)px_len, (uint32_t)w, (uint32_t)h, (uint32_t)nlevels);
}

// Arc C part 11: the GPU-lane SLOT-TEXTURE clear setter (restore the white
// default for one kind; idempotent - clearing an already-default kind is rc 0
// with NO work). Same KIND encoding + validation as nh3d_set_slot_texture_3d.
// Same g_ctx fill shape as the R96 wrappers (the per-host field audit - R102).
// Returns 0 on success, 1 on refusal/failure.
int nh3d_clear_slot_texture_3d(int kind) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_clear_slot_texture(&h, kind);
}

// GPU texture compression arc 3 wave W2: standalone compressed-upload PROBE
// (r223 spec section 6.3). fmt = the Vulkan format enum from the KTX2 parser
// (runtime/ktx2_decode.blood's pinned table; the D1 subset is 145/146/149/
// 150/157/158/171/172). px carries the level-image bytes (the parser's data
// region - scheme 0 raw body or scheme 2 inflated region); lvl_off/lvl_len
// are the per-level byte ranges into it (off_n/len_len their array lengths -
// the C side refuses arrays shorter than nlevels BEFORE any indexing).
// SEMANTICS: self-contained PROBE - the texture is created, uploaded, polled
// and RELEASED here (proving the GPU path for this format on this machine);
// consumption goes through nh3d_set_slot_texture_compressed_3d (which keeps
// and binds the texture). Returns a TC_* code (0 = success; texcomp_common.h).
int nh3d_upload_compressed_3d(int fmt, const uint8_t *px, uint64_t px_len, int w, int h, int nlevels,
                              const uint64_t *lvl_off, uint64_t off_n,
                              const uint64_t *lvl_len, uint64_t len_len) {
    if (!g_ctx.ready) return TC_E_ARGS;
    if (fmt < 0 || w <= 0 || h <= 0 || nlevels <= 0) return TC_E_ARGS;
    if (off_n < (uint64_t)nlevels || len_len < (uint64_t)nlevels) return TC_E_ARGS;
    nh_gi_ensure();
    Nh3dHost hh;
    hh.device = g_ctx.device;
    hh.queue = g_ctx.queue;
    hh.scene_view = g_ctx.stview;
    hh.light_view = g_ctx.ltview;
    hh.atlas_view = g_ctx.aview;
    hh.sampler = g_ctx.asamp;
    hh.width = (uint32_t)g_ctx.ow;
    hh.height = (uint32_t)g_ctx.oh;
    WGPUTexture tex = NULL;
    WGPUTextureView view = NULL;
    int rc = nh3d_upload_compressed(&hh, (uint32_t)fmt, px, px_len,
                                    (uint32_t)w, (uint32_t)h, (uint32_t)nlevels,
                                    lvl_off, lvl_len, &tex, &view);
    if (rc == TC_OK) {
        // Probe semantics: the upload proved the path; release (the slot
        // sibling is the consumption entry).
        wgpuTextureDestroy(tex);
        wgpuTextureRelease(tex);
        wgpuTextureViewRelease(view);
    }
    return rc;
}

// GPU texture compression arc 3 wave W2: the SLOT-LANE compressed setter
// (per-kind sibling of nh3d_set_slot_texture_mips_3d whose texture carries
// COMPRESSED blocks instead of RGBA8). Same KIND encoding + lifecycle
// (rollback-safe; the old state survives any failure byte-identically). The
// upload core + lifecycle live ONCE in render3d_common.c (the R156 one-
// implementation-for-all-three-hosts discipline); this wrapper is the
// mechanical g_ctx plumbing only. Returns a TC_* code (0 = success).
int nh3d_set_slot_texture_compressed_3d(int kind, int fmt, const uint8_t *px, uint64_t px_len,
                                        int w, int h, int nlevels,
                                        const uint64_t *lvl_off, uint64_t off_n,
                                        const uint64_t *lvl_len, uint64_t len_len) {
    if (!g_ctx.ready) return TC_E_ARGS;
    if (kind < 0 || kind > 3) return TC_E_ARGS;
    if (fmt < 0 || w <= 0 || h <= 0 || nlevels <= 0) return TC_E_ARGS;
    if (off_n < (uint64_t)nlevels || len_len < (uint64_t)nlevels) return TC_E_ARGS;
    nh_gi_ensure();
    Nh3dHost hh;
    hh.device = g_ctx.device;
    hh.queue = g_ctx.queue;
    hh.scene_view = g_ctx.stview;
    hh.light_view = g_ctx.ltview;
    hh.atlas_view = g_ctx.aview;
    hh.sampler = g_ctx.asamp;
    hh.width = (uint32_t)g_ctx.ow;
    hh.height = (uint32_t)g_ctx.oh;
    return nh3d_set_slot_texture_compressed(&hh, kind, (uint32_t)fmt, px, px_len,
                                            (uint32_t)w, (uint32_t)h, (uint32_t)nlevels,
                                            lvl_off, lvl_len);
}

// Arc C part 13: the GPU-lane ATLAS-SAMPLER setter (module state; the user
// sampler REPLACES the host's shared sampler at binding 2 of every mesh-lane-
// family group). Sibling entry (additive-only discipline - the R134/R135/
// part-11 setter precedents; nh3d_set_slot_texture's signature does NOT grow).
// ENUMS: the raw glTF sampler values (GltfTex.wrap_s/wrap_t/min_filter/
// mag_filter pass VERBATIM; unknown fail safe to the CPU arm's conventions at
// the core's mapping helpers). CONSUMPTION: the atlas texel's wrap/filter on
// fs_mesh/fs_mesh_alpha/fs_mesh_pbr/fs_mesh_pbr_tbn (and the PCF/cascade/skin
// lanes' atlas captures). LIFECYCLE: rollback-safe (the old state survives any
// failure byte-identically); the replaced OVERRIDE sampler releases AFTER the
// groups swapped (the host-owned default is NEVER released). Same g_ctx fill
// shape as the R96 wrappers (the per-host field audit - R102: this mac context
// carries ow/oh, cast to u32). Returns 0 on success, 1 on refusal/failure.
// See render3d_common.h's ARC-C-PART-13 section.
int nh3d_set_atlas_sampler_3d(int wrap_s, int wrap_t, int min_filter, int mag_filter) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_atlas_sampler(&h, wrap_s, wrap_t, min_filter, mag_filter);
}

// Arc C part 13: the GPU-lane ATLAS-SAMPLER clear setter (restore the host's
// shared sampler; idempotent - clearing the already-default state is rc 0 with
// NO work). Same g_ctx fill shape as the R96 wrappers (R102 field audit).
// Returns 0 on success, 1 on refusal/failure.
int nh3d_clear_atlas_sampler_3d(void) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_clear_atlas_sampler(&h);
}

// Arc C part 13: the GPU-lane SLOT-SAMPLER setter (per-kind user sampler
// REPLACES the host's shared sampler at the kind's slot-sampler binding).
// KIND mirrors the runtime GLTF_SLOT_* numbering EXACTLY (0 = MR, 1 = NRM,
// 2 = OCC, 3 = EMI; anything else refuses closed). The sampler lifecycle is
// INDEPENDENT of the pixel lifecycle (a sampler change never re-uploads
// pixels). Same g_ctx fill shape as the R96 wrappers (R102 field audit).
// Returns 0 on success, 1 on refusal/failure.
int nh3d_set_slot_sampler_3d(int kind, int wrap_s, int wrap_t, int min_filter, int mag_filter) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_slot_sampler(&h, kind, wrap_s, wrap_t, min_filter, mag_filter);
}

// Arc C part 13: the GPU-lane SLOT-SAMPLER clear setter (restore the host's
// shared sampler for one kind; idempotent). Same KIND encoding + validation as
// nh3d_set_slot_sampler_3d. Same g_ctx fill shape (R102 field audit).
// Returns 0 on success, 1 on refusal/failure.
int nh3d_clear_slot_sampler_3d(int kind) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_clear_slot_sampler(&h, kind);
}

/// PART 10 (Arc C deepening part 10): the SKINNING-lane TEXTURE gate setter
/// (module state; DEFAULT OFF = byte-inert). Sibling entry (additive-only
/// discipline - the R112 emission / R134 unlit / R135 alpha setter precedents).
/// CONSUMPTION: ON makes fs_skin multiply the skin-render call's albedo factor
/// by the SHARED atlas texel at the skinned vertex's uv (the mesh lane's R134
/// material composition's texture term); OFF (the DEFAULT) keeps the flat-
/// factor path byte-identical to the pre-part-10 stage (the neutrality
/// mechanism - the skinning lane never sampled a texture before this arc). The
/// emission/unlit terms are NOT gated here - they ride the engine's SHARED
/// MatU module state (nh3d_set_material_emission / _unlit span both lanes).
/// `enabled`: 0 = off, 1 = on (other values refused - the nh3d_set_material_pbr
/// convention). NO invalidation clear (consumption, not contents). Returns 0 on
/// success, 1 on refusal (unready host, out-of-domain enabled). Same g_ctx fill
/// shape as the round-107 wrappers above (FIELD-NAME NOTE, the round-102
/// lesson: this mac context carries ow/oh, cast to u32 - the Windows context
/// uses client_w/client_h instead); the sign-off contract lives in
/// render3d_common.h's PART-10 section. ADDITIVE ONLY - no existing symbol
/// changes.
int nh3d_set_skin_texture_3d(int enabled) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_skin_texture(&h, enabled);
}

/// Arc C deepening part 33 (slot-consumption shading-model feature on the
/// deferred lanes): the SKINNING-lane EMI-slot CONSUMPTION gate setter wrapper
/// (module state; DEFAULT OFF = byte-inert). Same g_ctx fill shape as the
/// nh3d_set_skin_texture_3d wrapper above (FIELD-NAME NOTE, the round-102
/// lesson: this mac context carries ow/oh, cast to u32 - the Windows context
/// uses client_w/client_h instead). `enabled`: 0 = off, 1 = on (other values
/// refused - the nh3d_set_material_pbr convention). NO invalidation clear
/// (consumption, not contents). Returns 0 on success, 1 on refusal (unready
/// host, out-of-domain enabled). The sign-off contract lives in
/// render3d_common.h's part-33 section. ADDITIVE ONLY - no existing symbol
/// changes.
int nh3d_set_skin_emi_slot_3d(int enabled) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_skin_emi_slot(&h, enabled);
}

// ---- Arc C: user-editable fragment shaders ----------------------------------
// Same g_ctx fill shape as the R96-R112 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson: this mac context carries ow/oh (int) - verified against
// THIS file's NHCtx struct; the Windows context uses client_w/client_h and
// its copy reflects that). ADDITIVE ONLY - no existing symbol changes. The
// sign-off contracts live in render3d_common.h's Arc C section (conventions
// table + the Phase-0-based failure contract).

/// Arc C: register/replace the user FRAGMENT WGSL source (module state; CPU-
/// side only - NO GPU work, NO compile here; the compile is lazy at the first
/// draw with the knob ON and GATED on the engine-wide error counter, failing
/// the DRAW closed on any validation error). `src`/`len`: the source bytes
/// (non-empty, <= NH3D_USER_SHADER_MAX = 65536, UTF-8 text; the length form
/// is authoritative). FAIL-CLOSED: NULL/unready host, NULL src, empty or
/// over-cap source -> rc 1 with NO state mutation (the previous registration
/// stays intact). On success the old source + its compiled variant are
/// replaced/released and the compile latch resets. Returns 0 on success, 1 on
/// refusal.
int nh3d_set_user_shader_3d(const uint8_t *src, uint64_t len) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_user_shader(&h, (const char *)src, len);
}

/// Arc C: the user-fragment opt-in knob (module state; DEFAULT OFF = the
/// built-in variants everywhere, byte-identical). enabled: 0 = off, 1 = on
/// (other values refused); while ON the user pipeline variant supersedes
/// PBR/cascade/PCF (the user fragment replaces the stage entirely - documented
/// precedence). A rejected compile fails the DRAW closed (rc 1), never the
/// default path. Returns 0 on success, 1 on refusal (unready host, enabled
/// outside {0,1}).
int nh3d_use_user_shader_3d(int enabled) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_use_user_shader(&h, enabled);
}

// ---- R253 (user uniforms, wave 2): the USER UNIFORM SETTERS ------------------
// Same g_ctx fill shape as the R96-R112 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson: this mac context carries ow/oh (int) - verified against
// THIS file's NHCtx struct; the Windows context uses client_w/client_h and
// its copy reflects that). ADDITIVE ONLY - no existing symbol changes. The
// sign-off contracts live in render3d_common.h's Arc C section (the two R253
// declarations + the conventions table's USER UNIFORMS item).

/// R253: set the UserU SEED field (module state; DEFAULT 0.25 = the pinned
/// default, byte-identical until called). PER-FIELD setter family (the R252
/// wave-2 landing): ORDER-INDEPENDENT (works BEFORE any user shader is
/// registered - inert until a userv-mentioning source's lane draws); PERSISTENT
/// across re-registration (only the uniform clock restarts); DOMAIN any FINITE
/// value PASS-THROUGH with NO clamp (the BGRA8Unorm store clamps at write);
/// NON-FINITE refuses closed. FAIL-CLOSED: unready host or non-finite seed ->
/// rc 1 with NO state mutation. Returns 0 on success, 1 on refusal.
int nh3d_set_user_uniform_seed_3d(float seed) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_user_uniform_seed(&h, seed);
}

/// R253: set the UserU TINT vec4 (module state; DEFAULT (0.2, 0.4, 0.6, 1.0) =
/// the pinned default, byte-identical until called). The four components share
/// ONE validation window: ANY non-finite component refuses the WHOLE call with
/// NO partial mutation. All other semantics are IDENTICAL to
/// nh3d_set_user_uniform_seed_3d. Returns 0 on success, 1 on refusal.
int nh3d_set_user_uniform_tint_3d(float tr, float tg, float tb, float ta) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_user_uniform_tint(&h, tr, tg, tb, ta);
}

// ---- R254 (per-draw materials, wave 1): the MATERIAL SLOT family -------------
// Same g_ctx fill shape as the R96-R112 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson: this mac context carries ow/oh (int) - verified against
// THIS file's NHCtx struct; the Windows context uses client_w/client_h and
// its copy reflects that). ADDITIVE ONLY - no existing symbol changes. The
// sign-off contracts live in render3d_common.h's R254 section (the two
// declarations + the slot-table design record).

/// R254: write ONE material slot of the fixed CPU-side table (DEFAULT: every
/// slot holds the module-default material - byte-identical to the global
/// defaults until written). The five written fields mirror nh3d_set_material's
/// vocabulary and DOMAIN contract EXACTLY; the other eleven MatU fields keep
/// their table defaults. WHOLE-CALL validation: ANY non-finite field or an
/// out-of-range slot refuses the whole call with NO partial mutation. FAIL-
/// CLOSED: unready host, slot outside [0, NH3D_MAT_SLOTS), or non-finite field
/// -> rc 1 with NO state mutation. Returns 0 on success, 1 on refusal.
int nh3d_set_material_slot_3d(int slot, float ar, float ag, float ab,
                              float metallic, float roughness) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_slot(&h, slot, ar, ag, ab, metallic, roughness);
}

/// R259: write ONE material slot's EMISSION triplet (the R254 wave-1 scope
/// exclusion closed; SIBLING ENTRY - nh3d_set_material_slot_3d's signature is
/// UNCHANGED). The DOMAIN contract mirrors nh3d_set_material_emission_3d
/// EXACTLY (ANY finite pass-through, NO clamp). WHOLE-CALL validation: ANY
/// non-finite component or an out-of-range slot refuses the whole call with NO
/// partial mutation. Consumed ONLY while the selector names this slot. FAIL-
/// CLOSED: unready host, slot outside [0, NH3D_MAT_SLOTS), or non-finite field
/// -> rc 1 with NO state mutation. Returns 0 on success, 1 on refusal.
int nh3d_set_material_slot_emission_3d(int slot, float er, float eg, float eb) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_slot_emission(&h, slot, er, eg, eb);
}

/// R259: write ONE material slot's KHR_materials_unlit flag (the R254 wave-1
/// scope exclusion closed; SIBLING ENTRY - nh3d_set_material_slot_3d's
/// signature is UNCHANGED). The DOMAIN contract mirrors nh3d_set_material_
/// unlit_3d EXACTLY (enabled outside {0,1} refused; stores as 0.0/1.0).
/// Consumed ONLY while the selector names this slot. FAIL-CLOSED: unready
/// host, slot outside [0, NH3D_MAT_SLOTS), or enabled outside {0,1} -> rc 1
/// with NO state mutation. Returns 0 on success, 1 on refusal.
int nh3d_set_material_slot_unlit_3d(int slot, int enabled) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_slot_unlit(&h, slot, enabled);
}

/// R260: write ONE material slot's OCCLUSION-STRENGTH factor (SIBLING ENTRY -
/// nh3d_set_material_slot_3d's signature is UNCHANGED). The DOMAIN contract
/// mirrors nh3d_set_material_occ_strength_3d EXACTLY (ANY finite pass-through,
/// NO clamp). WHOLE-CALL validation: a non-finite factor or an out-of-range
/// slot refuses the whole call with NO partial mutation. Consumed ONLY while
/// the selector names this slot. FAIL-CLOSED: unready host, slot outside [0,
/// NH3D_MAT_SLOTS), or non-finite strength -> rc 1 with NO state mutation.
/// Returns 0 on success, 1 on refusal.
int nh3d_set_material_slot_occ_strength_3d(int slot, float strength) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_slot_occ_strength(&h, slot, strength);
}

/// R260: write ONE material slot's NRM-SCALE factor (glTF normalTexture.scale;
/// SIBLING ENTRY - every existing signature is UNCHANGED). The DOMAIN contract
/// mirrors nh3d_set_material_nrm_scale_3d EXACTLY (ANY finite pass-through, NO
/// clamp). WHOLE-CALL validation: a non-finite factor or an out-of-range slot
/// refuses the whole call with NO partial mutation. Consumed ONLY while the
/// selector names this slot (end-to-end consumption awaits the tan entries'
/// slot-branch extension - the R254 header's documented wave-1 deferral). FAIL-
/// CLOSED: unready host, slot outside [0, NH3D_MAT_SLOTS), or non-finite scale
/// -> rc 1 with NO state mutation. Returns 0 on success, 1 on refusal.
int nh3d_set_material_slot_nrm_scale_3d(int slot, float scale) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_slot_nrm_scale(&h, slot, scale);
}

/// R268: write ONE material slot's ALBEDO-ALPHA factor (the LAST missing
/// field of the per-draw material vocabulary - the R135 transparent-pipeline
/// capability made PER-DRAW writable; SIBLING ENTRY - every existing signature
/// is UNCHANGED). The DOMAIN contract mirrors nh3d_set_material_alpha_3d
/// EXACTLY (ANY finite pass-through, NO clamp - out-of-domain values fail-safe
/// downstream: negative -> coverage 0; >1 -> the selection rule keeps the
/// opaque path). WHOLE-CALL validation: a non-finite factor or an out-of-range
/// slot refuses the whole call with NO partial mutation. Consumed ONLY while
/// the selector names this slot (the main lane's transparency selection reads
/// the record's s[3] as the draw's EFFECTIVE alpha). FAIL-CLOSED: unready
/// host, slot outside [0, NH3D_MAT_SLOTS), or non-finite factor -> rc 1 with
/// NO state mutation. Returns 0 on success, 1 on refusal.
int nh3d_set_material_slot_alpha_3d(int slot, float alpha) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_set_material_slot_alpha(&h, slot, alpha);
}

/// R269 (per-draw textures, wave 1): upload the module-owned base-color
/// TEXTURE ARRAY - nlayers TIGHTLY-PACKED same-dimension RGBA8 layers (px layout:
/// layer L's rows at px + L*w*hgt*4; ALL layers MUST share w/hgt). REPLACEMENT
/// semantics (the nh3d_set_slot_texture_3d lifecycle verbatim: build -> swap ->
/// gated rebuild of the live arr group -> install -> release the replaced
/// texture/view; on ANY failure the OLD state survives byte-identically).
/// Dimension guards BEFORE the u32 cast (negative/zero refuse closed here; the
/// core re-validates independently - defense in depth). Same g_ctx fill shape as
/// the R96 wrappers (the per-host field audit - R102). FAIL-CLOSED: unready host,
/// NULL px, zero dimensions, nlayers outside [1, NH3D_TEX_ARRAY_MAX_LAYERS], the
/// raw-payload u32-domain overflow guard, or the staged-total bound -> rc 1 with
/// NO mutation. Returns 0 on success, 1 on refusal/failure. REQUIRES cap bit0
/// (the draw path); prefer the hd_upload_texture_array wrapper.
int nh3d_upload_texture_array_3d(const uint8_t *px, int w, int h, int nlayers) {
    if (!g_ctx.ready) return 1;
    if (w <= 0 || h <= 0 || nlayers <= 0) return 1;
    nh_gi_ensure();
    Nh3dHost hh;
    hh.device = g_ctx.device;
    hh.queue = g_ctx.queue;
    hh.scene_view = g_ctx.stview;
    hh.light_view = g_ctx.ltview;
    hh.atlas_view = g_ctx.aview;
    hh.sampler = g_ctx.asamp;
    hh.width = (uint32_t)g_ctx.ow;
    hh.height = (uint32_t)g_ctx.oh;
    return nh3d_upload_texture_array(&hh, px, (uint32_t)w, (uint32_t)h, (uint32_t)nlayers);
}

/// R269 (per-draw textures, wave 1): set the PER-DRAW texture-array LAYER
/// SELECTOR (module state; DEFAULT -1 = OFF - the pre-R269 module-global atlas
/// path BYTE-IDENTICALLY). idx == -1 clears (always accepted). idx >= 0 selects
/// that layer AND requires an uploaded array carrying a layer at that index
/// (no array / out-of-range -> rc 1 with NO mutation; the draw gate re-validates
/// as defense-in-depth). CONSUMPTION: ONLY while NO higher-priority knob runs
/// (the MRT/USER/PBR/cascade/PCF exclusion) AND the shadow slot is 0 (wave-1
/// scope). FAIL-CLOSED: unready host, idx < -1, or an out-of-domain idx -> rc 1.
/// Returns 0 on success, 1 on refusal. Prefer the hd_use_texture_array_slot
/// wrapper.
int nh3d_use_texture_array_slot_3d(int idx) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost hh;
    hh.device = g_ctx.device;
    hh.queue = g_ctx.queue;
    hh.scene_view = g_ctx.stview;
    hh.light_view = g_ctx.ltview;
    hh.atlas_view = g_ctx.aview;
    hh.sampler = g_ctx.asamp;
    hh.width = (uint32_t)g_ctx.ow;
    hh.height = (uint32_t)g_ctx.oh;
    return nh3d_use_texture_array_slot(&hh, idx);
}

/// R269 (per-draw textures, wave 1): clear the texture-array family - the FULL
/// teardown (dedicated group -> view -> texture -> layout -> pipeline; a later
/// re-upload re-ensures from scratch with NO leak) + the selector/count reset to
/// defaults (OFF). IDEMPOTENT: nothing live -> rc 0 with NO work. A draw whose
/// selector was active falls back to the module-global atlas path byte-
/// identically. FAIL-CLOSED: unready host -> rc 1. Returns 0 on success, 1 on
/// refusal. Prefer the hd_clear_texture_array wrapper.
int nh3d_clear_texture_array_3d(void) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost hh;
    hh.device = g_ctx.device;
    hh.queue = g_ctx.queue;
    hh.scene_view = g_ctx.stview;
    hh.light_view = g_ctx.ltview;
    hh.atlas_view = g_ctx.aview;
    hh.sampler = g_ctx.asamp;
    hh.width = (uint32_t)g_ctx.ow;
    hh.height = (uint32_t)g_ctx.oh;
    return nh3d_clear_texture_array(&hh);
}

/// R254: set the PER-DRAW material-slot SELECTOR (module state; DEFAULT -1 =
/// GLOBAL MODE - the per-draw upload reads the module-global material state
/// byte-identically). slot >= 0 selects the named table record (STICKY until
/// replaced or cleared - the knob-persistence precedent); slot == -1 clears
/// back to global mode. Validation: slot == -1 or [0, NH3D_MAT_SLOTS);
/// anything else refuses closed with NO mutation. FAIL-CLOSED: unready host or
/// invalid slot -> rc 1. Returns 0 on success, 1 on refusal.
int nh3d_use_material_slot_3d(int slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_use_material_slot(&h, slot);
}

// ---- Arc C MRT deepening: multiple render targets ---------------------------
// Same g_ctx fill shape as the R96-R112 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson: this mac context carries ow/oh (int) - verified against
// THIS file's NHCtx struct; the Windows context uses client_w/client_h and
// its copy reflects that). ADDITIVE ONLY - no existing symbol changes. The
// sign-off contracts live in render3d_common.h's MRT section (conventions
// table + the Phase-0 probe record + the failure contract).

/// Arc C MRT: the two-target opt-in knob (module state; DEFAULT OFF = the
/// single-target variants everywhere, byte-identical). enabled: 0 = off, 1 =
/// on (other values refused); while ON the next main-pipeline draw uses the
/// lazily created two-target pipeline variant (TOP PRECEDENCE over
/// USER/PBR/cascade/PCF - those knobs are ignored while MRT is ON; the user
/// WGSL contract is single-output, so composing it with MRT would rely on
/// undocumented leniency - documented decision). An OFF->ON transition clears
/// the failure latch (the recovery path). A rejected creation fails the DRAW
/// closed (rc 1), never the default path. Returns 0 on success, 1 on refusal
/// (unready host, enabled outside {0,1}).
int nh3d_use_mrt_3d(int enabled) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_use_mrt(&h, enabled);
}

/// Arc C MRT: readback of the AUXILIARY target (target 1) as raw BGRA bytes
/// (COUNT form: bytes written >0, or 0 = refusal/failure - including the MRT
/// lane not live yet, i.e. called BEFORE the first successful MRT draw).
/// COPY GEOMETRY mirrors nh3d_depth_readback_3d: always the FULL auxiliary
/// texture; max_bytes only truncates what is exposed. Blocks until the copy
/// completes (the R99 submit->map->poll->copy->unmap ordering). Returns the
/// byte count (>0) or 0.
int nh3d_mrt_readback_3d(uint8_t *out, uint64_t max_bytes) {
    if (!g_ctx.ready) return 0;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_mrt_readback(&h, out, max_bytes);
}

// ---- Arc C compute deepening: GPU compute pipelines ---------------------------
// Same g_ctx fill shape as the R96-R112 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson: this mac context carries ow/oh (int) - verified against
// THIS file's NHCtx struct; the Windows context uses client_w/client_h and
// its copy reflects that). ADDITIVE ONLY - no existing symbol changes. The
// sign-off contracts live in render3d_common.h's compute section (the Phase-0
// probe record + conventions table + failure contract). NOTE: the compute CORE
// (nh3d_compute_transform) requires ONLY device+queue - it is independent of
// the render-lane resources; this wrapper still fills the full context (house
// pattern) so the lane rides the same init path as every other lane.

/// Arc C compute: run the FIXED per-element transform kernel (out[i] =
/// in[i]*2+1) over n input f32 samples and write the results into out (n
/// samples). The MVP witnessed capability of the compute lane. `in`/`n`: the
/// input samples (n in [1, NH3D_COMPUTE_MAX_ELEMS = 65536]); `out`: must hold
/// at least n floats. FAIL-CLOSED (documented rc form: 0 = success, 1 =
/// refusal/failure): unready host, NULL in/out, n == 0, n > cap, or a
/// latched/failed compute creation. On rc 0, out[0..n) holds the transformed
/// samples. Blocks until the dispatch + readback complete (the R99 ordering).
/// Creates the module/pipeline/buffers LAZILY on the first call (counter-gated;
/// see render3d_common.h). REQUIRES an initialized host (device + queue) ONLY
/// - independent of the render-lane resources (no cap bit). Returns 0 on
/// success, 1 on refusal.
int nh3d_compute_transform_3d(const float *in, uint64_t n, float *out) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_transform(&h, in, n, out);
}

// ---- Arc C compute+render interop (deepening part 2) ----------------------------
// Same g_ctx fill shape as the R96-R126 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson: this mac context carries ow/oh (int) - verified against
// THIS file's NHCtx struct; the Windows context uses client_w/client_h and
// its copy reflects that). ADDITIVE ONLY - no existing symbol changes. The
// sign-off contracts live in render3d_common.h's interop section (the Phase-0
// probe record + conventions table + failure contract). NOTE: the bridge CORE
// (nh3d_compute_to_texture) requires ONLY device+queue - it is independent of
// the render-lane resources like the R126 compute lane; these wrappers still
// fill the full context (house pattern) so the lane rides the same init path
// as every other lane.

/// Arc C interop: run the FIXED transform kernel (the R126 lane, reused
/// verbatim) over n input f32 samples and bridge the results into the
/// module-owned modulation texture via CopyBufferToTexture (the raw f32 LE
/// bytes become the texture's BGRA bytes). ONE submit carries the dispatch +
/// copy (fire-and-forget GPU->GPU; queue ordering makes the texture visible to
/// every LATER submit - no readback). N calls per frame = N dispatches (the
/// later call's content wins). `in`/`n`: the input samples (n in [1,
/// NH3D_COMPUTE_MAX_ELEMS = 65536]; texels >= n are NEVER written). FAIL-CLOSED
/// (documented rc form: 0 = success, 1 = refusal/failure): unready host, NULL
/// input, n == 0, n > cap, or a latched/failed creation (the R126 compute lane
/// OR the interop texture). Creates the modulation texture LAZILY on the first
/// call (counter-gated; see render3d_common.h). REQUIRES an initialized host
/// (device + queue) ONLY - render-independent (no cap bit). Returns 0 on
/// success, 1 on refusal.
int nh3d_compute_to_texture_3d(const float *in, uint64_t n) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_to_texture(&h, in, n);
}

/// Arc C interop: render the modulation texture as a full-screen image into
/// the scene target (the witnessed consumer of the interop path: a pixel
/// readback of the scene target witnesses the compute output byte-for-byte).
/// clear_first: 1 clears the scene attachment to the standing clear value AND
/// the light target to black opaque (the fs_comp pure-passthrough precondition);
/// 0 loads them. FAIL-CLOSED (rc form: 0 = success, 1 = refusal/failure):
/// unready host, clear_first outside {0,1}, or the interop lane NOT LIVE
/// (called BEFORE any successful nh3d_compute_to_texture_3d - the U2-precedent
/// fail-closed form: the draw refuses before creating anything, never sampling
/// undefined content). The view-lane resources are created LAZILY on the first
/// live call (counter-gated). REQUIRES the standard draw-prerequisite class
/// (cap bit0); returns 0 on success, 1 on refusal.
int nh3d_compute_view_render_3d(int clear_first) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_view_render(&h, clear_first);
}

// ---- Arc C stateful particle integrator + consumer (deepening part 3) ----------
// Same g_ctx fill shape as the R96-R127 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson: this mac context carries ow/oh (int) - verified against
// THIS file's NHCtx struct; the Windows context uses client_w/client_h and
// its copy reflects that). ADDITIVE ONLY - no existing symbol changes. The
// sign-off contracts live in render3d_common.h's particle section (the Phase-0
// probe record + conventions table + failure contract). NOTE: the particle
// CORE entries require ONLY device+queue (seed/step/readback/to_texture) or the
// standard draw class (view_render) - these wrappers still fill the full
// context (house pattern) so the lane rides the same init path as every other
// lane.

/// Arc C particles: seed the particle system - writes n particles' planar
/// [x,y] positions (2n f32) and velocities (2n f32) into the module-owned
/// state buffers (created LAZILY at the cap size on the first call -
/// counter-gated + latched) and records n for the step/readback/bridge/view
/// entries. `pos`/`vel`: each must hold at least 2n floats (n in [1,
/// NH3D_PARTICLE_MAX = 32768]). FAIL-CLOSED (documented rc form: 0 = success,
/// 1 = refusal/failure): unready host, NULL pos/vel, n == 0, n > cap, or a
/// latched/failed creation. REQUIRES an initialized host (device + queue) ONLY
/// - independent of the render-lane resources (no cap bit). Returns 0 on
/// success, 1 on refusal.
int nh3d_compute_particles_seed_3d(const float *pos, const float *vel, uint64_t n) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_particles_seed(&h, pos, vel, n);
}

/// Arc C particles: advance the particle system ONE frame (ONE dispatch - N
/// calls per frame = N dispatches, the R127 entry-level convention). The kernel
/// integrates the persisted state in place (semi-implicit Euler: v += a*dt then
/// p += v*dt, reflect-at-bounds guard on [0,bounds)). `dt`: finite, > 0;
/// `gx`/`gy`: finite accelerations (any sign); `bounds`: finite, > 0. FAIL-
/// CLOSED (rc form: 0 = success, 1 = refusal/failure): unready host, the
/// particle lane NOT LIVE (called BEFORE any successful
/// nh3d_compute_particles_seed_3d - the U2-precedent form), non-finite
/// parameters, dt <= 0, bounds <= 0, or a latched/failed creation. Fire-and-
/// forget (no readback). REQUIRES an initialized host (device + queue) ONLY.
/// Returns 0 on success, 1 on refusal.
int nh3d_compute_particles_step_3d(float dt, float gx, float gy, float bounds) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_particles_step(&h, dt, gx, gy, bounds);
}

/// Arc C particles: read back the current state as [pos(2n) | vel(2n)] (n =
/// the seeded count; 4n f32 total) through the dedicated staging buffer (the
/// R99 ordering). COUNT FORM: returns the f32 count written (>0) or 0
/// (refusal/failure - unready host, NULL out, max_f32 == 0, max_f32 < 4n, the
/// pre-seed U2 form, or a latched/failed creation). `out` must hold at least
/// max_f32 floats. Blocks until the copy completes (C-side device poll).
/// REQUIRES an initialized host (device + queue) ONLY.
int nh3d_compute_particles_readback_3d(float *out, uint64_t max_f32) {
    if (!g_ctx.ready) return 0;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_particles_readback(&h, out, max_f32);
}

/// Arc C particles: bridge n particles' POSITIONS (the pos buffer's first 2n
/// f32 - vel is never bridged) into the SHARED R127 modulation texture via the
/// same two-box CopyBufferToTexture geometry (K = 2n samples; texels >= K are
/// NEVER written). ONE submit (fire-and-forget; queue ordering makes the
/// texture visible to every LATER submit). `n`: the particle count to bridge
/// (n in [1, NH3D_PARTICLE_MAX = 32768] AND n <= the seeded count). FAIL-
/// CLOSED (rc form: 0 = success, 1 = refusal/failure): unready host, the
/// particle lane NOT LIVE (U2 form), n out of domain, or a latched/failed
/// creation (the particle lane OR the shared texture). REQUIRES an initialized
/// host (device + queue) ONLY. Returns 0 on success, 1 on refusal.
int nh3d_compute_particles_to_texture_3d(uint64_t n) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_particles_to_texture(&h, n);
}

/// Arc C particles: render n particles as distance-field dots into the scene
/// target through the dedicated particle-view pipeline (the witnessed consumer
/// of the particle lane: the EXACT box-test pixel oracle - render3d_common.h's
/// particle section). `n`: the dot count (n in [1, NH3D_PARTICLE_MAX = 32768]
/// AND n <= the seeded count); `clear_first`: the R127 view-render convention
/// (1 clears the scene attachment to the standing clear value AND the light
/// target to black opaque; 0 loads them). FAIL-CLOSED (rc form: 0 = success,
/// 1 = refusal/failure): unready host, n out of domain, clear_first outside
/// {0,1}, the interop lane NOT LIVE, the particle view NOT LIVE (called BEFORE
/// any successful nh3d_compute_particles_to_texture_3d - the U2-precedent
/// form), or a latched/failed view-lane creation. REQUIRES the standard draw-
/// prerequisite class (cap bit0); returns 0 on success, 1 on refusal.
int nh3d_compute_particles_view_render_3d(uint64_t n, int clear_first) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_particles_view_render(&h, n, clear_first);
}

// ---- Arc C deepening part 4: tiled particle field pass + indirect dispatch ----
// Same g_ctx fill shape as the R96-R128 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson: this mac context carries ow/oh (int) - verified against
// THIS file's NHCtx struct; the Windows context uses client_w/client_h and
// its copy reflects that). ADDITIVE ONLY - no existing symbol changes. The
// sign-off contracts live in render3d_common.h's part-4 section (the Phase-0
// probe verdicts; conventions table; failure contract). NOTE: cover keeps the
// R126 compute-lane prerequisite (device+queue ONLY - render-independent);
// cover_view_render rides the standard draw class; step_indirect keeps the
// compute-lane prerequisite like step. These wrappers still fill the full
// context (house pattern) so the lane rides the same init path as every other
// lane.

/// Arc C part 4: run the TILED COVERAGE pass for the whole seeded particle
/// system (ONE compute dispatch of EXACTLY 1024 workgroups = one thread per
/// texel of the fixed 256x256 coverage field + the single-box bridge into the
/// DEDICATED coverage texture, in ONE submit). REQUIRES the particle lane LIVE
/// (a successful nh3d_compute_particles_seed_3d - the U2-precedent form: called
/// BEFORE any seed it refuses). FAIL-CLOSED (rc form: 0 = success, 1 =
/// refusal/failure): unready host, the lane not live, or a latched/failed
/// creation. REQUIRES an initialized host (device + queue) ONLY - independent
/// of the render-lane resources (no cap bit). Returns 0 on success, 1 on
/// refusal.
int nh3d_compute_particles_cover_3d(void) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_particles_cover(&h);
}

/// Arc C part 4: render the coverage field into the scene target through the
/// dedicated coverage-view pipeline - ONE texture sample PER FRAGMENT, O(1)
/// regardless of population (the arc's headline). `clear_first`: the R127/R128
/// view-render convention (1 clears the scene attachment to the standing clear
/// value AND the light target to black opaque; 0 loads them). FAIL-CLOSED (rc
/// form: 0 = success, 1 = refusal/failure): unready host, clear_first outside
/// {0,1}, the coverage texture NOT LIVE (called BEFORE any successful
/// nh3d_compute_particles_cover_3d - the U2-precedent form), or a latched/failed
/// view-lane creation. REQUIRES the standard draw-prerequisite class (cap
/// bit0); returns 0 on success, 1 on refusal.
int nh3d_compute_particles_cover_view_render_3d(int clear_first) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_particles_cover_view_render(&h, clear_first);
}

/// Arc C part 4: advance the particle system ONE frame through the INDIRECT
/// dispatch (the step entry's twin: identical validation + semantics, but the
/// dispatch reads its workgroup count from the GPU args buffer via
/// DispatchWorkgroupsIndirect; the args are rewritten from the seeded count on
/// EVERY call - CPU-side validation at write time, the landing's only-writer
/// contract; the kernel is the R128 integrator VERBATIM). FAIL-CLOSED (rc form:
/// 0 = success, 1 = refusal/failure): unready host, the particle lane NOT LIVE
/// (the pre-seed U2 form), non-finite parameters, dt <= 0, bounds <= 0, or a
/// latched/failed args-buffer creation. REQUIRES an initialized host (device +
/// queue) ONLY. Returns 0 on success, 1 on refusal.
int nh3d_compute_particles_step_indirect_3d(float dt, float gx, float gy, float bounds) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_particles_step_indirect(&h, dt, gx, gy, bounds);
}

// ---- Arc C deepening part 5: GPU skinning consumer -------------------------------
// Same g_ctx fill shape as the R96-R129 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson: this mac context carries ow/oh (int) - verified against
// THIS file's NHCtx struct; the Windows context uses client_w/client_h and
// its copy reflects that). ADDITIVE ONLY - no existing symbol changes. The
// sign-off contracts live in render3d_common.h's part-5 section (the Phase-0
// probe verdicts - the compute-written bone-matrix SUPPORT verdict + capacity
// math, the consumption-path choice, the intra-frame chaining verdict, the
// error matrix; conventions table; failure contract). NOTE: setup/pose/
// readback keep the R126 compute-lane prerequisite (device+queue ONLY -
// render-independent); render rides the standard draw class. These wrappers
// still fill the full context (house pattern) so the lane rides the same init
// path as every other lane.

/// Arc C part 5: seed the skinning lane - uploads the bind-pose vertex stream
/// (nv verts at the stride-8-f32 mesh layout: pos3+nrm3+uv2, the mesh_flatten
/// format), the per-vertex skin attributes (8 f32 each: w0..w3 then b0..b3 as
/// f32), the inverse-bind matrices (ninv mat4, column-major 16 f32 each), and
/// the u16 index stream into the module-owned buffers (created LAZILY at the
/// caps on the first call - counter-gated + latched) and records the counts;
/// RESETS the pose state. Every index MUST be < nv (CPU-side validation - the
/// load-bearing guard). NO dispatch and NO submit. FAIL-CLOSED (rc form: 0 =
/// success, 1 = refusal/failure): unready host, NULL streams, nv/ninv/ni out
/// of domain (NH3D_SKIN_MAX_VERTS = 8192 / NH3D_SKIN_MAX_JOINTS = 256 /
/// NH3D_SKIN_MAX_IDX = 16384), any index >= nv, or a latched/failed creation.
/// REQUIRES an initialized host (device + queue) ONLY - independent of the
/// render-lane resources (no cap bit). Returns 0 on success, 1 on refusal.
int nh3d_compute_skin_setup_3d(const float *verts, uint64_t nv, const float *attrs,
                               const float *invbind, uint64_t ninv,
                               const uint16_t *idx, uint64_t ni) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_skin_setup(&h, verts, nv, attrs, invbind, ninv, idx, ni);
}

/// Arc C deepening part 24 (skinning-lane base-uv1): upload the OPTIONAL uv1
/// stream (nv * 2 f32, one (u,v) pair per seeded vertex, stride 2) into the
/// compute lane and set the PRESENCE LATCH; the next pose's dispatch copies it
/// to vout1 and nh3d_compute_skin_render_3d's routing (the engine's SHARED
/// base_tex_uv1 state ANDed with the latch) selects the uv1 render variants.
/// Resets the pose state on success (U2 discipline - re-pose before rendering).
/// FAIL-CLOSED (rc form: 0 = success, 1 = refusal/failure): unready host, NULL
/// uv1, nv out of domain or != the seeded count (the load-bearing guard), the
/// lane NOT LIVE, a non-finite entry. REQUIRES an initialized host (device +
/// queue) ONLY. Returns 0 on success, 1 on refusal.
int nh3d_compute_skin_uv1_3d(const float *uv1, uint64_t nv) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_skin_uv1(&h, uv1, nv);
}

/// Arc C part 5: advance the skeleton ONE frame - uploads njoints joint world
/// matrices (column-major 16 f32 each; every entry must be finite) and runs
/// BOTH compute kernels in ONE submit (the palette pass THEN the vertex-skin
/// pass, as TWO compute passes in ONE command encoder - the probe's chaining
/// verdict). Fire-and-forget (no readback). FAIL-CLOSED (rc form: 0 = success,
/// 1 = refusal/failure): unready host, the lane NOT LIVE (the pre-setup U2
/// form), njoints out of domain or > the seeded ninv, a non-finite pose entry,
/// or a latched/failed creation. REQUIRES an initialized host (device + queue)
/// ONLY. Returns 0 on success, 1 on refusal.
int nh3d_compute_skin_pose_3d(const float *poses, uint64_t njoints) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_skin_pose(&h, poses, njoints);
}

/// Arc C part 5: read back the current GPU state as [palette(njoints*16 f32) |
/// skinned verts(nv*8 f32)] (the last pose's outputs) through the dedicated
/// staging buffer (the R99 ordering). COUNT FORM: returns the f32 count written
/// (>0) or 0 (refusal/failure - including an undersized out, the pre-setup and
/// pre-pose U2 forms). Blocks until the copies complete (C-side device poll).
/// REQUIRES an initialized host (device + queue) ONLY.
int nh3d_compute_skin_readback_3d(float *out, uint64_t max_f32) {
    if (!g_ctx.ready) return 0;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_skin_readback(&h, out, max_f32);
}

/// Arc C part 5: render the skinned vertex stream into the scene target
/// through the DEDICATED skinning pipeline - the mesh-lane consumer: the
/// compute-written vout buffer (Storage|VERTEX|COPY_SRC) binds as a VERTEX
/// BUFFER at the stride-32 mesh layout, indexed by DrawIndexed. `vp`: the
/// column-major 16-float view-projection; `color`: the 4-float ALBEDO;
/// `light`: the caller-normalized 3-float light direction; `ambient`: the
/// Lambert floor (PART 7: fs_skin applies the mesh lane's Lambert composition;
/// ambient=1.0 reproduces the pre-part-7 flat-color output byte-exactly).
/// `clear_first`: the R127-R129 view-render
/// convention (1 clears the scene attachment to the standing clear value AND
/// the light target to black opaque; 0 loads them). PART 7: the pass carries
/// the standing depth-stencil attachment (skinned geometry occludes AND is
/// occluded in the shared depth buffer). FAIL-CLOSED (rc form: 0 =
/// success, 1 = refusal/failure): unready host, NULL vp/color/light,
/// clear_first outside {0,1}, the lane NOT LIVE (the pre-setup U2 form), the
/// PRE-POSE U2 form, a non-finite vp/color/light entry or ambient, or a
/// latched/failed creation. REQUIRES
/// the standard draw-prerequisite class (cap bit0); returns 0 on success, 1 on
/// refusal.
int nh3d_compute_skin_render_3d(const float *vp, const float *color,
                                const float *light, float ambient, int clear_first) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_compute_skin_render(&h, vp, color, light, ambient, clear_first);
}

// ---- Shadow comparison-bias / eye-distance state knobs (round 104) ---------
// Same g_ctx fill shape as the R96-R103 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson: this host's context carries the offscreen/window size as
// ow/oh (int) - verified against THIS file's NHCtx struct; the Windows context
// uses client_w/client_h and its copy reflects that). ADDITIVE ONLY - no
// existing symbol changes. The sign-off contracts live in render3d_common.h
// (nh3d_shadow_set_bias / nh3d_shadow_set_eye_dist).

/// Round 104: shadow comparison-bias state knob (module state; DEFAULT 0.002 =
/// the round-100 baked constant, byte-identical). `bias`: NDC-z units, finite,
/// within [0, 0.1] (out-of-domain / non-finite refused closed C-side, NOT
/// clamped). A successful set needs NO GPU work and NO invalidation clear (the
/// bias changes how the shadow map is CONSUMED, not its contents - the R103
/// PCF-knob rationale). Returns 0 on success, 1 on refusal (unready host,
/// invalid parameters).
int nh3d_shadow_set_bias_3d(float bias) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_set_bias(&h, bias);
}

/// Round 104: shadow light eye-distance state knob (module state; DEFAULT 24 =
/// the round-100 fixed constant, byte-identical). `dist`: world units along L,
/// finite, > 0, AND strictly between the CURRENT configured ortho near/far
/// (the origin-survives-clip check; see render3d_common.h for the volume-
/// coverage interaction). A successful set CLEARS the shadow target to all-lit
/// when the resources are live (same invalidation policy as the light/volume
/// setters - moving the eye changes the projection). Returns 0 on success, 1 on
/// refusal (unready host, invalid parameters) or post-update clear failure.
int nh3d_shadow_set_eye_dist_3d(float dist) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_set_eye_dist(&h, dist);
}

// ---- Shadow-map resolution configurability (post-round-104 follow-up) ------
// Same g_ctx fill shape as the R96-R104 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson: this host's context carries the offscreen/window size as
// ow/oh (int) - verified against THIS file's NHCtx struct; the Windows context
// uses client_w/client_h and its copy reflects that). ADDITIVE ONLY - no
// existing symbol changes. The sign-off contract lives in render3d_common.h
// (nh3d_shadow_set_resolution).

/// Post-round-104: configure the SHADOW MAP RESOLUTION (module state; square
/// extent in texels per side; DEFAULT 512 = the round-100 constant,
/// byte-identical). `res`: integer within [NH3D_SHADOW_RES_MIN,
/// NH3D_SHADOW_RES_MAX] = [128, 2048] (arbitrary values accepted - not
/// power-of-two restricted; out-of-domain refused closed C-side, NOT clamped).
/// PRE-CREATION: when the shadow resources are not live yet, a successful set
/// only records the resolution (no GPU work) and the later creation builds at
/// it. LIVE RESIZE: a successful set recreates the texture + view, rebuilds
/// every captured bind group BEFORE any draw can observe the new state
/// (rollback-safe - any failure leaves the old state untouched), resets the
/// readback staging lane, and clears the new target all-lit (invalidation
/// policy - same as the light/volume/eye-distance setters). Returns 0 on
/// success, 1 on refusal (unready host, out-of-domain res) or post-resize
/// clear failure (the new resolution stays configured then - re-render the
/// shadow map before trusting shadows).
int nh3d_shadow_set_resolution_3d(int res) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_set_resolution(&h, res);
}

// ---- Multi-light shadow slots (post-round-108 follow-up) ---------------------
// Same g_ctx fill shape as the R96-R105 wrappers above (// round-102 lesson: this host's context carries the offscreen/window size as
// ow/oh - verified against THIS file's NHCtx struct; the Windows context uses client_w/client_h instead and its copy reflects that).
// ADDITIVE ONLY - no existing symbol changes. The sign-off contracts live in
// render3d_common.h's multi-light section; parameter names avoid the windows.h
// near/far macros (the z_near/z_far lesson) so the mirrored copies stay
// textually identical.

/// Round 108: configure the SHADOW LIGHT direction of ONE slot (slot 0 = the
/// former singleton; an out-of-range slot refuses closed C-side with NO state
/// mutation). A successful set clears THAT slot's target to all-lit when ITS
/// resources are live (per-slot invalidation policy). Returns 0 on success,
/// 1 on refusal (unready host, bad slot/dir) or post-update clear failure.
int nh3d_shadow_set_light_at_3d(const float *dir, int slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_set_light_at(&h, dir, slot);
}

/// Round 108: configure the ORTHOGRAPHIC light volume of ONE slot (out-of-range
/// slot refuses closed C-side). Per-slot invalidation: only the named slot's
/// target clears on success. Returns 0 on success, 1 on refusal.
int nh3d_shadow_set_volume_at_3d(float half_extent, float z_near, float z_far, int slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_set_volume_at(&h, half_extent, z_near, z_far, slot);
}

/// Round 108: configure the SHADOW COMPARISON BIAS of ONE slot (out-of-range
/// slot refuses closed C-side). NO invalidation clear (consumption, not
/// contents - per slot). Returns 0 on success, 1 on refusal.
int nh3d_shadow_set_bias_at_3d(float bias, int slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_set_bias_at(&h, bias, slot);
}

/// Round 108: configure the SHADOW LIGHT EYE DISTANCE of ONE slot (out-of-range
/// slot refuses closed C-side; the origin-survives-clip check validates against
/// the NAMED slot's current near/far). Per-slot invalidation: only the named
/// slot's target clears on success. Returns 0 on success, 1 on refusal.
int nh3d_shadow_set_eye_dist_at_3d(float dist, int slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_set_eye_dist_at(&h, dist, slot);
}

/// Round 108: render the mesh-list streams into ONE slot's shadow target from
/// THAT slot's light POV (out-of-range slot refuses closed C-side; slot 1's
/// resources are created lazily within this entry, failing closed inside it).
/// Returns 0 when all meshes rendered, 1 on first failure or unready host.
int nh3d_shadow_render_at_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                             const uint64_t *vert_off, const uint64_t *vert_n,
                             const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                             int clear_first, int slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_render_at(&h, verts, nv, idx, ni, vert_off, vert_n,
                                 idx_off, idx_n, nmesh, clear_first, slot);
}

/// Arc C deepening part 25 (skinned-as-caster): render the skinning COMPUTE
/// lane's output into the SLOT-0 shadow target as a depth caster (the Godot
/// skinned-mesh-shadow-casting parity item). PRECONDITION: a successful
/// nh3d_compute_skin_pose_3d precedes (the pre-pose form refuses closed C-
/// side). Returns 0 on success, 1 on refusal/failure or unready host.
int nh3d_shadow_render_skin_3d(int clear_first) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_render_skin(&h, clear_first);
}

/// Arc C deepening part 25 (skinned-as-caster): the SLOT-INDEXED form (same
/// contract as nh3d_shadow_render_skin_3d plus the slot parameter; out-of-range
/// slot refuses closed C-side; slot 1's resources are created lazily within
/// this entry, failing closed inside it). Returns 0 on success, 1 on refusal.
int nh3d_shadow_render_skin_at_3d(int clear_first, int slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_render_skin_at(&h, clear_first, slot);
}

/// Arc C deepening part 26 (skinned CASCADE caster): render the skinning
/// COMPUTE lane's output into the SLOT-0 shadow's TWO cascade range targets as
/// a depth caster (the cascade counterpart of nh3d_shadow_render_skin_3d).
/// PRECONDITION: a successful nh3d_compute_skin_pose_3d precedes (the pre-pose
/// form refuses closed C-side). Returns 0 on success, 1 on refusal/failure or
/// unready host.
int nh3d_shadow_cascade_render_skin_3d(int clear_first) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_cascade_render_skin(&h, clear_first);
}

/// Arc C deepening part 26 (skinned CASCADE caster): the SLOT-INDEXED form
/// (same contract as nh3d_shadow_cascade_render_skin_3d plus the slot
/// parameter; out-of-range slot refuses closed C-side; slot 1's resources are
/// created lazily within this entry, failing closed inside it). Returns 0 on
/// success, 1 on refusal.
int nh3d_shadow_cascade_render_skin_at_3d(int clear_first, int slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_cascade_render_skin_at(&h, clear_first, slot);
}

/// Round 108: exact f32 light-space depth readback of ONE slot's shadow texture
/// (out-of-range slot refuses closed with the readback form's 0). Each slot's
/// staging buffer is DEDICATED. Returns the number of samples written (>0) on
/// success, 0 on failure/refusal (fail closed).
int nh3d_shadow_readback_at_3d(float *out, uint64_t max_samples, int slot) {
    if (!g_ctx.ready) return 0;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_readback_at(&h, out, max_samples, slot);
}

/// Round 108: comparison-sampling visualization of ONE slot's shadow map (out-
/// of-range slot refuses closed C-side; per-slot dedicated bind group, lazy).
/// Returns 0 on success, 1 on failure or unready host.
int nh3d_shadow_viz_at_3d(const float *probes, uint64_t nprobes, const float *view_proj, int slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_viz_at(&h, probes, nprobes, view_proj, slot);
}

/// Round 108: PCF visualization of ONE slot's shadow map (out-of-range slot
/// refuses closed C-side; per-slot dedicated bind group, lazy). Returns 0 on
/// success, 1 on failure or unready host.
int nh3d_shadow_viz_pcf_at_3d(const float *probes, uint64_t nprobes, const float *view_proj,
                              float radius, int slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_shadow_viz_pcf_at(&h, probes, nprobes, view_proj, radius, slot);
}

/// Round 108: batched depth-tested draw whose fragment stage samples ONE slot's
/// shadow map (`light_slot`; out-of-range refuses closed C-side; slot 1's
/// per-variant bind groups are created lazily within the draws). The per-draw
/// `light` parameter stays the SHADING light (caller contract: pass the matching
/// direction for consistent shading+shadows). Returns 0 when all meshes drew,
/// 1 on first failure or unready host.
int nh3d_draw_mesh_list_at_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                              const uint64_t *vert_off, const uint64_t *vert_n,
                              const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                              const float *view_proj, const float *light, float ambient,
                              int clear_first, int light_slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;
    return nh3d_draw_mesh_list_at(&h, verts, nv, idx, ni, vert_off, vert_n,
                                  idx_off, idx_n, nmesh, view_proj, light, ambient,
                                  clear_first, light_slot);
}

// ---- GPU-lane cascaded shadow maps (post-round-109 follow-up) -----------------
// Same g_ctx fill shape as the R96-R108 wrappers above (round-102 lesson: this
// host's context carries the offscreen/window size as ow/oh - int, cast u32 -
// verified against THIS file's NHCtx struct, NOT a mechanical copy; the Windows
// context uses client_w/client_h instead and its copy reflects that). ADDITIVE
// ONLY - no existing symbol changes.
// The sign-off contracts live in render3d_common.h's cascade section; parameter
// names avoid the windows.h near/far macros so the mirrored copies stay
// textually identical.

/// Round 109: configure the GPU-lane CASCADE knob of slot 0 (the former
/// singleton; out-of-range slots refuse closed C-side for the _at form). NO
/// invalidation clear on success (consumption, not contents - the PCF-knob
/// rationale). Returns 0 on success, 1 on refusal.
int nh3d_shadow_set_cascade_3d(int enabled, float blend) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
        h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;

    return nh3d_shadow_set_cascade(&h, enabled, blend);
}

/// Round 109: configure the GPU-lane CASCADE knob of ONE slot (out-of-range
/// slot refused closed C-side with NO state mutation). Returns 0 on success,
/// 1 on refusal.
int nh3d_shadow_set_cascade_at_3d(int enabled, float blend, int slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
        h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;

    return nh3d_shadow_set_cascade_at(&h, enabled, blend, slot);
}

/// Round 109: render the mesh-list streams into ONE slot's TWO cascade targets
/// (band-extended view-projs derived from the slot's CURRENT state; out-of-range
/// slot refused closed C-side; slot 1's resources created lazily within this
/// entry). Returns 0 when all meshes rendered into all ranges, 1 on first
/// failure or unready host.
int nh3d_shadow_cascade_render_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                                  const uint64_t *vert_off, const uint64_t *vert_n,
                                  const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                                  int clear_first) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
        h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;

    return nh3d_shadow_cascade_render(&h, verts, nv, idx, ni, vert_off, vert_n,
                                      idx_off, idx_n, nmesh, clear_first);
}

/// Round 109: render the mesh-list streams into ONE slot's TWO cascade targets
/// (out-of-range slot refused closed C-side). Returns 0 on success, 1 on first
/// failure or unready host.
int nh3d_shadow_cascade_render_at_3d(const float *verts, uint64_t nv, const uint16_t *idx, uint64_t ni,
                                     const uint64_t *vert_off, const uint64_t *vert_n,
                                     const uint64_t *idx_off, const uint64_t *idx_n, uint64_t nmesh,
                                     int clear_first, int slot) {
    if (!g_ctx.ready) return 1;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
        h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;

    return nh3d_shadow_cascade_render_at(&h, verts, nv, idx, ni, vert_off, vert_n,
                                         idx_off, idx_n, nmesh, clear_first, slot);
}

/// Round 109: exact f32 depth readback of ONE slot's cascade range texture
/// (out-of-range slot/range refused closed with the readback form's 0). Returns
/// the number of samples written (>0) on success, 0 on failure/refusal (fail
/// closed).
int nh3d_shadow_cascade_readback_3d(float *out, uint64_t max_samples, int range) {
    if (!g_ctx.ready) return 0;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
        h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;

    return nh3d_shadow_cascade_readback(&h, out, max_samples, range);
}

/// Round 109: exact f32 depth readback of ONE slot's cascade range texture
/// (out-of-range slot/range refused closed with the COUNT form's 0). Returns
/// the number of samples written (>0) on success, 0 on failure/refusal.
int nh3d_shadow_cascade_readback_at_3d(float *out, uint64_t max_samples, int slot, int range) {
    if (!g_ctx.ready) return 0;
    nh_gi_ensure();
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
        h.width = (uint32_t)g_ctx.ow;
    h.height = (uint32_t)g_ctx.oh;

    return nh3d_shadow_cascade_readback_at(&h, out, max_samples, slot, range);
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
void nh_shutdown(void) {
    nh_unlock_mouse("shutdown"); g_ctx.ready = 0; }

// ---- FPS mouse input contract ----
float nh_mouse_dx(void) { float v = g_mouse_dx; g_mouse_dx = 0.0f; return v; }
float nh_mouse_dy(void) { float v = g_mouse_dy; g_mouse_dy = 0.0f; return v; }
uint32_t nh_mouse_buttons(void) { return g_mouse_btns; }
