# 评估：GPU（Metal/D3D12）与 Vulkan 后端能否同时支持

> 2026-12-28 · 应需求"评估是否能同时支持 GPU 和 Vulkan"。结论先行：**Windows/Linux 可以（同一份 wgpu-native 已含多后端，选择+回退即可）；macOS/iOS 不行（平台只有 Metal）**。仓库实查为据，非印象。

## 1. 仓库实查事实

| 事实 | 证据 |
|------|------|
| Windows vendored dll **内含 Vulkan 后端** | `vendor-win/lib/wgpu_native.dll` strings 含 `vulkan-1.dll`、`vkGetInstanceProcAddr`、`vkCreateInstance`（运行时动态加载 vulkan-1.dll） |
| macOS dylib **仅 Metal** | `vendor/lib/libwgpu_native.dylib` strings 仅 metal 相关，无 vulkan 痕迹（未捆绑 MoltenVK） |
| 宿主层未显式选后端 | host_win.c 从 HWND 建 surface（D3D12 默认）、host.m 用 Metal；后端选择在 wgpu 实例/适配器枚举层 |
| Linux 宿主是桩 | host_linux.c 仅 26 行；CI 拉 wgpu-linux zip 供 bench（Linux 版 wgpu-native 以 Vulkan 为主后端） |
| 渲染管线后端无关 | 实例/光照/合成全是 WGSL + wgpu C API；切后端**零着色器改动** |

## 2. 逐平台可行性

| 平台 | GPU 现状 | Vulkan | 判定 |
|------|---------|--------|------|
| **Windows** | D3D12（发版路径） | **同 dll 已含**，需系统有 vulkan-1.dll（显卡驱动通常自带） | ✅ 同时支持：默认 D3D12，`NIUBEE_BACKEND=vulkan` 或能力探测切换，缺 dll 自动回退 |
| **Linux** | 无（桩） | wgpu-linux 主后端 | ✅ Vulkan 即 Linux 的正解；顺带补齐 host_linux 缺口（独立项目） |
| **macOS** | Metal | ❌ 无（MoltenVK 未捆绑，引入=额外依赖） | ❌ 维持 Metal |
| **iOS** | Metal（未来原生） | ❌ Apple 平台不支持 Vulkan | ❌ 维持 Metal |
| **Android**（未来原生） | 无 | Vulkan/GLES | ✅ 原生移动落地时 Vulkan 是首选后端 |

## 3. "同时支持"的架构（单代码库多后端）

1. **实例创建显式选后端**：`WGPUInstanceDescriptor.backends` 位掩码（Windows: `D3D12 | VULKAN`）；
2. **环境变量覆盖** `NIUBEE_BACKEND` = `auto|vulkan|d3d12|metal`（诊断/对比用）；
3. **能力探测 + 回退链**：请求后端不可用（如 VM 无 vulkan-1.dll）→ 日志 + 回退默认后端，**永不硬失败**；
4. surface 创建不变（wgpu 内部处理 VK_KHR_win32_surface 等）；
5. 软件渲染器（Framebuffer）本就与 GPU 并存于不同 target；未来还可做"原生进程内软件回退"第三路径（runtime 平台无关）。

## 4. 成本与风险

- **Windows 启用 Vulkan**：小-中改（实例描述符位 + env + 探测回退 + VM 实测）。风险低：回退链兜底；用户 VM 若无真 GPU 驱动，Vulkan 探测失败自动落 D3D12/WARP，行为与今天一致。
- **Linux host 实现**：中-大独立项目（补桩缺口），Vulkan 为其主后端——建议作为后续里程碑。
- **mac/iOS**：不动，文档明示平台限制。

## 5. 结论

**能。** Windows/Linux 上"GPU 现有路径 + Vulkan"可在同一二进制内共存（选择+回退），因为 wgpu-native 本就多后端编译在内；macOS/iOS 物理上只有 Metal，不做假承诺。建议顺序：① Windows 加 `NIUBEE_BACKEND` + 探测回退（小改，VM 可验证）；② Linux host（Vulkan 主后端）作独立里程碑——**第一部分已落地**：headless 离屏宿主（host_linux.c 真实实现：实例/设备/队列、场景+光照目标、图集上传、实例化 2D+加性光、composite+阻塞回读、GI、共享 3D 核心；shader 源逐字复制自 host.m；窗口/输入/音频后置）。CI 新 job 'linux headless render (lavapipe)' 在 ubuntu 软件 Vulkan 下**原样构建并运行 experiments/demo3d** 并做像素断言——跨平台 parity 由 CI 证明。**第二部分（窗口宿主）也已落地**：X11 窗口（WM_DELETE 协议/键盘/结构事件）、`WGPUSurfaceSourceXlibWindow` 建 surface、swapchain 配置（优先 plain BGRA8Unorm，composite 目标跟随所选格式）、`nh_present` composite→present、NIUBEE_MAX_FRAMES 头less 帧帽；CI 在 xvfb 下跑 win-demo-linux 断言 30 帧呈现。Wayland 明确后置（X11+XWayland 覆盖当前桌面 Linux）；③ 原生 Android 时 Vulkan 首选。