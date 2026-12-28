# NiubeeGame Windows 包

Blood 语言游戏引擎的 Windows 演示（`win-demo`）：多实体 ECS 确定性模拟 +
wgpu-native / Direct3D12 窗口渲染。本包随 CI 产出，附预编译 `win-demo.exe`。

## 自己编译（Windows 本机）

环境清单（与 CI build-win 完全同款）：

1. **Blood 工具链 0.0.25**（ci.yml 钉住版本）：下载
   `https://github.com/anomalyco/blood/releases/download/v0.0.25/blood-0.0.25-windows-x86_64.zip`
   解压后把含 `blood.exe` 的目录加入 PATH；
2. **wgpu-native v29.0.1.1（windows msvc 包）**：
   `powershell -ExecutionPolicy Bypass -File scripts\fetch-wgpu.ps1`
   （或手动下 `wgpu-windows-x86_64-msvc-release.zip` 解压到 `packages\niubee.host\vendor-win\`）；
3. 构建三步：
   ```
   blood pkg fetch
   blood build win.demo.main --target windows-x64 -o win-demo.exe
   copy packages\niubee.host\vendor-win\lib\wgpu_native.dll .
   ```
4. 运行时：[VC++ Redist x64](https://aka.ms/vs/17/release/vc_redist.x64.exe)（dll 是 msvc 构建）+
   显卡驱动（D3D12；无 GPU 时 WARP 回退，帧率低属预期）；可选 `NIUBEE_BACKEND=vulkan`、
   `NIUBEE_PRESENT=fifo`、`NIUBEE_MAX_FRAMES=N`。

编译器说明：CI 在 Windows 上仅装 Blood zip 即可编译（诊断输出为 clang），若本地报缺编译器装 LLVM 即可。

## 已下载 Release 压缩包？直接运行（推荐，无需构建）

如果你从 Releases 下载了 `NiubeeGame-win-<版本>.zip`：

1. 解压到任意目录；
2. 确认 `win-demo.exe` 与 `wgpu_native.dll` 在**同一文件夹**（压缩包已放在一处）；
3. 双击 `win-demo.exe`，或在终端运行 `.\win-demo.exe`。

会打开一个 448×280 窗口，终端打印启动阶段日志（`stage=main-enter → init-begin → init-rc → sfx-ready → begin-ok → first-submit-rc`）与操作提示横幅；实时 fps/tick/collected 统计仅在 debug 构建输出（release 构建剥离）。

### 操作（键盘）

| 按键 | 作用 |
|------|------|
| ← / → | 左右移动 |
| SPACE | 跳跃 |
| ESC | 退出 |

> 默认**不限帧**：游戏内 HUD 的 FPS 显示引擎真实渲染速率（通常 >60，取决于机器）；想锁垂直同步设环境变量 `NIUBEE_PRESENT=fifo`。
>
> 宿主层（`host_win.c`）已实现 XInput 手柄读取与震动（`nh_gamepad_buttons` /
> `nh_gamepad_axes`），但本 demo 当前仅接入键盘输入；手柄接入是后续小改动。

### 你会看到什么

- **程序化生成关卡**（固定种子，跨平台逐字节一致）：浮动平台、orb、木箱；
- **追击 AI**：敌人先按边界巡逻，玩家进入范围且视线无遮挡时转身追你；
- 弹板、飞行敌人、带帧动画循环的巡逻敌人；
- 跳跃 / 收集音效；收集 orb 时的**屏幕震动手感**（确定性引擎震动系统，GI 光晕跟随）；
- 60Hz 固定步长**确定性模拟**（同一种子 => 同一结果，便于回放与测试）。

---

## 从源码构建（可选）

前置（一次性）：Visual Studio Build Tools（勾选"使用 C++ 的桌面开发"）。
脚本会在需要时自动下载固定版 wgpu-native 与 Blood 编译器。

```powershell
.\scripts\build-win.ps1
.\win-demo.exe
```

产物 `win-demo.exe` 需与 `wgpu_native.dll` 同目录（脚本会自动复制）。
该脚本是 CI `build-win` job 的本地等价实现。

## 架构说明

- 模拟与渲染解耦：固定步长 60Hz 确定性模拟；present 被 vsync pace 到面板刷新率
  （换高刷屏自动跟随，终端 fps 会变化）。
- `host_win.c` 与 macOS 的 `host.m` 实现同一套 C API（nh_init / nh_begin_frame /
  nh_submit_quads / nh_keys / ...），Blood 侧绑定平台无关（package.blood 按平台分
  Ffi 段）。
- 本包不含 macOS 预编译库（vendor/）；Windows 构建只需 vendor-win/。

## 为什么这个 Mac 上没有现成 .exe

Blood 的 windows-x64 目标链接需要 MSVC CRT / 导入库（Windows SDK），macOS 上不存在；
Apple clang 的内置 intrinsics 又与 mingw 头冲突。官方支持路径即在 Windows 上构建
（或直接使用 CI 产出的 Release 压缩包）。C 侧已在本机用 mingw-w64 验证可编译。