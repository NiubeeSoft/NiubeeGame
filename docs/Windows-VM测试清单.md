# Windows VM 测试清单（win-demo）

> 供明天本机 Win 虚拟机就绪后自测用。win-demo 是引擎的 Windows GPU 演示：程序化关卡 + 追击敌人 + GI 光照 + 音效，固定步长确定性模拟。**目标版本 v0.7.6（当前 Latest；请以 GitHub Releases 页标为 Latest 的版本为准）**。

## 0. 前置
- [ ] 获取 Windows 包：从 GitHub Releases 下载 **`NiubeeGame-win-v0.7.6.zip`**（标为 Latest 的那个），解压到同一目录——`win-demo.exe` 必须和 `wgpu_native.dll` 同目录。⚠️ **不要用 v0.7.5 及更早版本**：v0.7.4 含一个固定步长累加器 bug（游戏会冻结在 tick≈1），且缺少追击 AI / 程序化关卡 / 动画；v0.7.5 补齐了这些但玩家仍可走出屏幕边缘消失；**v0.7.6 修复了玩家越界问题**（见 §3）。
- [ ] 建议从 PowerShell 运行以便看分阶段日志：`.\win-demo.exe`。
- [ ] 若提示缺 DLL：装 [VC++ Redist](https://aka.ms/vs/17/release/vc_redist.x64.exe)（wgpu_native.dll 是 msvc 构建）。

## 1. 启动 / 存活
- [ ] 窗口正常打开（448×280，标题 "NiubeeGame win demo"），标题栏**不出现「未响应」**。
- [ ] 终端依次打印 `stage=main-enter → init-begin → init-rc=1 → sfx-ready → begin-ok → first-submit-rc=0`，**无 panic / Validation Error / abort**。
      （release 构建只保留这些 `say` 阶段日志；fps/tick 实时统计仅在 debug 构建输出。）
- [ ] 进程不闪退，持续运行。
- [ ] 若初始化失败，终端会打印**可操作提示**（常见：缺 wgpu_native.dll、GPU/驱动不兼容）——详见 README-win.md。

## 2. 画面
- [ ] **不再闪烁**（历史问题：每帧 present 两张图导致闪）。
- [ ] 场景实体可见：玩家（黄）、平台（灰）、orb、木箱、敌人（红=地面 / 紫=飞行）。
- [ ] **GI 光晕**正确叠加在黑底上（orb / 玩家的加性 halo）。
- [ ] **动画**：地面敌人的贴图帧在循环变化（固定步长驱动的 step_anims）。
- 注：win-demo **没有屏幕内 HUD**；FPS / TICK / COLLECTED 仅终端输出（且 release 构建剥离）。

## 3. 交互（键盘）
- [ ] ← / → 移动玩家，**画面里的东西真的跟着动**（历史问题：stex 为空导致"不动"）。
- [ ] **长按 ← 或 → 数秒**：玩家停在屏幕边缘、不会走出可视区消失（v0.7.6 修复；旧版会走出 448px 边界导致玩家不可见）。
- [ ] SPACE 跳跃（含可变高度 / 土狼时间手感）。
- [ ] **音效**：跳跃、收集 orb 时各有音效播放。
- [ ] **追击 AI**：靠近某地面敌人（约 120px 内且视线无遮挡）时它会转身追你；远离后恢复巡逻。
- [ ] 点击 / 拖动标题栏、调整大小——窗口**不卡死**（消息泵派发全部消息）；缩放后画面自适应（swapchain 重配置）。
- [ ] ESC 正常退出。

## 4. 手柄（可选）
- [ ] 当前 win-demo **输入仅键盘**；XInput 手柄读取与震动 API 已在宿主层（host_win.c）实现，但**尚未接入 demo 的输入**（后续小改动即可启用）。
- [ ] 收集 orb 时 demo 会尝试手柄震动（`nh_rumble`）——需支持震动手柄；VM 里通常无手柄，可跳过。

## 5. 回归基线
- [ ] mac 侧不受影响：`sh scripts/verify-all.sh` 应全过（blood test **169/169**、web CDP 27 项 + 压力 9 项 + 移动仿真 5 项、win-demo 编译）。

## 已知遗留（非阻塞）
- own-window 脱离 pkg/ui（wgpu 顶点校验待查）。
- composite 在 win 输出到 Srgb 交换链、mac 输出到离屏 BGRA8Unorm，gamma 观感可能略有差异——视觉调优项，非崩溃。

## 明天自测需要的信息
- 如何访问 / 驱动该 Windows VM（RDP？截图通道？还是我在 mac 上通过某工具操作 VM 窗口）。
- 若 VM 无 GPU 直通，D3D12 可能回退到 WARP（软件渲染），帧率低属预期，重点看功能正确性而非性能。
## 反馈模板（推荐：测完按此反馈，可精准定位问题）

每项一行即可，不必全填；"感觉"类描述（偏飘/偏重/太肝）同样有价值。

**win-demo（Windows VM）**
- 版本 + 真实 GPU 还是 WARP 回退：
- 手感哪里不对（跳跃高度 / 加速度 / 摩擦 / 落地，具体哪项）：
- 追击 AI 难度（太易 / 太难 / 合适）：
- 异常（冻结 / 闪烁 / 无声 / 其他；玩家走出屏幕消失应在 v0.7.6 已修复，若复现请注明）：

**web 游戏（手机浏览器）**
- 设备 + 浏览器：
- 触摸跟手性（延迟 / 漏触 / 误触）：
- 卡顿情况（大约玩了多久开始出现；通关后是否恢复流畅——重模拟成本与 tick 数的关系见开发指南 §4 量化注记）：
- 音频（有 / 无 / 破音）+ PWA 安装（成功 / 失败）：

**总体**
- 下一步最希望改的一件事：
