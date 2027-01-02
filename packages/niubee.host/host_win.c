// NiubeeGame native host — Windows port (M2b+): Win32 window + wgpu-native
// (Direct3D12 backend) surface from the HWND. Same C API as host.m's macOS
// windowed path, so Blood-side bindings are platform-independent.
#include <stdbool.h>
#include <webgpu/webgpu.h>
#include <webgpu/wgpu.h>
#include <windows.h>
#include "render3d_common.h"
#include "audio_wasapi.h"

// Fallback VK codes for toolchains whose windows headers lack them (the CI
// windows build reported VK_W etc. undeclared); #ifndef keeps SDK-defined
// values authoritative when present.
#ifndef VK_W
#define VK_W 0x57
#endif
#ifndef VK_S
#define VK_S 0x53
#endif
#ifndef VK_A
#define VK_A 0x41
#endif
#ifndef VK_D
#define VK_D 0x44
#endif
#ifndef VK_UP
#define VK_UP 0x26
#endif
#ifndef VK_DOWN
#define VK_DOWN 0x28
#endif
#ifndef VK_R
#define VK_R 0x52
#endif
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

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
    WGPUBuffer vbuf[3];
    int vb_done[3];
    uint32_t vb_ix;
    uint32_t client_w;
    uint32_t client_h;
    WGPUQueue queue;
    HWND hwnd;
    uint32_t keys;
    int quit;
    int ready;
} NHCtx;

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

static NHCtx g_ctx;

static WGPUStringView sv(const char *s) {
    WGPUStringView v;
    v.data = s;
    v.length = strlen(s);
    return v;
}

/// Black box: surface wgpu-internal errors/warnings instead of letting them
/// die silently into a swapchain stall (the Windows hang signature).
static void nh_log_cb(WGPULogLevel level, WGPUStringView message, void *userdata) {
    (void)userdata;
    const char *tag = "log";
    if (level == WGPULogLevel_Error) tag = "ERR";
    else if (level == WGPULogLevel_Warn) tag = "WARN";
    fprintf(stderr, "nh[%s]: %.*s\n", tag, (int)message.length, message.data ? message.data : "");
    fflush(stderr);
}

static void on_work_done(WGPUQueueWorkDoneStatus st, WGPUStringView m, void *u1, void *u2) {
    (void)st; (void)m; (void)u2;
    g_ctx.vb_done[(uintptr_t)u1] = 1;
}

/// Round-robin over three vertex buffers with a tiny bounded spin. GPU work
/// finishes far inside one frame, so three slots apart is race-free in
/// practice; the spin bound keeps a stalled work-done callback (seen on
/// D3D12) from ever wedging the main thread.
#define NH_VBUF_SPIN_MAX 200
static uint32_t nh_pick_vbuf(void) {
    uint32_t i = g_ctx.vb_ix;
    for (int k = 0; k < NH_VBUF_SPIN_MAX && !g_ctx.vb_done[i]; k++) wgpuInstanceProcessEvents(g_ctx.instance);
    g_ctx.vb_done[i] = 0;
    g_ctx.vb_ix = (i + 1u) % 3u;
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


// Mouse look state (FPS input): accumulated deltas reset on read.
static float g_mouse_dx = 0.0f;
static float g_mouse_dy = 0.0f;
static int g_mouse_px = 0;
static int g_mouse_py = 0;
static int g_mouse_have_prev = 0;
static uint32_t g_mouse_btns = 0;

static LRESULT CALLBACK nh_wnd_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    switch (msg) {
        case WM_KEYDOWN:
            if (wp == VK_LEFT) g_ctx.keys |= NH_KEY_LEFT;
            else if (wp == VK_RIGHT) g_ctx.keys |= NH_KEY_RIGHT;
            else if (wp == VK_SPACE) g_ctx.keys |= NH_KEY_JUMP;
            else if (wp == VK_W || wp == VK_UP) g_ctx.keys |= NH_KEY_FWD;
            else if (wp == VK_S || wp == VK_DOWN) g_ctx.keys |= NH_KEY_BACK;
            else if (wp == VK_A) g_ctx.keys |= NH_KEY_STRAFE_L;
            else if (wp == VK_D) g_ctx.keys |= NH_KEY_STRAFE_R;
            else if (wp == VK_R) g_ctx.keys |= NH_KEY_RELOAD;
            else if (wp == VK_ESCAPE) g_ctx.quit = 1;
            return 0;
        case WM_KEYUP:
            if (wp == VK_LEFT) g_ctx.keys &= ~NH_KEY_LEFT;
            else if (wp == VK_RIGHT) g_ctx.keys &= ~NH_KEY_RIGHT;
            else if (wp == VK_SPACE) g_ctx.keys &= ~NH_KEY_JUMP;
            else if (wp == VK_W || wp == VK_UP) g_ctx.keys &= ~NH_KEY_FWD;
            else if (wp == VK_S || wp == VK_DOWN) g_ctx.keys &= ~NH_KEY_BACK;
            else if (wp == VK_A) g_ctx.keys &= ~NH_KEY_STRAFE_L;
            else if (wp == VK_D) g_ctx.keys &= ~NH_KEY_STRAFE_R;
            return 0;
        case WM_MOUSEMOVE: {
            int mx = (int)(short)LOWORD(lp);
            int my = (int)(short)HIWORD(lp);
            if (g_mouse_have_prev) {
                g_mouse_dx += (float)(mx - g_mouse_px);
                g_mouse_dy += (float)(my - g_mouse_py);
            }
            g_mouse_px = mx;
            g_mouse_py = my;
            g_mouse_have_prev = 1;
            return 0;
        }
        case WM_LBUTTONDOWN: g_mouse_btns |= 1u; return 0;
        case WM_LBUTTONUP: g_mouse_btns &= ~1u; return 0;
        case WM_RBUTTONDOWN: g_mouse_btns |= 2u; return 0;
        case WM_RBUTTONUP: g_mouse_btns &= ~2u; return 0;
        case WM_SIZE: {
            RECT rc;
            GetClientRect(hwnd, &rc);
            g_ctx.client_w = (uint32_t)(rc.right - rc.left);
            g_ctx.client_h = (uint32_t)(rc.bottom - rc.top);
            return 0;
        }
        case WM_DESTROY:
            g_ctx.quit = 1;
            return 0;
        // We present through a GPU swapchain, not GDI. Tell Windows not to
        // erase the background and not to service WM_PAINT with a GDI paint:
        // letting DefWindowProc erase/paint the client area between our
        // swapchain frames is a classic source of flicker. (Per Microsoft's
        // "Eliminate flicker" guidance, handling WM_ERASEBKGND and returning
        // TRUE stops the system background erase.)
        case WM_ERASEBKGND:
            return 1;
        case WM_PAINT:
            ValidateRect(hwnd, NULL);
            return 0;
        default:
            return DefWindowProcW(hwnd, msg, wp, lp);
    }
}

