// M0 phase-3 probe: proves wgpu-native v29 (macOS arm64, Metal backend) is
// usable from a C ABI consumer on this machine: instance -> adapter -> device
// -> storage buffer -> WGSL compute dispatch -> readback verification.
// The NiubeeGame engine backend will bind this same C ABI from Blood via
// `extern service` + `@repr(C)` (see `blood guide ffi`).
#include <webgpu/webgpu.h>
#include <webgpu/wgpu.h>
#include <stdio.h>
#include <string.h>
#include <stdbool.h>

static WGPUAdapter g_adapter = NULL;
static WGPUDevice g_device = NULL;
static volatile bool g_mapped = false;

static void on_map(WGPUMapAsyncStatus status, WGPUStringView message, void *u1, void *u2) {
    (void)u1; (void)u2;
    if (status != WGPUMapAsyncStatus_Success) {
        fprintf(stderr, "map failed\n");
    }
    g_mapped = true;
}

static void on_adapter(WGPURequestAdapterStatus status, WGPUAdapter adapter,
                       WGPUStringView message, void *u1, void *u2) {
    (void)u1; (void)u2;
    if (status != WGPURequestAdapterStatus_Success) {
        fprintf(stderr, "adapter request failed\n");
    }
    g_adapter = adapter;
}

static void on_device(WGPURequestDeviceStatus status, WGPUDevice device,
                      WGPUStringView message, void *u1, void *u2) {
    (void)u1; (void)u2;
    if (status != WGPURequestDeviceStatus_Success) {
        fprintf(stderr, "device request failed\n");
    }
    g_device = device;
}

static WGPUStringView sv(const char *s) {
    WGPUStringView v;
    v.data = s;
    v.length = strlen(s);
    return v;
}

