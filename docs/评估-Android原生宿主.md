# 评估：原生 Android 宿主（scope 与里程碑）

> 2026-12-28 · 应需求"原生 Android 独立大里程碑，定 scope"。结论先行：**可行，但它是上行项而非基线**——wasm-web 路径已经端到端验证过安卓/iOS 浏览器可玩（渲染+触摸+音频+PWA）；原生 Android 的价值在性能、系统集成与离线分发。本文给出仓库实查事实、架构决策、分阶段计划与每阶段的验证手段，以及一个决定 go/no-go 的 spike 门。

## 1. 仓库/vendor 实查事实

| 事实 | 证据 |
|------|------|
| wgpu-native v29 支持 Android surface | `vendor/include/webgpu/webgpu.h` 含 `WGPUSurfaceSourceAndroidNativeWindow` 结构体 + `WGPUSType_SurfaceSourceAndroidNativeWindow = 0x8` |
| 预编译库存在 | gfx-rs/wgpu-native v29.0.1.1 release 资产含 `wgpu-android-{aarch64,armv7,i686,x86_64}-{debug,release}.zip` |
| 宿主契约平台无关 | `host.blood` 的窗口化符号集（init/begin_frame/submit/keys/should_quit/shutdown/present…）就是 C ABI；mac/Win/Linux 三宿主已实现同一套，Android 宿主照此对 NDK 实现即可 |
| 共享触摸映射已落地 | `runtime/touch.blood`：TouchPoint → PadState 分区映射（左半虚拟摇杆+右半 start/b/jump），纯函数、4 测试、225/225 —— Android 输入队列与未来任何原生触摸宿主共用 |
| 引擎无 android 目标 | Blood 工具链没有 android target（已知约束）→ 见 §4 spike 门 |

## 2. 架构决策

- **单 Activity + JNI**，不用 SDL/中间件：保持引擎"宿主 shim"模式与 mac/Win/Linux 宿主同构（C 符号 + Blood extern service 绑定）。
- **surface**：`ANativeWindow_fromSurface` → `WGPUSurfaceSourceAndroidNativeWindow` → 与 X11 宿主完全相同的 swapchain 流程（配置/GetCurrentTexture/composite/present）。
- **输入**：`AInputQueue` → MotionEvent → TouchPoint → `touch_to_pad` → `merge_input`（与 wasm-web 的 DOM 触摸概念同源、引擎侧逻辑共享）。
- **生命周期**：onPause/onResume 门控 begin_frame/present；surfaceDestroyed 停送显；横竖屏由 swapchain 重配置吸收。
- **音频后置**：AAudio 流单独成阶段（引擎 sfx 现为宿主侧 WAV 播放，mac/Win 各自实现）。
- **构建**：CI 用 Android NDK（setup-android + 缓存）编 native 部分；APK 打包用 aapt2/apksigner 直编或 Gradle，MA5 定。

## 3. 分阶段计划与验证手段

| 阶段 | 内容 | 验证 | 状态 |
|------|------|------|------|
| MA0 | 事实核查 + 共享触摸映射 | 单测（225/225） | ✅ 本轮 |
| MA1 | **spike 门**：android_host.c 骨架（JNI glue + ANativeWindow surface）；验证 Blood native 产物能否被 NDK clang 交叉编译并链接 wgpu-android 库 | 本地 NDK 实链 + CI 回归 job | ✅ **GO**（见 §4.1） |
| MA2 | JNI glue + 签名 APK（无 Gradle 管线） | CI job `android-apk` 产出签名 APK artifact（已验证结构：dex magic、jniLibs 双 .so、签名块）；**模拟器冒烟改判为不可行**（GH runner 无 KVM + arm64/x86 镜像错配），真机冒烟由用户手机执行（见 §4.2） | ✅ |
| MA3 | 输入 + 生命周期 | onTouchEvent→nativeTouch→C 侧 touch.blood v1 区镜像：光晕 x 跟随 left_x（可见摇杆反馈）、btn_a 边沿触发音频；onPause/onResume 原生暂停门控帧循环干净退出+恢复重启。编译级 CI 验证；手感由真机反馈 | ✅ |
| MA4 | 音频（AAudio） | 生成式 440Hz 方波 beep（120ms、淡入淡出、无资产文件）经 AAudio PCM16 流，btn_a 边沿播放；`-laaudio` 链接 CI 验证；可听性由真机确认 | ✅ |
| MA5 | 打包 + 签名产物 + 版本同步 | manifest versionName 令牌从 git describe 同步（APK 携带其发布版本）；CI artifact 带版本号命名；安装冒烟归真机（§4.2） | ✅ |