int nh_init(int w, int h, const char *title) {
    // W4 (r212 spec section 6): register the WASAPI audio backend + platform
    // default BEFORE anything else can reach the audio registry. Idempotent -
    // under GCC-family toolchains the load-time constructor in audio_wasapi.c
    // already registered it (the duplicate is refused and ignored); under
    // MSVC there is no constructor attribute, so this call is the guarantee.
    // Every Windows consumer initializes the host before any audio call.
    nh_audio_wasapi_register();
    if (g_ctx.ready) return 1;
    WNDCLASSW wc;
    memset(&wc, 0, sizeof(wc));
    wc.lpfnWndProc = nh_wnd_proc;
    wc.hInstance = GetModuleHandleW(NULL);
    wc.lpszClassName = L"NiubeeGameHost";
    RegisterClassW(&wc);
    wchar_t wtitle[256];
    MultiByteToWideChar(CP_UTF8, 0, title, -1, wtitle, 256);
    g_ctx.hwnd = CreateWindowExW(0, L"NiubeeGameHost", wtitle,
                                 WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT,
                                 (int)w, (int)h, NULL, NULL, wc.hInstance, NULL);
    if (g_ctx.hwnd == NULL) return 0;
    ShowWindow(g_ctx.hwnd, SW_SHOW);
    UpdateWindow(g_ctx.hwnd);
    // Games never want an IME composition context attached: detaching stops
    // third-party input-method hooks (Sogou et al.) from entering our message
    // and thread paths, which faulted the first two Windows builds.
    ImmAssociateContext(g_ctx.hwnd, NULL);

    wgpuSetLogCallback(nh_log_cb, NULL);
    wgpuSetLogLevel(WGPULogLevel_Warn);
    WGPUInstanceDescriptor idesc = WGPU_INSTANCE_DESCRIPTOR_INIT;
    g_ctx.instance = wgpuCreateInstance(&idesc);
    if (g_ctx.instance == NULL) return 0;
    WGPURequestAdapterCallbackInfo ai = WGPU_REQUEST_ADAPTER_CALLBACK_INFO_INIT;
    ai.mode = WGPUCallbackMode_AllowSpontaneous;
    ai.callback = on_adapter;
    // Backend selection (see docs/评估-GPU与Vulkan双后端.md): default unchanged
    // (wgpu picks D3D12 on Windows). NIUBEE_BACKEND=vulkan opts into the Vulkan
    // backend compiled into the same dll; when no Vulkan adapter/driver exists
    // we log and fall back to the default request - never hard-fail.
    const char *be = getenv("NIUBEE_BACKEND");
    int want_vulkan = (be != NULL && strcmp(be, "vulkan") == 0);
    if (want_vulkan) {
        WGPURequestAdapterOptions aopt = WGPU_REQUEST_ADAPTER_OPTIONS_INIT;
        aopt.backendType = WGPUBackendType_Vulkan;
        fprintf(stderr, "nh: requesting Vulkan backend (NIUBEE_BACKEND=vulkan)\n");
        wgpuInstanceRequestAdapter(g_ctx.instance, &aopt, ai);
        for (int i = 0; i < 1000000 && g_ctx.adapter == NULL; i++) wgpuInstanceProcessEvents(g_ctx.instance);
        if (g_ctx.adapter == NULL) {
            fprintf(stderr, "nh: no Vulkan adapter available; falling back to default backend\n");
            wgpuInstanceRequestAdapter(g_ctx.instance, NULL, ai);
            for (int i = 0; i < 1000000 && g_ctx.adapter == NULL; i++) wgpuInstanceProcessEvents(g_ctx.instance);
        }
    } else {
        wgpuInstanceRequestAdapter(g_ctx.instance, NULL, ai);
        for (int i = 0; i < 1000000 && g_ctx.adapter == NULL; i++) wgpuInstanceProcessEvents(g_ctx.instance);
    }
    if (g_ctx.adapter == NULL) return 0;
    WGPUDeviceDescriptor ddesc = WGPU_DEVICE_DESCRIPTOR_INIT;
    // Arc C: install the engine-wide uncaptured-error callback (the v29 slot
    // lives on the DEVICE descriptor - see render3d_common.h's section note).
    // ADDITIVE robustness change: Path-A errors that previously aborted the
    // process now log loudly + keep the counter; fail-closed lanes gate on
    // nh3d_error_gen(). Pattern-verified against this file's own init flow
    // (no windows toolchain on the verification machine - standing gap).
    ddesc.uncapturedErrorCallbackInfo.callback = nh3d_device_error_cb;
    // GPU texture compression arc 3 wave W2: request the compression families
    // the ADAPTER supports (O-10a: v29 gates compressed creation on the
    // DEVICE feature bits - a device created without them rejects compressed
    // textures even when the adapter supports them, probe-pinned). Adapter-
    // derived, never unconditional: an adapter lacking ETC2/ASTC (the typical
    // Windows D3D12 shape) requests nothing and keeps today's device creation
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

    WGPUSurfaceSourceWindowsHWND src = WGPU_SURFACE_SOURCE_WINDOWS_HWND_INIT;
    src.chain.sType = WGPUSType_SurfaceSourceWindowsHWND;
    src.hwnd = (void *)g_ctx.hwnd;
    src.hinstance = GetModuleHandleW(NULL);
    WGPUSurfaceDescriptor sdesc = WGPU_SURFACE_DESCRIPTOR_INIT;
    sdesc.nextInChain = (WGPUChainedStruct *)&src;
    g_ctx.surface = wgpuInstanceCreateSurface(g_ctx.instance, &sdesc);
    if (g_ctx.surface == NULL) return 0;
    WGPUSurfaceCapabilities caps;
    wgpuSurfaceGetCapabilities(g_ctx.surface, g_ctx.adapter, &caps);
    g_ctx.format = caps.formats[0];
    WGPUSurfaceConfiguration scfg = WGPU_SURFACE_CONFIGURATION_INIT;
    scfg.device = g_ctx.device;
    scfg.format = g_ctx.format;
    scfg.usage = WGPUTextureUsage_RenderAttachment;
    scfg.alphaMode = WGPUCompositeAlphaMode_Auto;
    scfg.presentMode = nh_present_mode();
    RECT rc;
    GetClientRect(g_ctx.hwnd, &rc);
    scfg.width = (uint32_t)(rc.right - rc.left);
    scfg.height = (uint32_t)(rc.bottom - rc.top);
    if (scfg.width == 0) scfg.width = (uint32_t)w;
    if (scfg.height == 0) scfg.height = (uint32_t)h;
    wgpuSurfaceConfigure(g_ctx.surface, &scfg);

    WGPUBufferDescriptor bdesc = WGPU_BUFFER_DESCRIPTOR_INIT;
    bdesc.size = 16;
    bdesc.usage = WGPUBufferUsage_Uniform | WGPUBufferUsage_CopyDst;
    g_ctx.uniform = wgpuDeviceCreateBuffer(g_ctx.device, &bdesc);
    bdesc.size = (uint64_t)NH_MAX_QUADS_VERTS * 8 * sizeof(float);
    bdesc.usage = WGPUBufferUsage_Vertex | WGPUBufferUsage_CopyDst;
    g_ctx.vbuf[0] = wgpuDeviceCreateBuffer(g_ctx.device, &bdesc);
    g_ctx.vbuf[1] = wgpuDeviceCreateBuffer(g_ctx.device, &bdesc);
    g_ctx.vbuf[2] = wgpuDeviceCreateBuffer(g_ctx.device, &bdesc);
    g_ctx.vb_done[0] = 1;
    g_ctx.vb_done[1] = 1;
    g_ctx.vb_done[2] = 1;
    g_ctx.vb_ix = 0;
    g_ctx.gi_amb = 0.22f;
    float res[4] = { (float)scfg.width, (float)scfg.height, g_ctx.gi_amb, 0 };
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
    cts.format = g_ctx.format;
    WGPUFragmentState fstate = WGPU_FRAGMENT_STATE_INIT;
    fstate.module = mod;
    fstate.entryPoint = sv("fs");
    fstate.targetCount = 1;
    fstate.targets = &cts;
    WGPURenderPipelineDescriptor rpd = WGPU_RENDER_PIPELINE_DESCRIPTOR_INIT;
    rpd.label = sv("nh-win-pipeline");
    rpd.layout = g_ctx.playout;
    rpd.vertex = vstate;
    rpd.fragment = &fstate;
    rpd.primitive.topology = WGPUPrimitiveTopology_TriangleList;
    g_ctx.pipeline = wgpuDeviceCreateRenderPipeline(g_ctx.device, &rpd);
    if (g_ctx.pipeline == NULL) return 0;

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


    g_ctx.ready = 1;
    return 1;
}

