# Niubee 引擎开发者接口规范（对标主流引擎）

> 2026-12-28 · 应需求"参考主流游戏引擎提供给开发者的接口进行规范对标开发"。本文定义 Niubee 面向
> 游戏开发者的公共 API 表面：概念映射、命名与生命周期规范、确定性约束、分阶段实施计划。
> 原则：**对标概念、不对标实现**——吸收 Unity/Unreal/Godot 的开发者心智模型，但保持 Niubee 的
> 确定性内核（固定步长、纯函数、可 headless 测试）不变。

## 1. 概念映射表

| 主流引擎概念 | Niubee 对应 | 状态 |
|---|---|---|
| GameObject / Entity + Components | `ecs.World` + Ent/Body 数组（结构化组件） | 已有 |
| Transform（position/rotation/scale） | `Transform3D`/`Basis`（transform.blood，Godot 对标）+ `Vec3`/`Mat4`/`Quat` | W1 已有 |
| MonoBehaviour 生命周期（Awake/Start/Update/FixedUpdate） | `lifecycle.blood`：数据驱动相位调度器（LC_PHASE_AWAKE/START/FIXED/UPDATE/TRIGGER），挂 step_tick 固定步长 | W2 已有 |
| Time.deltaTime / timeScale / time | `TimeState` + `time_advance`（W1） | W1 |
| Input.GetAxis / GetButton / 动作映射 | `InputSource` + `input_axis/input_button/input_edges`（W1） | W1 |
| Quaternion / Slerp / 旋转组合 | `quaternion.blood`（W1） | W1 |
| Signals（观察者/事件总线） | `signal_bus.blood`：定容 FIFO 事件队列，确定性派发（无闭包、可回放） | W1 已有 |
| Node 树 / SceneTree | `node_tree.blood`：父索引扁平表 + 世界变换累积（world = parent_world × local） | W3a 已有 |
| Raycast / RaycastHit | `ray3_aabb/ray3_mesh`（collide3d） | 已有 |
| Rigidbody / Collider / Trigger | `physics_comp.blood`：PhyBody（刚体+AABB 碰撞盒）/phy_step（半隐式欧拉+move_resolve）/phy_trigger_hits（Area3D 式重叠检测） | W4 已有 |
| Scene / Prefab 序列化 | `scene.blood`（平台游戏专用）+ `packed_scene.blood`（通用 PackedScene：命名节点 + 父名引用解析） | W3b 已有 |
| Camera / Light / MeshRenderer 组件 | `render_comp.blood`：RCamera/RLight/RMeshInst/RBillboard → rscene_compile 编译为宿主就绪绘制计划 | W5 已有 |
| AudioSource / ParticleSystem 组件 | audio/particle 模块已组件化数据形态 | 已有数据层 |
| Coroutines / Tasks | Blood 结构化并发（tasks/races/scoped cancellation） | 已有 |

## 2. 规范规则

1. **命名**：类型 PascalCase（`Quat`、`TimeState`、`InputSource`）；函数 snake_case 动词开头
   （`quat_slerp`、`time_advance`、`input_axis`）；常量 SCREAMING_SNAKE。
2. **生命周期顺序**（固定步长内核）：每帧 = `time_advance(real_dt)` 产出 N 个 tick；每个 tick 内
   依次执行 输入采样 → 模拟步进 → 碰撞解算；渲染帧独立于 tick 数（插值由消费者负责）。
3. **确定性约束**：模拟路径禁止墙钟/全局可变状态；`TimeState.elapsed` 只来自固定步长累加器；
   随机性走注入式 xorshift64；触及模拟的改动必须过 native==WASM 字节一致门禁。
4. **错误处理**：纯函数返回 Option/Result 或 fails 效应；不 panic、不静默吞错。
5. **测试要求**：每个公共 API 配单元测试；数学模块配性质测试（结合律/归一化/端点）；触及模拟的
   进 wasm-probe 校验和。
6. **加法演进**：新 API 只增不改旧签名；破坏性变更需 major 版本 + 迁移注记。

## 3. 分阶段实施