int main(void) {
    WGPUInstanceDescriptor idesc = WGPU_INSTANCE_DESCRIPTOR_INIT;
    WGPUInstance instance = wgpuCreateInstance(&idesc);
    if (instance == NULL) { fprintf(stderr, "FAIL: no instance\n"); return 1; }

    WGPURequestAdapterCallbackInfo ai = WGPU_REQUEST_ADAPTER_CALLBACK_INFO_INIT;
    ai.mode = WGPUCallbackMode_AllowSpontaneous;
    ai.callback = on_adapter;
    WGPUFuture fa = wgpuInstanceRequestAdapter(instance, NULL, ai);
    (void)fa;
    for (int i = 0; i < 1000000 && g_adapter == NULL; i++) {
        wgpuInstanceProcessEvents(instance);
    }
    if (g_adapter == NULL) { fprintf(stderr, "FAIL: no adapter\n"); return 2; }

    WGPUDeviceDescriptor ddesc = WGPU_DEVICE_DESCRIPTOR_INIT;
    WGPURequestDeviceCallbackInfo di = WGPU_REQUEST_DEVICE_CALLBACK_INFO_INIT;
    di.mode = WGPUCallbackMode_AllowSpontaneous;
    di.callback = on_device;
    WGPUFuture fd = wgpuAdapterRequestDevice(g_adapter, &ddesc, di);
    (void)fd;
    for (int i = 0; i < 1000000 && g_device == NULL; i++) {
        wgpuInstanceProcessEvents(instance);
    }
    if (g_device == NULL) { fprintf(stderr, "FAIL: no device\n"); return 3; }

    // Input buffer: [1,2,3,4] -> compute adds 1 -> expect [2,3,4,5].
    WGPUBufferDescriptor bdesc = WGPU_BUFFER_DESCRIPTOR_INIT;
    bdesc.label = sv("niubee-probe-input");
    bdesc.size = 64;
    bdesc.usage = WGPUBufferUsage_Storage | WGPUBufferUsage_CopySrc | WGPUBufferUsage_CopyDst;
    WGPUBuffer input = wgpuDeviceCreateBuffer(g_device, &bdesc);
    if (input == NULL) { fprintf(stderr, "FAIL: input buffer\n"); return 4; }
    uint32_t seed[4] = { 1, 2, 3, 4 };
    wgpuQueueWriteBuffer(wgpuDeviceGetQueue(g_device), input, 0, seed, sizeof(seed));

    // WGSL compute shader.
    static const char kWgsl[] =
        "@group(0) @binding(0) var<storage, read_write> data: array<u32>;\n"
        "@compute @workgroup_size(4)\n"
        "fn main(@builtin(global_invocation_id) gid: vec3<u32>) {\n"
        "  let i = gid.x;\n"
        "  if (i < 4u) { data[i] = data[i] + 1u; }\n"
        "}\n";
    WGPUShaderSourceWGSL src = WGPU_SHADER_SOURCE_WGSL_INIT;
    src.chain.sType = WGPUSType_ShaderSourceWGSL;
    src.code = sv(kWgsl);
    WGPUShaderModuleDescriptor smd = WGPU_SHADER_MODULE_DESCRIPTOR_INIT;
    smd.label = sv("niubee-probe-shader");
    smd.nextInChain = (WGPUChainedStruct *)&src;
    WGPUShaderModule module = wgpuDeviceCreateShaderModule(g_device, &smd);
    if (module == NULL) { fprintf(stderr, "FAIL: shader module\n"); return 5; }

    // Bind group layout: binding 0 = storage buffer.
    WGPUBindGroupLayoutEntry entry = WGPU_BIND_GROUP_LAYOUT_ENTRY_INIT;
    entry.binding = 0;
    entry.visibility = WGPUShaderStage_Compute;
    entry.buffer.type = WGPUBufferBindingType_Storage;
    entry.buffer.minBindingSize = 16;
    WGPUBindGroupLayoutDescriptor bgld = WGPU_BIND_GROUP_LAYOUT_DESCRIPTOR_INIT;
    bgld.entries = &entry;
    bgld.entryCount = 1;
    WGPUBindGroupLayout bgl = wgpuDeviceCreateBindGroupLayout(g_device, &bgld);

    WGPUPipelineLayoutDescriptor pld = WGPU_PIPELINE_LAYOUT_DESCRIPTOR_INIT;
    pld.bindGroupLayouts = &bgl;
    pld.bindGroupLayoutCount = 1;
    WGPUPipelineLayout playout = wgpuDeviceCreatePipelineLayout(g_device, &pld);

    WGPUComputePipelineDescriptor cpd = WGPU_COMPUTE_PIPELINE_DESCRIPTOR_INIT;
    cpd.label = sv("niubee-probe-pipeline");
    cpd.layout = playout;
    cpd.compute.module = module;
    cpd.compute.entryPoint = sv("main");
    WGPUComputePipeline pipeline = wgpuDeviceCreateComputePipeline(g_device, &cpd);
    if (pipeline == NULL) { fprintf(stderr, "FAIL: compute pipeline\n"); return 6; }

    WGPUBindGroupEntry be = WGPU_BIND_GROUP_ENTRY_INIT;
    be.binding = 0;
    be.buffer = input;
    be.offset = 0;
    be.size = 16;
    WGPUBindGroupDescriptor bgd = WGPU_BIND_GROUP_DESCRIPTOR_INIT;
    bgd.layout = bgl;
    bgd.entries = &be;
    bgd.entryCount = 1;
    WGPUBindGroup bindgroup = wgpuDeviceCreateBindGroup(g_device, &bgd);

    // Readback buffer.
    WGPUBufferDescriptor rdesc = WGPU_BUFFER_DESCRIPTOR_INIT;
    rdesc.label = sv("niubee-probe-readback");
    rdesc.size = 64;
    rdesc.usage = WGPUBufferUsage_CopyDst | WGPUBufferUsage_MapRead;
    WGPUBuffer readback = wgpuDeviceCreateBuffer(g_device, &rdesc);

    // Record: compute pass + copy back.
    WGPUCommandEncoderDescriptor ced = WGPU_COMMAND_ENCODER_DESCRIPTOR_INIT;
    WGPUCommandEncoder encoder = wgpuDeviceCreateCommandEncoder(g_device, &ced);
    WGPUComputePassDescriptor cpassd = WGPU_COMPUTE_PASS_DESCRIPTOR_INIT;
    WGPUComputePassEncoder cp = wgpuCommandEncoderBeginComputePass(encoder, &cpassd);
    wgpuComputePassEncoderSetPipeline(cp, pipeline);
    wgpuComputePassEncoderSetBindGroup(cp, 0, bindgroup, 0, NULL);
    wgpuComputePassEncoderDispatchWorkgroups(cp, 1, 1, 1);
    wgpuComputePassEncoderEnd(cp);
    wgpuCommandEncoderCopyBufferToBuffer(encoder, input, 0, readback, 0, 16);
    WGPUCommandBufferDescriptor cbd = WGPU_COMMAND_BUFFER_DESCRIPTOR_INIT;
    WGPUCommandBuffer cmd = wgpuCommandEncoderFinish(encoder, &cbd);
    wgpuQueueSubmit(wgpuDeviceGetQueue(g_device), 1, &cmd);
    wgpuDevicePoll(g_device, true, NULL);

    // Verify.
    WGPUBufferMapCallbackInfo mi = WGPU_BUFFER_MAP_CALLBACK_INFO_INIT;
    mi.mode = WGPUCallbackMode_AllowSpontaneous;
    mi.callback = on_map;
    wgpuBufferMapAsync(readback, WGPUMapMode_Read, 0, 16, mi);
    for (int i = 0; i < 1000000 && !g_mapped; i++) {
        wgpuInstanceProcessEvents(instance);
    }
    uint32_t *mapped = (uint32_t *)wgpuBufferGetMappedRange(readback, 0, 16);
    if (mapped == NULL) { fprintf(stderr, "FAIL: map readback\n"); return 7; }
    int ok = mapped[0] == 2 && mapped[1] == 3 && mapped[2] == 4 && mapped[3] == 5;
    printf("probe result: [%u, %u, %u, %u] -> %s\n", mapped[0], mapped[1], mapped[2], mapped[3],
           ok ? "PASS" : "FAIL");
    wgpuBufferUnmap(readback);
    return ok ? 0 : 8;
}