/// Filtered pump: only key, destroy and quit messages are dispatched.
/// Full-message pumping lets third-party IME hooks (seen crashing the first
/// Windows build: SogouPY.ime / PicFace64.dll in the fault stack) run their
/// own code inside our message path; this demo needs no IME, paint or
/// composition messages, so we never hand those to the dispatcher.
static void nh_pump_messages(void) {
    MSG msg;
    // Dispatch EVERY queued message. Filtering to only the key-message range
    // starves the rest of the queue -- notably the system's responsiveness
    // probe (WM_NULL) and WM_PAINT/mouse/size messages -- which makes Windows
    // mark the window "Not Responding" even though the render loop is running.
    while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
        if (msg.message == WM_QUIT) { g_ctx.quit = 1; continue; }
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
}

static void nh_rumble_clear(void);

int nh_begin_frame(void) {
    if (!g_ctx.ready) return 1;
    // Cap the loop near display refresh. FIFO present already paces us when it
    // blocks; this is the safety net for when it doesn't, so an uncapped loop
    // can't saturate a CPU core or over-present (which shows up as flicker).
    static double hz = 0.0, last_ms = 0.0;
    LARGE_INTEGER freq, cnt;
    QueryPerformanceFrequency(&freq);
    if (hz == 0.0) hz = (double)freq.QuadPart;
    QueryPerformanceCounter(&cnt);
    double now_ms = (double)cnt.QuadPart / hz * 1000.0;
    if (last_ms != 0.0 && now_ms - last_ms < 15.0) Sleep((DWORD)(15.0 - (now_ms - last_ms)));
    QueryPerformanceCounter(&cnt);
    last_ms = (double)cnt.QuadPart / hz * 1000.0;
    nh_rumble_clear();
    nh_pump_messages();
    if (g_ctx.quit) return 1;
    uint32_t w = g_ctx.client_w;
    uint32_t h = g_ctx.client_h;
    if (w == 0 || h == 0) {
        RECT rc;
        GetClientRect(g_ctx.hwnd, &rc);
        w = (uint32_t)(rc.right - rc.left);
        h = (uint32_t)(rc.bottom - rc.top);
        g_ctx.client_w = w;
        g_ctx.client_h = h;
    }
    if (w > 0 && h > 0) {
        // Reconfigure the swapchain when the client area changed (resize).
        static uint32_t cfg_w = 0, cfg_h = 0;
        if (w != cfg_w || h != cfg_h) {
            cfg_w = w;
            cfg_h = h;
            wgpuSurfaceUnconfigure(g_ctx.surface);
            WGPUSurfaceConfiguration scfg = WGPU_SURFACE_CONFIGURATION_INIT;
            scfg.device = g_ctx.device;
            scfg.format = g_ctx.format;
            scfg.usage = WGPUTextureUsage_RenderAttachment;
            scfg.alphaMode = WGPUCompositeAlphaMode_Auto;
            scfg.presentMode = nh_present_mode();
            scfg.width = w;
            scfg.height = h;
            wgpuSurfaceConfigure(g_ctx.surface, &scfg);
        }
        float res[4] = { (float)w, (float)h, g_ctx.gi_amb, 0 };
        wgpuQueueWriteBuffer(g_ctx.queue, g_ctx.uniform, 0, res, 16);
    }
    return 0;
}

int nh_submit_quads(const float *verts, uint64_t n) {
    if (!g_ctx.ready || n == 0) return 1;
    WGPUSurfaceTexture st = WGPU_SURFACE_TEXTURE_INIT;
    wgpuSurfaceGetCurrentTexture(g_ctx.surface, &st);
    if ((st.status != WGPUSurfaceGetCurrentTextureStatus_SuccessOptimal &&
         st.status != WGPUSurfaceGetCurrentTextureStatus_SuccessSuboptimal) || st.texture == NULL) {
        // Diagnose swapchain stalls: first few skips verbatim, then sampled.
        static long skip_n = 0;
        skip_n++;
        if (skip_n <= 5 || (skip_n % 300) == 0) {
            fprintf(stderr, "nh: acquire skip #%ld status=%d tex=%p\n", skip_n, (int)st.status, (void *)st.texture);
            fflush(stderr);
        }
        return 1;
    }
    uint64_t bytes = n * 8 * sizeof(float);
    if (bytes > (uint64_t)NH_MAX_QUADS_VERTS * 8 * sizeof(float)) return 1;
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
    return 0;
}

