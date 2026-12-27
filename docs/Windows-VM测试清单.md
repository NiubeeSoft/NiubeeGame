# Windows VM 测试清单（win-demo）

> 供明天本机 Win 虚拟机就绪后自测用。目标版本 **v0.7.4**（v0.7.3 已标记废弃，实例管线格式错误会首帧崩溃）。

## 0. 前置
- [ ] 从 Release 下载 `NiubeeGame-win-v0.7.4.zip` 并解压到同一目录（`win-demo.exe` 必须和 `wgpu_native.dll` 同目录）。
- [ ] 建议从 PowerShell 运行以便看分阶段日志：`.\win-demo.exe`。
- [ ] 若提示缺 DLL：装 [VC++ Redist](https://aka.ms/vs/17/release/vc_redist.x64.exe)（wgpu_native.dll 是 msvc 构建）。

## 1. 启动 / 存活
- [ ] 窗口正常打开，标题栏**不出现「未响应」**。
- [ ] 终端依次打印 `stage=main-enter → init-begin → init-rc=1 → sfx-ready → begin-ok → first-submit-rc=0`，**无 panic / Validation Error / abort**。
- [ ] 进程不闪退，持续运行。

## 2. 画面（本轮重点修复项）
- [ ] **不再闪烁**（之前每帧 present 两张图导致闪）。
- [ ] 场景实体可见：玩家（黄）、平台、orb 排、木箱、敌人。
- [ ] GI 光晕正确叠加在黑底上（orb/玩家的加性 halo）。
- [ ] 字形 HUD 正立可读（FPS / TICK / COLLECTED），不镜像、不拉丝。

## 3. 交互
- [ ] ←/→ 移动玩家，**画面里的东西真的跟着动**（之前 stex 为空导致"不动"）。
- [ ] SPACE 跳跃（含可变高度/土狼时间手感）。
- [ ] 点击/拖动标题栏、调整大小——窗口**不卡死**（消息泵已派发全部消息）。
- [ ] 缩放窗口后画面自适应（swapchain 重配置）。
- [ ] ESC 正常退出。

## 4. 可选（有手柄再测）
- [ ] XInput 手柄：左摇杆移动、A/B 跳。
- [ ] 收集 orb 时震动（需支持双震动手柄；VM 里通常无手柄，可跳过）。

## 5. 回归基线
- [ ] mac 侧不受影响：`blood test` 34/34、m2-window 仍正常（本次只改 `host_win.c` + `win-demo`）。

## 已知遗留（非阻塞）
- own-window 脱离 pkg/ui（wgpu 顶点校验待查）。
- composite 在 win 输出到 Srgb 交换链、mac 输出到离屏 BGRA8Unorm，gamma 观感可能略有差异——视觉调优项，非崩溃。

## 明天自测需要的信息
- 如何访问/驱动该 Windows VM（RDP？截图通道？还是我在 mac 上通过某工具操作 VM 窗口）。
- 若 VM 无 GPU 直通，D3D12 可能回退到 WARP（软件渲染），帧率低属预期，重点看功能正确性而非性能。