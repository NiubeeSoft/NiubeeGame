# Niubee 引擎开发者接口规范（对标主流引擎）

> 2026-12-28 · 应需求"参考主流游戏引擎提供给开发者的接口进行规范对标开发"。本文定义 Niubee 面向
> 游戏开发者的公共 API 表面：概念映射、命名与生命周期规范、确定性约束、分阶段实施计划。
> 原则：**对标概念、不对标实现**——吸收 Unity/Unreal/Godot 的开发者心智模型，但保持 Niubee 的
> 确定性内核（固定步长、纯函数、可 headless 测试）不变。

## 1. 概念映射表

| 主流引擎概念 | Niubee 对应 | 状态 |
|---|---|---|
| GameObject / Entity + Components | `ecs.World` + Ent/Body 数组（结构化组件） | 已有 |
| Transform（position/rotation/scale） | `Vec3` + `Mat4`/`Quat`（W1 补齐 Quat） | W1 部分 |
| MonoBehaviour 生命周期（Awake/Start/Update/FixedUpdate） | `step_tick` 固定步长 + 渲染帧循环；W2 引入组件 trait 生命周期 | W2 |
| Time.deltaTime / timeScale / time | `TimeState` + `time_advance`（W1） | W1 |
| Input.GetAxis / GetButton / 动作映射 | `InputSource` + `input_axis/input_button/input_edges`（W1） | W1 |
| Quaternion / Slerp / 旋转组合 | `quaternion.blood`（W1） | W1 |
| Raycast / RaycastHit | `ray3_aabb/ray3_mesh`（collide3d） | 已有 |
| Rigidbody / Collider / Trigger | W4：物理组件化（move_resolve 已具备解算原语） | W4 |
| Scene / Prefab 序列化 | `scene.blood` Scene↔World + JSON | 已有 |
| Camera / Light / MeshRenderer 组件 | W5：渲染组件绑定宿主符号（nh_draw_* 已是组件化原语） | W5 |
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
| W2 | ecs 组件 trait 生命周期（Awake/Start/Update/FixedUpdate/OnTrigger） | 单测+demo |
| W3 | Scene/Prefab 序列化升级（嵌套组件、引用解析） | 往返测试 |
| W4 | 物理组件化（Rigidbody/Collider/Trigger 基于 move_resolve/ray3） | 单测+demo |
| W5 | 渲染组件（Camera/Light/MeshRenderer）绑定宿主符号 | 像素断言 |

## 4. W1 API 摘要

- `Quat`：`quat_identity/quat_from_axis_angle/quat_mul/quat_rotate/quat_normalize/quat_slerp/quat_to_mat4`。
- `TimeState`：`time_new(fixed_dt)/time_advance(st, real_dt) -> ticks`；字段 `elapsed/real_elapsed/scale/fixed_dt/acc/tick`。
- `InputSource{keys,btns,pad_axes,pad_btns,mdx,mdy}` + 动作常量 `ACT_*`/`AX_*` +
  `input_button/action/src`、`input_axis/action/src`、`input_edges_update/pressed/released`、`input_deadzone`。