/// One-shot SFX playback (Windows): async PlaySound from a file path.
int nh_play(const char *path) {
    wchar_t w[512];
    MultiByteToWideChar(CP_UTF8, 0, path, -1, w, 512);
    return PlaySoundW(w, NULL, SND_FILENAME | SND_ASYNC) ? 1 : 0;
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
/// per-host field audit - R102: this windows context carries client_w/
/// client_h, ALREADY u32 - NO cast, mirroring this file's
/// nh3d_set_slot_texture_3d fill verbatim). Returns 1 when the texture bind
/// group is ready, 0 on refusal/failure. WINDOWS NOTE: replicated but NOT
/// compiled in the macOS arm64 dev loop (the standing per-host gap - the
/// vendor-win lib is absent here); the wrapper is a mechanical copy of the
/// mac shape with the windows field names.
int nh_upload_atlas_mips(const uint8_t *px, size_t px_len, uint32_t w, uint32_t h, uint32_t nlevels) {
    if (!g_ctx.ready || px == NULL || w == 0 || h == 0 || nlevels == 0) return 0;
    Nh3dHost hh;
    hh.device = g_ctx.device;
    hh.queue = g_ctx.queue;
    hh.scene_view = g_ctx.stview;
    hh.light_view = g_ctx.ltview;
    hh.atlas_view = g_ctx.aview;
    hh.sampler = g_ctx.asamp;
    hh.width = g_ctx.client_w;
    hh.height = g_ctx.client_h;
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
/// render target size is known (g_ctx.client_w/oh). Idempotent.
static int g_gi_ready = 0;
static void nh_gi_ensure(void) {
    if (g_gi_ready || g_ctx.client_w == 0 || g_ctx.client_h == 0) return;
    g_gi_ready = 1;
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    td.size = (WGPUExtent3D){ .width = (uint32_t)g_ctx.client_w, .height = (uint32_t)g_ctx.client_h, .depthOrArrayLayers = 1 };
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
    // Composite presents straight into the window swapchain, so its color
    // target must match the surface format (Bgra8UnormSrgb on Windows), not
    // the offscreen BGRA8Unorm used by the mac readback path. Mismatch here is
    // a fatal wgpu validation error ("Incompatible color attachments").
    ccts.format = g_ctx.format;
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

/// Pass 3: multiply-composite scene x light into the presentation target
/// (offscreen readback buffer on mac), then hand pixels to the caller.
// ---- Decoupled presentation: texture pool + blit pipeline ----
// Ported from host.m so Windows reports the engine's TRUE render rate in the
// HUD instead of the platform-paced present rate (the ~65fps symptom): K full
// instance+light+composite pipelines run per presented frame into rotating
// pool slots; nh_present_latest blits the newest completed slot. Queue-order
// submission guarantees a slot's composite finished before its blit reads it.
static const char kBlitWgsl[] =
    "struct VsOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f };\n"
    "@group(0) @binding(0) var pool_tex: texture_2d<f32>;\n"
    "@group(0) @binding(2) var samp: sampler;\n"
    "@vertex fn vs_blit(@location(0) corner: vec2f, @location(1) cuv: vec2f) -> VsOut {\n"
    "    var o: VsOut; o.pos = vec4f(corner, 0.0, 1.0); o.uv = cuv; return o;\n"
    "}\n"
    "@fragment fn fs_blit(i: VsOut) -> @location(0) vec4f { return textureSample(pool_tex, samp, vec2f(i.uv.x, 1.0 - i.uv.y)); }\n";

#define NH_POOL 4
static WGPUTexture g_pool[NH_POOL] = { 0 };
static WGPUTextureView g_poolview[NH_POOL] = { 0 };
static WGPUBindGroup g_pbg[NH_POOL] = { 0 };
static WGPURenderPipeline g_bpipe = NULL;
static WGPUBindGroupLayout g_bplayout_layout = NULL;
static WGPUPipelineLayout g_bplayout = NULL;
static int g_pool_ready = 0;
static uint32_t g_comp_slot = 0;

static int nh_pool_ensure(void) {
    if (g_pool_ready) return 1;
    WGPUTextureDescriptor td = WGPU_TEXTURE_DESCRIPTOR_INIT;
    td.size = (WGPUExtent3D){ .width = g_ctx.client_w, .height = g_ctx.client_h, .depthOrArrayLayers = 1 };
    // Pool format matches the composite target (= surface format windowed), so
    // sampling it back through the blit round-trips identically.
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

int nh_composite(void) {
    if (!g_ctx.ready || g_ctx.cpipeline == NULL || g_ctx.cbg == NULL) return 1;
    // Decoupled mode (Windows default): composite into the next pool slot and
    // let nh_present_latest hand the newest completed frame to the surface.
    nh_gi_ensure();
    if (!nh_pool_ensure()) return 1;
    {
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


// --- Gamepad via XInput (dynamically loaded; absent dll => zeros) ----------
#include <xinput.h>

static DWORD (*g_xget)(DWORD, XINPUT_STATE *) = NULL;
static DWORD (*g_xset)(DWORD, const XINPUT_VIBRATION *) = NULL;
static unsigned long long g_rumble_until = 0;

static void xinput_ensure(void) {
    if (g_xget != NULL) return;
    const wchar_t *names[3] = { L"xinput1_4.dll", L"xinput1_3.dll", L"xinput9_1_0.dll" };
    for (int i = 0; i < 3 && g_xget == NULL; i++) {
        HMODULE h = LoadLibraryW(names[i]);
        if (h != NULL) {
            g_xget = (DWORD (*)(DWORD, XINPUT_STATE *))GetProcAddress(h, "XInputGetState");
            g_xset = (DWORD (*)(DWORD, const XINPUT_VIBRATION *))GetProcAddress(h, "XInputSetState");
        }
    }
}

/// Clears an expired rumble pulse; called each frame from nh_begin_frame.
static void nh_rumble_clear(void) {
    if (g_rumble_until != 0 && GetTickCount64() >= g_rumble_until) {
        g_rumble_until = 0;
        if (g_xset != NULL) {
            XINPUT_VIBRATION v;
            ZeroMemory(&v, sizeof(v));
            g_xset(0, &v);
        }
    }
}

/// Dual-rumble pulse of `ms` milliseconds; auto-cleared in nh_begin_frame.
void nh_rumble(int ms, float strong, float weak) {
    xinput_ensure();
    if (g_xset == NULL) return;
    XINPUT_VIBRATION v;
    ZeroMemory(&v, sizeof(v));
    v.wLeftMotorSpeed = (WORD)(strong * 65535.0f);
    v.wRightMotorSpeed = (WORD)(weak * 65535.0f);
    g_xset(0, &v);
    g_rumble_until = GetTickCount64() + (unsigned long long)ms;
}

uint64_t nh_gamepad_buttons(void) {
    xinput_ensure();
    if (g_xget == NULL) return 0;
    XINPUT_STATE st;
    ZeroMemory(&st, sizeof(st));
    if (g_xget(0, &st) != 0) return 0;
    uint64_t m = 0;
    if (st.Gamepad.wButtons & XINPUT_GAMEPAD_A) m |= 1u;
    if (st.Gamepad.wButtons & XINPUT_GAMEPAD_B) m |= 2u;
    return m;
}

int nh_gamepad_axes(float *out, int n) {
    xinput_ensure();
    for (int i = 0; i < n; i++) out[i] = 0.0f;
    if (g_xget == NULL || n < 2) return 0;
    XINPUT_STATE st;
    ZeroMemory(&st, sizeof(st));
    if (g_xget(0, &st) != 0) return 0;
    out[0] = (float)st.Gamepad.sThumbLX / 32768.0f;
    out[1] = (float)st.Gamepad.sThumbRX / 32768.0f;
    return 2;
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

/// Windowed pass 3 alias (win composite already presents the swapchain).
int nh_present(void) { return nh_composite(); }

/// Capability probe: the Windows host presents inside nh_composite (swapchain),
/// so the decoupled pool/blit path is mac-only for now. 0 => callers use the
/// classic single-pipeline-per-frame path.
int nh_has_decoupled(void) { return 1; }

/// Unused when nh_has_decoupled() == 0 (symbol must exist for the linker).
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_draw_mesh(&h, verts, nv, idx, ni, view_proj, light, ambient, clear_first);
}

// Arc C part 12: the GPU TANGENT-lane draw entry (stride-48 stream from
// runtime/mesh3d.blood's mesh_flatten_tan; split-when-inert routing - see
// render3d_common.h's ARC-C-PART-12 section). Same g_ctx fill shape as the
// R96 wrappers (the per-host field audit - R102: win client_w/client_h are
// ALREADY uint32_t - NO cast; mac/linux ow/oh carry the cast). ADDITIVE ONLY
// - no existing symbol changes.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_set_material_nrm_scale(&h, scale);
}

// Arc C part 14: the GPU MULTI-UV-lane draw entry (stride-60 stream from
// runtime/mesh3d.blood's mesh_flatten_uv1; split-when-inert routing + the
// refuse-on-requested-but-failed activation - see render3d_common.h's
// ARC-C-PART-14 section). Same g_ctx fill shape as the R96 wrappers (the
// per-host field audit - R102: win client_w/client_h are ALREADY uint32_t -
// NO cast; mac/linux ow/oh carry the cast). ADDITIVE ONLY - no existing symbol
// changes.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_set_slot_uv1(&h, kind, on);
}

// Arc C part 16: the base-color texCoord routing setter wrapper (the R102
// field audit: win client_w/client_h ALREADY u32 - NO cast; the sibling shape
// verbatim).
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_set_material_base_tex_uv1(&h, on);
}

// Arc C deepening part 22 (W3 closure): the base-texture-presence setter wrapper
// for the texCoord-0 third state (the sibling shape verbatim; the R102 field
// audit: win client_w/client_h ALREADY u32 - NO cast).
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_set_material_base_tex0(&h, on);
}

// ---- U2 route B signed-off depth lane (round 96): Blood-facing wrappers ----
// Same g_ctx fill shape as nh_draw_mesh_3d above; the sign-off contract lives
// in render3d_common.h. ADDITIVE ONLY - no existing symbol changes. NOTE: the
// Windows host lacks the offscreen readback family (nh_init_offscreen /
// nh_copy_pixels / nh_pixel_bytes), so these entries render into the window
// target here and end-to-end PIXEL verification stays mac/linux-only (same
// convention as the missing-offscreen-family gap); they are real wrappers,
// not "unavailable" stubs, because the windowed 3D path exists on this host.

/// Signed-off depth capability probe (bit0 = depth-stencil path live; 0 =
/// unavailable, fail closed). Returns 0 before window init.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_draw_mesh_list(&h, verts, nv, idx, ni, vert_off, vert_n,
                               idx_off, idx_n, nmesh, view_proj, light, ambient, clear_first);
}