| 阶段 | 内容 | 验证 |
|---|---|---|
| W1（本轮） | `quaternion.blood`、`time.blood`、`input_actions.blood` | 单元+性质测试 |
| W2（已交付） | `lifecycle.blood`：LcWorld/LcNode/LcCall，lc_add/remove/set_enabled/fixed_step/render_frame/emit_trigger | 单元+确定性测试 |
| W3a（已交付） | `node_tree.blood`：NtWorld/NtNode，nt_add/remove/set_parent/child_count/world_transform，环检测 + 深度上限 | 单元+确定性测试 |
| W3b（已交付） | `packed_scene.blood`：PackedScene/PsNode，ps_add/to_tree/save/load，父名引用严格解析 | 往返+确定性测试 |
| W4（已交付） | `physics_comp.blood`：phy_world_new/add_body/add_static/step/trigger_hits | 单元+确定性测试 |
| W5（已交付） | `render_comp.blood`：rcam_view_proj/rmesh_world/rscene_compile（平面化顶点流+重基索引+9-float 实例流） | 单元+确定性测试 |
| R7 集成（已交付） | `mini_engine.blood`：PackedScene→Node 树→生命周期→物理→渲染计划的单管线帧循环 | 端到端+确定性测试 |

## 4. W1 API 摘要

- `Quat`：`quat_identity/quat_from_axis_angle/quat_mul/quat_rotate/quat_normalize/quat_slerp/quat_to_mat4`。
- `TimeState`：`time_new(fixed_dt)/time_advance(st, real_dt) -> ticks`；字段 `elapsed/real_elapsed/scale/fixed_dt/acc/tick`。
- `InputSource{keys,btns,pad_axes,pad_btns,mdx,mdy}` + 动作常量 `ACT_*`/`AX_*` +
  `input_button/action/src`、`input_axis/action/src`、`input_edges_update/pressed/released`、`input_deadzone`。

## 5. Godot 对标（benchmark: godotengine/godot + godot-docs）

目标：**实现/扩展/超越** Godot 面向开发者的接口面，同时保持 Niubee 的确定性内核优势。

### 已交付（Round 1）

- **Transform3D / Basis**（`runtime/transform.blood`）：Godot 节点变换原语的对标实现——
  `basis_identity/from_quat/xform/mul/transpose/determinant`、`transform_identity/from_trs/
  xform_point/xform_dir/mul/inverse/to_mat4`。矩阵约定与 math3d 一致（列主序，列 = 轴像），
  与 `quat_rotate`/`mat4_xform_affine` 数值等价（单测锁定）。
- **SignalBus**（`runtime/signal_bus.blood`）：Godot Signals 的确定性等价物——定容（256）
  FIFO 事件队列，`emit/peek/pop/clear/count`；发射器追加、系统按 id 顺序排空。无闭包、
  无分配、满时拒绝发射（背压显式化），回放安全。

### Round 2 交付

- **组件生命周期调度器**（`runtime/lifecycle.blood`）：Godot `_ready`/`_process`/
  `_physics_process` 心智模型的确定性实现。节点以位掩码订阅相位（AWAKE/START/FIXED/
  UPDATE/TRIGGER），世界每步返回**有序调用列表**（LcCall{node,phase,arg}），游戏用
  switch 派发——无闭包、插入序确定性、native==WASM 可字节一致。语义规则：Awake+Start
  只在首个固定步跑一次且先于任何 FixedUpdate；禁用节点全相位跳过、重新启用不重放
  Start；触发事件带 arg（可携带 SignalBus 的信号 id）按插入序派发。5 个测试含
  双世界调用流逐位一致断言。

### Round 3 交付

- **Node 树**（`runtime/node_tree.blood`）：Godot 节点继承体系的确定性实现——扁平
  插入序表 + 父 id 索引；每节点携带本地 `Transform3D`，`nt_world_transform` 沿链向下
  累积（world = parent_world × local，与 Godot global_transform 同语义）。结构安全：
  add 时父必须已存在（加环不可能）、reparent 拒绝指向自身或后代（walk-up 环检测）、
  遍历带 NT_MAX_DEPTH=32 上限兜底；含子节点的删除被拒绝（不变量显式化）。5 个测试
  覆盖三级链复合、90° 旋转数值期望、环/重复/容量拒绝、双世界逐位一致。

### Round 4 交付

- **PackedScene**（`runtime/packed_scene.blood`）：Godot .tscn/PackedScene 的通用对标——
  扁平有序命名节点记录，层级用**父名引用**表达，加载时单趟前向解析（父必须先于子出现，
  结构上不可能成环）。每节点本地 Transform3D 序列化为位置 + 单位四元数（basis→quat 用
  迹优先分支的标准矩阵转四元数算法，经 90° 数值用例与往返测试验证）。**引用解析严格化**：
  悬空父名使整个文档无效（Option::None），不静默提升为根——坏场景响亮且确定地失败。
  ps_save/ps_load 走 @derive(std.Json)，保存逐字节确定。4 个测试：三级树存档往返世界
  变换一致、悬空引用拒绝、重名/容量拒绝、保存确定性。