## 4. Spike 门（go/no-go）

**未知数**：Blood 无 android target。MA1 必须证明"blood native 输出的 C 能被 NDK clang 编译 + 链接 wgpu-android"。若不可移植：
- **fallback（已可用）**：wasm-web 构建进 WebView——今天就能玩，覆盖安卓/iOS 浏览器；
- 原生降级为可选打磨项，不再投入 MA2-MA5。

spike 结论写入本文档后再决定是否继续。

### 4.1 MA1 spike 结论（2026-12-28，本地 NDK r27c 实链）

**GO。** 实证链：`blood build --target aarch64-linux-android --emit ir`（36 个 .ll shard）→ NDK clang 编 host_linux.c（`__ANDROID__` 分支）+ render3d_common.c → `-shared` 链接 wgpu-android aarch64 库 → **ELF aarch64 .so 产出**，`nh_init_android/nh_draw_mesh_3d/nh_present` 导出、DT_NEEDED = libwgpu_native/libvulkan/libdl/libm/libc。复现脚本 `scripts/build-android-spike.sh`。

修正本文档原假设的两个事实：
- **Blood 原生支持 android target**（需 ANDROID_NDK_HOME；原文档写"无 android 目标"不准确）；但 `--emit staticlib` 对 android 不提供，且包 FFI schema 无 android 键（check 拒绝）→ 故走 IR + 手动链接，**打包集成缺口归 MA2**（扩 blood schema 或沿用本脚本）；
- Bionic 无独立 pthread 库：链接旗标为 `-lwgpu_native -ldl -lvulkan -lm`（无 -lpthread）。

### 4.2 MA2 真机冒烟指令（用户手机执行）

1. 取包：最新 CI run 的 `niubee-smoke-apk` artifact（或本地 `ANDROID_NDK_HOME=... ANDROID_HOME=... sh scripts/build-android-apk.sh`，需 NDK r27+ 与 SDK build-tools;34 + platforms;android-34）；
2. 手机开 USB 调试后 `adb install niubee-smoke.apk`（或直接侧载）；**需 arm64 设备**；
3. 启动 "Niubee Smoke"：预期黑底上三个彩色矩形（粉/蓝/绿图集瓦片）+ 中部暖色加性光晕；
4. `adb logcat -s niubee-smoke` 应见 `nativeInit rc=0 size=...` 与 `smoke loop finished`；rc≠0 或黑屏即宿主 surface 路径有问题，回报日志。

## 5. 风险登记

| 风险 | 缓解 |
|------|------|
| 本地无 SDK/设备/模拟器 | 全部验证走 CI 模拟器 job；接受其慢与抖动，标 experimental |
| Blood android 交叉编译不可行 | §4 spike 门 + wasm-web fallback |
| ABI 矩阵（arm64/armv7/x86_64） | 先 arm64-v8a 单 ABI 打通，再扩 |
| 模拟器 GPU（SwiftShader）性能 | 冒烟只断言"有像素"，不断言帧率 |
| 若将来上架商店的合规要求 | 当前不分发；届时另评 |

## 6. 工作量估计

MA1 spike：1 轮（编译级验证）。MA2：1-2 轮（模拟器 job 搭建+首绿通常要迭代）。MA3-MA5：各 1 轮起。**总计约 4-6 轮**，每轮有界可验证；spike 失败则提前终止于 fallback。