/// U2 sampleable-depth sign-off, round 98: depth-sampling pass into the scene
/// target (see render3d_common.h nh3d_depth_sample). Returns 0 on success,
/// 1 on failure or unready host. Same g_ctx fill shape as the R96 wrappers;
/// win lacks the offscreen readback family, so end-to-end PIXEL verification
/// stays mac/linux-only (same convention as the R96 depth wrappers above).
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_depth_sample(&h);
}

/// U2 depth-readback sign-off, round 99: exact f32 depth copy-readback (see
/// render3d_common.h nh3d_depth_readback). Returns the number of samples
/// written (>0) on success, 0 on failure/refusal (fail closed). Mirrors the
/// mac wrapper's g_ctx fill shape (win/linux mirrors are UNVERIFIED here -
/// only the macOS leg runs in scripts/host-depth-check.sh; win also lacks
/// the offscreen readback family per the check-script header).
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_depth_readback(&h, out, max_samples);
}

// ---- U2 GPU shadow map (round 100): Blood-facing wrappers ------------------
// Same g_ctx fill shape as the R96-R99 wrappers; the sign-off contract lives
// in render3d_common.h. ADDITIVE ONLY - no existing symbol changes. WINDOWS
// MIRROR UNVERIFIED (no Windows build/run available in this workspace; win
// also lacks the offscreen readback family, so end-to-end PIXEL verification
// stays mac/linux-only per the check-script header).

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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_shadow_render(&h, verts, nv, idx, ni, vert_off, vert_n,
                              idx_off, idx_n, nmesh, clear_first);
}

/// Round 100: exact f32 light-space depth readback of the SHADOW texture (see
/// render3d_common.h nh3d_shadow_readback). Returns the number of samples
/// written (>0) on success, 0 on failure/refusal (fail closed). Same g_ctx
/// fill shape as the R96-R99 wrappers. WINDOWS MIRROR UNVERIFIED.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_shadow_readback(&h, out, max_samples);
}

/// Round 100 Phase B: comparison-sampling shadow visualization pass (see
/// render3d_common.h nh3d_shadow_viz). Renders one screen-space quad per
/// world-space probe at the probe's main-view screen position; each fragment
/// samples the shadow texture via textureSampleCompare (Less + documented
/// light-ward bias) and writes the shadow factor as grayscale into the scene
/// target. Returns 0 on success, 1 on failure or unready host. Same g_ctx
/// fill shape as the R96-R99 wrappers. WINDOWS MIRROR UNVERIFIED.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_shadow_viz(&h, probes, nprobes, view_proj);
}

// ---- Shadow light/volume configurability (post-round-100 follow-up) --------
// Same g_ctx fill shape as the R96-R100 wrappers above; the sign-off contract
// lives in render3d_common.h (nh3d_shadow_set_light / nh3d_shadow_set_volume).
// ADDITIVE ONLY - no existing symbol changes. Parameter names avoid the
// windows.h near/far macros (z_near/z_far) so this copy stays textually
// identical to the mac/linux mirrors apart from the g_ctx dimension fields.

/// Post-round-100: configure the SHADOW light direction (module state; the
/// shading light stays PER-DRAW via the draw entries' `light` parameter -
/// callers wanting consistent shadows pass the same direction to both). Any
/// nonzero direction toward the light, normalized C-side; a successful set
/// clears the shadow target to all-lit when the resources are live (documented
/// invalidation policy). Returns 0 on success, 1 on refusal (unready host,
/// NULL/zero-length/non-finite direction) or post-update clear failure.
/// WINDOWS MIRROR UNVERIFIED.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_shadow_set_light(&h, dir);
}

/// Post-round-100: configure the ORTHOGRAPHIC light volume (explicit
/// parameters - predictability over auto-fit; see render3d_common.h).
/// half_extent > 0, z_near >= 0, z_far > z_near; defaults (8/8/40) apply
/// until called. Same invalidation policy as nh3d_shadow_set_light_3d (clear
/// to all-lit on success). Returns 0 on success, 1 on refusal (unready host,
/// invalid parameters) or post-update clear failure. WINDOWS MIRROR UNVERIFIED.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_shadow_set_volume(&h, half_extent, z_near, z_far);
}

/// Round 102 core-mediated depth-consuming post-FX: depth-based fog (see
/// render3d_common.h nh3d_postfx_depth_fog). Samples the scene depth texture,
/// linearizes each fragment's stored depth to view distance, and blends the
/// scene color toward `fog_rgb` by the documented linear-ramp factor into the
/// scene target (premultiplied blend; loadOp=Load). Returns 0 on success, 1 on
/// refusal or unready host. Same g_ctx fill shape as the R96-R100 wrappers.
/// Parameter names avoid the windows.h near/far macros so the mirrored win/linux
/// copies stay textually identical. WINDOWS MIRROR UNVERIFIED.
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
    h.width = (uint32_t)g_ctx.client_w;
    h.height = (uint32_t)g_ctx.client_h;
    return nh3d_postfx_depth_fog(&h, density, fog_z_near, fog_z_far,
                                 proj_z_near, proj_z_far, fog_rgb);
}