### Round 5 交付

- **物理组件**（`runtime/physics_comp.blood`）：Godot RigidBody3D/CollisionShape3D/Area3D
  的确定性对标。PhyBody = 刚体状态（pos/vel/half/gravity_scale/grounded/is_trigger）；
  `phy_step` 半隐式欧拉积分 + `aabb3_move_resolve` 轴分离解算，向下接触精确置零垂直速度
  （无弹跳随机性）、X/Z 接触精确停住；`phy_trigger_hits` 为 Area3D 式检测——触发体只报告
  重叠、永不被解算。确定性：调用方提供固定 dt、插入序迭代、接触响应为精确推回，双世界
  120 步逐位一致有测试锁定。5 个测试：落地静止（精确停在平台面上方半高）、撞墙精确停止、
  触发体重叠报告且不被解算、重名/容量拒绝、双世界逐位一致。

### Round 6 交付

- **渲染组件**（`runtime/render_comp.blood`）：Godot Camera3D/DirectionalLight3D/
  MeshInstance3D 的纯数据对标。RCamera 产出宿主期望顺序的 view-proj（proj×view）；
  rmesh_world 把网格烘焙到世界空间（位置走完整变换、法线随基旋转后归一化）；
  rscene_compile 按插入序编译为 RPlan——平面化顶点流（8 floats/顶点，pos3+normal3+uv2）、
  每 draw call 自包含的重基索引、9-float/实例的公告板流（与宿主 nh_draw_instances 契约
  逐字段对齐）。运行时层**不调用宿主**（分离 lint 护栏），实验层负责把 RPlan 绑到窗口
  符号。未知网格索引是确定性跳过而非 panic。5 个测试：相机 NDC 中心/朝向、世界烘焙
  数值期望、draw call 偏移与索引重基、公告板布局、双场景逐位一致。

### Round 7 交付（集成验证）

- **迷你引擎循环**（`runtime/mini_engine.blood`）：把 W1-W5 组件串成一条确定性帧
  管线并 headless 可测——`me_new` 聚合 TimeState/LcWorld/NtWorld/PhyWorld/PackedScene/
  网格表/绑定；`me_frame(real_dt)` 一帧内完成：固定步累加器产出 N 个 tick → 每 tick
  跑生命周期 FIXED + 物理步进 → Area 触发命中 → 渲染帧生命周期 UPDATE → 按 Node 树
  **世界变换**放置网格实例 → rscene_compile 出绘制计划。4 个端到端测试：场景加载+
  2-tick 帧+Awake/Start/Fixed×2/Update 精确顺序+层级放置的顶点烘焙+物理落地静止、
  触发命中流入帧报告、time.scale=0 暂停模拟但保留渲染、双引擎 60 帧逐位一致。
  **超越点实证**：整条引擎管线可逐位复现——主流引擎需要专用回放工具才能做到这一点。

### 后续路线（对齐 Godot 概念，逐轮推进）

| Godot 概念 | Niubee 落点 | 阶段 |
|---|---|---|
| ~~`_process` / `_physics_process` / `_ready`~~ | ~~组件 trait 生命周期~~ → `lifecycle.blood` 已交付 | ✅ W2 |
| ~~Node 树 / 父子继承变换~~ | ~~LcWorld 父索引~~ → `node_tree.blood` 已交付 | ✅ W3a |
| ~~Scene / PackedScene~~ | ~~scene.blood JSON 升级~~ → `packed_scene.blood` 已交付 | ✅ W3b |
| ~~RigidBody / CollisionShape / Area~~ | ~~move_resolve + collide3d 组件化~~ → `physics_comp.blood` 已交付 | ✅ W4 |
| ~~Camera3D / Light3D / MeshInstance3D~~ | ~~宿主渲染符号绑定~~ → `render_comp.blood` 已交付 | ✅ W5 |
| Groups / call_deferred / Timer / Tween | 世界级辅助设施 | W5+ |

### 超越点（差异化）

- 信号是**确定性队列**而非任意回调：原生==WASM 字节一致、回放可复现，Godot 做不到；
- 全部 API 纯函数 + 单测/性质测试覆盖，数学模块有结合律/归一化/端点断言；
- 固定步长内核天然支持暂停/倍速/回退（TimeState.scale），无需引擎级特权。
