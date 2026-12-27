# NiubeeGame Windows 包

## 这是什么

Blood 语言游戏引擎的 Windows 可构建源码包：多实体 ECS 模拟（`runtime/`）+
wgpu-native/Direct3D12 窗口后端（`packages/niubee.host/host_win.c`，已用
mingw-w64 交叉验证可编译）+ 无 UI  toolkit 依赖的 demo（`experiments/win-demo/`）。

## 在 Windows 上构建（一条命令）

前置（一次性）：Blood Windows 工具链（见 Blood 仓库 docs/windows-bootstrap.md）+
Visual Studio Build Tools（"Desktop development with C++"）。

```powershell
.\scripts\build-win.ps1
.\win-demo.exe
```

产物 `win-demo.exe` 需与 `wgpu_native.dll` 同目录（脚本会自动复制）。

## 操作

←/→ 移动 · SPACE 跳 · ESC 退出。终端每秒打印 `win demo: fps=… tick=… collected=…`。

## 架构说明

- 模拟与渲染解耦：固定步长 60Hz 确定性模拟；present 被 vsync pace 到面板刷新率
  （换高刷屏自动跟随，终端 fps 会变化）。
- `host_win.c` 与 macOS 的 `host.m` 实现同一套 C API（nh_init/nh_begin_frame/
  nh_submit_quads/nh_keys/...），Blood 侧绑定平台无关（package.blood 按平台分 Ffi 段）。
- 本包不含 macOS 预编译库（vendor/）；Windows 构建只需 vendor-win/。

## 为什么这个 Mac 上没有现成 .exe

Blood 的 windows-x64 目标链接需要 MSVC CRT/导入库（Windows SDK），macOS 上不存在；
Apple clang 的内置 intrinsics 又与 mingw 头冲突。官方支持路径即在 Windows 上构建，
本包即为该路径的完整输入。C 侧已在本机用 mingw-w64 验证可编译（host_win.o）。