// ---- U2 PCF soft shadows (round 103) ----------------------------------------
// Same g_ctx fill shape as the R96-R102 wrappers above; the sign-off contract
// lives in render3d_common.h (nh3d_shadow_set_pcf / nh3d_shadow_viz_pcf).
// ADDITIVE ONLY - no existing symbol changes. Parameter names avoid the
// windows.h macro namespace (the z_near/z_far lesson). FIELD-NAME NOTE (the
// round-102 lesson - THE Windows build failure of that round was a fog wrapper
// copying the Linux context's ow/oh field names): this host's context carries
// the client-area size as client_w/client_h (uint32_t) - verified against THIS
// file's NHCtx struct below the includes; the mac/linux contexts use ow/oh
// instead and their copies reflect that. The direct (uncast) assignments match
// this file's existing nh3d_shadow_viz_3d sibling (client_w/client_h are
// already uint32_t).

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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_shadow_viz_pcf(&h, probes, nprobes, view_proj, radius);
}

// ---- U2 GPU-lane PBR (round 107): Blood-facing wrappers ---------------------
// Same g_ctx fill shape as the R96-R104 wrappers - width/height from THIS
// file's NHCtx client_w/client_h (verified against the struct, NOT a
// mechanical copy: the mac/linux contexts use ow/oh instead, cast to u32);
// the sign-off contract lives in render3d_common.h's PBR section. ADDITIVE
// ONLY - no existing symbol changes.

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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
/// round-107 wrappers above (FIELD-NAME NOTE, the round-102 lesson - THE
/// Windows build failure of that round was a fog wrapper copying the Linux
/// context's ow/oh field names): this host's context carries the client-area
/// size as client_w/client_h (uint32_t, NO cast - verified against THIS file's
/// NHCtx struct); the mac/linux contexts use ow/oh instead and their copies
/// reflect that. The sign-off contract lives in render3d_common.h's PBR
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
/// round-107 wrappers above (FIELD-NAME NOTE, the round-102 lesson: this win
/// context carries client_w/client_h ALREADY uint32_t - NO cast, unlike the
/// mac/linux ow/oh fields); the sign-off contract lives in render3d_common.h's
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
/// NOTE, the round-102 lesson - this host's context carries client_w/client_h
/// as uint32_t, NO cast; the mac/linux contexts use ow/oh instead and their
/// copies reflect that); the sign-off contract lives in render3d_common.h's
/// ROUND-135 section. ADDITIVE ONLY - no existing symbol changes. Pattern-
/// verified against this file's own wrappers (no windows toolchain on the
/// verification machine - standing gap).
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    hh.width = g_ctx.client_w;
    hh.height = g_ctx.client_h;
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
// R102: this windows context carries client_w/client_h, ALREADY u32 - NO
// cast, mirroring this file's nh3d_set_slot_texture_3d fill verbatim).
// Returns 0 on success, 1 on refusal/failure. See render3d_common.h's
// SLOT-LANE FULL MIPMAP-CHAIN UPLOAD section. WINDOWS NOTE: replicated but
// NOT compiled in the macOS arm64 dev loop (the standing per-host gap - the
// vendor-win lib is absent here); the wrapper is a mechanical copy of the
// mac shape with the windows field names.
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
    hh.width = g_ctx.client_w;
    hh.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_clear_slot_texture(&h, kind);
}

// GPU texture compression arc 3 wave W2: standalone compressed-upload PROBE
// (r223 spec section 6.3; the host.m copy of this note carries the full
// contract). fmt = the Vulkan format enum from the KTX2 parser's pinned
// table; px carries the level-image bytes; lvl_off/lvl_len are the per-level
// byte ranges (off_n/len_len their array lengths - arrays shorter than
// nlevels refuse BEFORE any indexing). SEMANTICS: self-contained PROBE - the
// texture is created, uploaded, polled and RELEASED here; consumption goes
// through nh3d_set_slot_texture_compressed_3d. Returns a TC_* code (0 = ok).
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
    hh.width = (uint32_t)g_ctx.client_w;
    hh.height = (uint32_t)g_ctx.client_h;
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
// COMPRESSED blocks instead of RGBA8; the host.m copy of this note carries
// the full contract). Same KIND encoding + lifecycle (rollback-safe). The
// upload core + lifecycle live ONCE in render3d_common.c. Returns a TC_*
// code (0 = success).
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
    hh.width = (uint32_t)g_ctx.client_w;
    hh.height = (uint32_t)g_ctx.client_h;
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
// shape as the R96 wrappers (the per-host field audit - R102: this WINDOWS
// context carries client_w/client_h as uint32_t - NO cast, the standing
// lesson). Returns 0 on success, 1 on refusal/failure. See
// render3d_common.h's ARC-C-PART-13 section.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_set_atlas_sampler(&h, wrap_s, wrap_t, min_filter, mag_filter);
}

// Arc C part 13: the GPU-lane ATLAS-SAMPLER clear setter (restore the host's
// shared sampler; idempotent - clearing the already-default state is rc 0 with
// NO work). Same g_ctx fill shape as the R96 wrappers (R102 field audit:
// client_w/client_h, NO cast). Returns 0 on success, 1 on refusal/failure.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_clear_atlas_sampler(&h);
}

// Arc C part 13: the GPU-lane SLOT-SAMPLER setter (per-kind user sampler
// REPLACES the host's shared sampler at the kind's slot-sampler binding).
// KIND mirrors the runtime GLTF_SLOT_* numbering EXACTLY (0 = MR, 1 = NRM,
// 2 = OCC, 3 = EMI; anything else refuses closed). The sampler lifecycle is
// INDEPENDENT of the pixel lifecycle (a sampler change never re-uploads
// pixels). Same g_ctx fill shape as the R96 wrappers (R102 field audit:
// client_w/client_h, NO cast). Returns 0 on success, 1 on refusal/failure.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_set_slot_sampler(&h, kind, wrap_s, wrap_t, min_filter, mag_filter);
}

// Arc C part 13: the GPU-lane SLOT-SAMPLER clear setter (restore the host's
// shared sampler for one kind; idempotent). Same KIND encoding + validation as
// nh3d_set_slot_sampler_3d. Same g_ctx fill shape (R102 field audit:
// client_w/client_h, NO cast). Returns 0 on success, 1 on refusal/failure.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
/// lesson: the Windows context uses client_w/client_h - already u32, NO cast -
/// while mac/linux carry ow/oh and cast); the sign-off contract lives in
/// render3d_common.h's PART-10 section. ADDITIVE ONLY - no existing symbol
/// changes. PATTERN-VERIFIED against host.m/host_linux.c; NOT COMPILED on this
/// macOS arm64 host (the standing win/linux gap - documented honestly).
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_set_skin_texture(&h, enabled);
}

