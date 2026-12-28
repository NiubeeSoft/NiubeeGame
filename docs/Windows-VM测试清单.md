# Windows VM 测试清单（win-demo）

> 供本机 Win 虚拟机就绪后自测用。win-demo 是引擎的 Windows GPU 演示：程序化关卡 + 追击敌人 + GI 光照 + 音效，固定步长确定性模拟。**目标 = 你即将打包的当前 main 构建 / 下一个 release**；v0.7.8（上一个 Latest）**不含 3D 管线**，v0.7.4 及更早含冻结 bug——以 GitHub Releases 的 Latest 或自建包为准。

## 0. 前置
- [ ] 获取 Windows 包：从 GitHub Releases 下载 **`NiubeeGame-win-v0.7.7.zip`**（标为 Latest 的那个），解压到同一目录——`win-demo.exe` 必须和 `wgpu_native.dll` 同目录。⚠️ **不要用 v0.7.6 及更早版本**：v0.7.4 含一个固定步长累加器 bug（游戏会冻结在 tick≈1），且缺少追击 AI / 程序化关卡 / 动画；v0.7.5 补齐了这些但玩家仍可走出屏幕边缘消失；v0.7.6 修复了玩家越界问题；**v0.7.7 新增收集震动手感**（见 §2）。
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
- [ ] **收集震动**（v0.7.7 新增）：吃到 orb 瞬间画面短促震动一下（打击感；与音效/光晕同步，GI 光晕跟随不脱位）。
- [ ] **帧率**（当前代码默认不限帧，v0.7.8 起生效）：终端 fps 应明显高于 60（真实渲染速率）；若为 60 或想锁垂直同步，设 `NIUBEE_PRESENT=fifo` 后重启对比（另支持 `mailbox`/`immediate`）。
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
- [ ] mac 侧不受影响：`sh scripts/verify-all.sh` 应全过（blood test **225/225**、web CDP 27 项 + 压力 9 项 + 移动仿真 5 项、win-demo 编译）。

## 本版新增能力（预期管理）
- **Vulkan opt-in**：设 `NIUBEE_BACKEND=vulkan` 重启可切到同一 dll 内的 Vulkan 后端；无 Vulkan 适配器时打印日志并回退默认 D3D12，**永不硬失败**。请回报切换后的行为差异。
- **3D 管线已在共享核心编译进 win**（CI build-win 验证），但 **win-demo 仍只渲染 2D 场景**——本次测试看不到立方体属正常；3D 的视觉验证在 mac/linux CI（demo3d/demo25d）。
- **headless 帧帽**：`NIUBEE_MAX_FRAMES=N` 跑 N 帧自动退出（CI windows-runner 冒烟 job 同款开关，也可手动用于快速回归）。

## 已知遗留（非阻塞）
- own-window 脱离 pkg/ui（wgpu 顶点校验待查）。
- composite 在 win 输出到 Srgb 交换链、mac 输出到离屏 BGRA8Unorm，gamma 观感可能略有差异——视觉调优项，非崩溃。
- win 宿主**离屏回读族未实现**（nh_init_offscreen/copy_pixels/pixel_bytes 等 5 符号缺失）：win 上 headless/bench/像素测试不可用，窗口路径不受影响；移植已排期（打包测试后的轮次），避免在测试前引入不可运行时验证的代码。

## 明天自测需要的信息
- 如何访问 / 驱动该 Windows VM（RDP？截图通道？还是我在 mac 上通过某工具操作 VM 窗口）。
- 若 VM 无 GPU 直通，D3D12 可能回退到 WARP（软件渲染），帧率低属预期，重点看功能正确性而非性能。
## 反馈模板（推荐：测完按此反馈，可精准定位问题）

每项一行即可，不必全填；"感觉"类描述（偏飘/偏重/太肝）同样有价值。

**win-demo（Windows VM）**
- 版本 + 真实 GPU 还是 WARP 回退：
- 阶段链尾部粘贴（main-enter → … → first-submit-rc=N，最后 10 行即可）：
- 终端 fps 数值 + `NIUBEE_PRESENT=fifo` 对比值：
- `NIUBEE_BACKEND=vulkan` 切换结果（成功 / 回退日志 / 异常）：
- 若崩溃：wgpu 黑匣子日志行 + skip 计数（stderr 先于 panic 打印）：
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