/// Arc C deepening part 33 (slot-consumption shading-model feature on the
/// deferred lanes): the SKINNING-lane EMI-slot CONSUMPTION gate setter wrapper
/// (module state; DEFAULT OFF = byte-inert). Same g_ctx fill shape as the
/// nh3d_set_skin_texture_3d wrapper above (FIELD-NAME NOTE, the round-102
/// lesson: the Windows context uses client_w/client_h - already u32, NO cast -
/// while mac/linux carry ow/oh and cast). `enabled`: 0 = off, 1 = on (other
/// values refused - the nh3d_set_material_pbr convention). NO invalidation clear
/// (consumption, not contents). Returns 0 on success, 1 on refusal (unready
/// host, out-of-domain enabled). The sign-off contract lives in
/// render3d_common.h's part-33 section. ADDITIVE ONLY - no existing symbol
/// changes. PATTERN-VERIFIED against host.m/host_linux.c; NOT COMPILED on this
/// macOS arm64 host (the standing win/linux gap - documented honestly).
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_set_skin_emi_slot(&h, enabled);
}

// ---- Arc C: user-editable fragment shaders ----------------------------------
// Same g_ctx fill shape as the R96-R112 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson - THE Windows build failure of that round was a fog wrapper
// copying the Linux context's ow/oh field names): this host's context carries
// the client-area size as client_w/client_h (uint32_t, NO cast - verified
// against THIS file's NHCtx struct); the mac/linux contexts use ow/oh instead
// and their copies reflect that. ADDITIVE ONLY - no existing symbol changes.
// The sign-off contracts live in render3d_common.h's Arc C section. Pattern-
// verified against this file's own wrappers (no windows toolchain on the
// verification machine - standing gap).

/// Arc C: register/replace the user FRAGMENT WGSL source (module state; CPU-
/// side only - NO GPU work, NO compile here; the compile is lazy at the first
/// draw with the knob ON and GATED on the engine-wide error counter, failing
/// the DRAW closed on any validation error). `src`/`len`: the source bytes
/// (non-empty, <= NH3D_USER_SHADER_MAX = 65536, UTF-8 text; the length form
/// is authoritative). FAIL-CLOSED: NULL/unready host, NULL src, empty or
/// over-cap source -> rc 1 with NO state mutation (the previous registration
/// stays intact). Returns 0 on success, 1 on refusal.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_set_user_shader(&h, (const char *)src, len);
}

/// Arc C: the user-fragment opt-in knob (module state; DEFAULT OFF = the
/// built-in variants everywhere, byte-identical). enabled: 0 = off, 1 = on
/// (other values refused); while ON the user pipeline variant supersedes
/// PBR/cascade/PCF (documented precedence). A rejected compile fails the DRAW
/// closed (rc 1), never the default path. Returns 0 on success, 1 on refusal.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_use_user_shader(&h, enabled);
}

// ---- R253 (user uniforms, wave 2): the USER UNIFORM SETTERS ------------------
// Same g_ctx fill shape as the R96-R112 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson - THE Windows build failure of that round was a fog wrapper
// copying the Linux context's ow/oh field names): this host's context carries
// the client-area size as client_w/client_h (uint32_t, NO cast - verified
// against THIS file's NHCtx struct); the mac/linux contexts use ow/oh instead
// and their copies reflect that. ADDITIVE ONLY - no existing symbol changes.
// The sign-off contracts live in render3d_common.h's Arc C section (the two
// R253 declarations + the conventions table's USER UNIFORMS item). Pattern-
// verified against this file's own wrappers (no windows toolchain on the
// verification machine - standing gap).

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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_set_user_uniform_tint(&h, tr, tg, tb, ta);
}

// ---- R254 (per-draw materials, wave 1): the MATERIAL SLOT family -------------
// Same g_ctx fill shape as the R96-R112 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson - THE Windows build failure of that round was a fog wrapper
// copying the Linux context's ow/oh field names): this host's context carries
// the client-area size as client_w/client_h (uint32_t, NO cast - verified
// against THIS file's NHCtx struct); the mac/linux contexts use ow/oh instead
// and their copies reflect that. ADDITIVE ONLY - no existing symbol changes.
// The sign-off contracts live in render3d_common.h's R254 section. Pattern-
// verified against this file's own wrappers (no windows toolchain on the
// verification machine - standing gap).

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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_upload_texture_array(&h, px, (uint32_t)w, (uint32_t)h, (uint32_t)nlayers);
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
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_use_texture_array_slot(&h, idx);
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
    Nh3dHost h;
    h.device = g_ctx.device;
    h.queue = g_ctx.queue;
    h.scene_view = g_ctx.stview;
    h.light_view = g_ctx.ltview;
    h.atlas_view = g_ctx.aview;
    h.sampler = g_ctx.asamp;
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_clear_texture_array(&h);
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_use_material_slot(&h, slot);
}

// ---- Arc C MRT deepening: multiple render targets ---------------------------
// Same g_ctx fill shape as the R96-R112 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson - THE Windows build failure of that round was a fog wrapper
// copying the Linux context's ow/oh field names): this host's context carries
// the client-area size as client_w/client_h (uint32_t, NO cast - verified
// against THIS file's NHCtx struct); the mac/linux contexts use ow/oh instead
// and their copies reflect that. ADDITIVE ONLY - no existing symbol changes.
// The sign-off contracts live in render3d_common.h's MRT section. Pattern-
// verified against this file's own wrappers (no windows toolchain on the
// verification machine - standing gap).

/// Arc C MRT: the two-target opt-in knob (module state; DEFAULT OFF = the
/// single-target variants everywhere, byte-identical). enabled: 0 = off, 1 =
/// on (other values refused); while ON the next main-pipeline draw uses the
/// lazily created two-target pipeline variant (TOP PRECEDENCE over
/// USER/PBR/cascade/PCF - those knobs are ignored while MRT is ON; documented
/// decision). An OFF->ON transition clears the failure latch (the recovery
/// path). A rejected creation fails the DRAW closed (rc 1), never the default
/// path. Returns 0 on success, 1 on refusal (unready host, enabled outside
/// {0,1}).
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_mrt_readback(&h, out, max_bytes);
}

// ---- Arc C compute deepening: GPU compute pipelines ---------------------------
// Same g_ctx fill shape as the R96-R112 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson - THE Windows build failure of that round was a fog wrapper
// copying the Linux context's ow/oh field names): this host's context carries
// the client-area size as client_w/client_h (uint32_t) - verified against THIS
// file's NHCtx struct; the mac/linux contexts use ow/oh instead and their
// copies reflect that. ADDITIVE ONLY - no existing symbol changes. The sign-off
// contracts live in render3d_common.h's compute section (the Phase-0 probe
// record + conventions table + failure contract). NOTE: the compute CORE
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_compute_transform(&h, in, n, out);
}

// ---- Arc C compute+render interop (deepening part 2) ----------------------------
// Same g_ctx fill shape as the R96-R126 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson - THE Windows build failure of that round was a fog wrapper
// copying the Linux context's ow/oh field names): this host's context carries
// the client-area size as client_w/client_h (uint32_t) - verified against THIS
// file's NHCtx struct; the mac/linux contexts use ow/oh instead and their
// copies reflect that. ADDITIVE ONLY - no existing symbol changes. The sign-off
// contracts live in render3d_common.h's interop section (the Phase-0 probe
// record + conventions table + failure contract). NOTE: the bridge CORE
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_compute_view_render(&h, clear_first);
}

// ---- Arc C stateful particle integrator + consumer (deepening part 3) ----------
// Same g_ctx fill shape as the R96-R127 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson - THE Windows build failure of that round was a fog wrapper
// copying the Linux context's ow/oh field names): this host's context carries
// the client-area size as client_w/client_h (uint32_t) - verified against THIS
// file's NHCtx struct; the mac/linux contexts use ow/oh instead and their
// copies reflect that. ADDITIVE ONLY - no existing symbol changes. The sign-off
// contracts live in render3d_common.h's particle section (the Phase-0 probe
// record + conventions table + failure contract). NOTE: the particle CORE
// entries require ONLY device+queue (seed/step/readback/to_texture) or the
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_compute_particles_view_render(&h, n, clear_first);
}

// ---- Arc C deepening part 4: tiled particle field pass + indirect dispatch ----
// Same g_ctx fill shape as the R96-R128 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson - THE Windows build failure of that round was a fog wrapper
// copying the Linux context's ow/oh field names): this Windows context carries
// client_w/client_h (uint32_t) - verified against THIS file's NHCtx struct, NO
// cast needed. ADDITIVE ONLY - no existing symbol changes. The sign-off
// contracts live in render3d_common.h's part-4 section (the Phase-0 probe
// verdicts; conventions table; failure contract). NOTE: cover keeps the R126
// compute-lane prerequisite (device+queue ONLY - render-independent);
// cover_view_render rides the standard draw class; step_indirect keeps the
// compute-lane prerequisite like step. These wrappers still fill the full
// context (house pattern) so the lane rides the same init path as every other
// lane. PATTERN-VERIFIED against this file's own wrappers; NOT compiled here
// (the standing win/linux gap - documented honestly in the arc report).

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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_compute_particles_step_indirect(&h, dt, gx, gy, bounds);
}

// ---- Arc C deepening part 5: GPU skinning consumer -------------------------------
// Same g_ctx fill shape as the R96-R129 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson: this Windows context carries client_w/client_h (uint32_t) - NO cast (the round-102 lesson) - verified against
// THIS file's NHCtx struct; the other hosts' copies reflect their own field
// names). ADDITIVE ONLY - no existing symbol changes. The sign-off contracts
// live in render3d_common.h's part-5 section (the Phase-0 probe verdicts - the
// compute-written bone-matrix SUPPORT verdict + capacity math, the consumption-
// path choice, the intra-frame chaining verdict, the error matrix; conventions
// table; failure contract). NOTE: setup/pose/readback keep the R126 compute-
// lane prerequisite (device+queue ONLY - render-independent); render rides the
// standard draw class. These wrappers still fill the full context (house
// pattern) so the lane rides the same init path as every other lane.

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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
/// queue) ONLY. Returns 0 on success, 1 on refusal. FIELD-NAME NOTE (the
/// round-102 lesson): this host's context carries the client size as
/// client_w/client_h (UINT32 fields - NO cast; the mac/linux hosts carry ow/oh
/// as int and DO cast).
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_compute_skin_render(&h, vp, color, light, ambient, clear_first);
}

// ---- Shadow comparison-bias / eye-distance state knobs (round 104) ---------
// Same g_ctx fill shape as the R96-R103 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson - THE Windows build failure of that round was a fog wrapper
// copying the Linux context's ow/oh field names): this host's context carries
// the client-area size as client_w/client_h (uint32_t) - verified against THIS
// file's NHCtx struct; the mac/linux contexts use ow/oh instead and their
// copies reflect that. ADDITIVE ONLY - no existing symbol changes. The
// sign-off contracts live in render3d_common.h (nh3d_shadow_set_bias /
// nh3d_shadow_set_eye_dist).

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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_shadow_set_eye_dist(&h, dist);
}

// ---- Shadow-map resolution configurability (post-round-104 follow-up) ------
// Same g_ctx fill shape as the R96-R104 wrappers above (FIELD-NAME NOTE, the
// round-102 lesson - THE Windows build failure of that round was a fog wrapper
// copying the Linux context's ow/oh field names): this host's context carries
// the client-area size as client_w/client_h (uint32_t) - verified against THIS
// file's NHCtx struct; the mac/linux contexts use ow/oh instead and their
// copies reflect that. ADDITIVE ONLY - no existing symbol changes. The sign-off
// contract lives in render3d_common.h (nh3d_shadow_set_resolution). MIRROR
// UNVERIFIED (no Windows build/run available in this workspace; win wrappers
// are textually mirrored from the verified mac/linux copies with the
// client_w/client_h field substitution, the R102/R103/R104 pattern).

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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_shadow_set_resolution(&h, res);
}

// ---- Multi-light shadow slots (post-round-108 follow-up) ---------------------
// Same g_ctx fill shape as the R96-R105 wrappers above (// round-102 lesson: this host's context carries the offscreen/window size as
// client_w/client_h - verified against THIS file's WinCtx struct (native u32 - NO cast; the mac/Linux contexts use ow/oh (int) and their copies cast).
// ADDITIVE ONLY - no existing symbol changes. The sign-off contracts live in
// render3d_common.h's multi-light section; parameter names avoid the windows.h
// near/far macros (the z_near/z_far lesson) so the mirrored copies stay
// textually identical. WINDOWS MIRROR UNVERIFIED.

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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_shadow_render_at(&h, verts, nv, idx, ni, vert_off, vert_n,
                                 idx_off, idx_n, nmesh, clear_first, slot);
}

/// Arc C deepening part 25 (skinned-as-caster): render the skinning COMPUTE
/// lane's output into the SLOT-0 shadow target as a depth caster (the Godot
/// skinned-mesh-shadow-casting parity item). PRECONDITION: a successful
/// nh3d_compute_skin_pose_3d precedes (the pre-pose form refuses closed C-
/// side). Returns 0 on success, 1 on refusal/failure or unready host.
/// FIELD AUDIT (the R102 lesson): client_w/client_h are ALREADY u32 - NO cast.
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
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
    h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;
    return nh3d_draw_mesh_list_at(&h, verts, nv, idx, ni, vert_off, vert_n,
                                  idx_off, idx_n, nmesh, view_proj, light, ambient,
                                  clear_first, light_slot);
}

// ---- GPU-lane cascaded shadow maps (post-round-109 follow-up) -----------------
// Same g_ctx fill shape as the R96-R108 wrappers above (round-102 lesson: this
// host's context carries the client-area size as client_w/client_h - native
// u32, NO cast - verified against THIS file's NHCtx struct, NOT a mechanical
// copy; the mac/linux contexts use ow/oh (int, cast u32) instead and their
// copies reflect that). ADDITIVE ONLY - no existing symbol changes.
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
        h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;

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
        h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;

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
        h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;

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
        h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;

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
        h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;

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
        h.width = g_ctx.client_w;
    h.height = g_ctx.client_h;

    return nh3d_shadow_cascade_readback_at(&h, out, max_samples, slot, range);
}

uint32_t nh_keys(void) { return g_ctx.keys; }
int nh_should_quit(void) { return g_ctx.quit; }
void nh_shutdown(void) { g_ctx.ready = 0; }

// ---- FPS mouse input contract ----
float nh_mouse_dx(void) { float v = g_mouse_dx; g_mouse_dx = 0.0f; return v; }
float nh_mouse_dy(void) { float v = g_mouse_dy; g_mouse_dy = 0.0f; return v; }
uint32_t nh_mouse_buttons(void) { return g_mouse_btns; }
