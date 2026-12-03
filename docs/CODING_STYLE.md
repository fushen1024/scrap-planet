# 废物星球编码规范

本项目使用 Godot 4.x 和 GDScript，优先与相邻代码保持一致。跨模块类型、字段及状态所有权以[接口契约](INTERFACES.md)为准。

## 命名与排版

| 对象 | 约定 | 示例 |
| --- | --- | --- |
| 目录、脚本、场景、资源、配置文件 | 小写 `snake_case`，文件名描述职责 | `systems/world/`、`robot_controller.gd`、`collection_demo.tscn` |
| `class_name`、类、命名节点 | `PascalCase` | `WorldState`、`RobotController`、`CargoHud` |
| 变量、函数、信号、输入动作 | `snake_case`，信号名描述已发生的事件 | `used_capacity`、`advance_to()`、`waste_collected`、`move_left` |
| 内部成员、常量、枚举值 | 内部成员加 `_`，常量和枚举值用 `UPPER_SNAKE_CASE` | `_world_state`、`MAX_CARGO_CAPACITY`、`IDLE` |
| 配置 ID、命令类型、存档键 | 稳定 ASCII `snake_case`，引用统一大小写 | `scrap_metal`、`unload_cargo`、`schema_version` |

- GDScript 每级缩进一个 Tab，续行保持 Godot 编辑器默认缩进。Markdown、JSON 和 GDScript 源文件使用 UTF-8，文本换行使用 LF。
- 单个脚本中按类定义、信号与枚举、常量、导出成员、内部成员、生命周期方法、公共方法、内部方法组织。公共边界声明参数和返回类型，复杂字典结构记录在接口文档，跨模块字段先校验再使用。
- 函数名使用动作，复杂逻辑用早返回表达失败。配置化数值从 `data/` 或已有资源定义读取。注释解释事务、确定性或资源生命周期等约束，及时更新与实现不一致的注释。

## Godot 场景与数据

- 用场景组合组织独立交互组件，以信号或明确的对象引用连接局部节点。场景根负责装配模拟入口，UI 和动画通过[接口契约](INTERFACES.md)读状态、发命令。单例用于确实跨场景共用的生命周期和状态。
- 逻辑时间通过 `GameClock` 推进。确保模拟遍历、等距拾取和事件顺序有稳定规则。容量和数量使用整数，写入库存时统一处理容量、预留与失败回滚。
- 场景素材使用 `res://`，存档使用 `user://`。提交源素材、需要随项目分发的 `.import` 导入参数和版本生成的 `.uid` 文件。Godot 本机缓存和生成物由根目录 `.gitignore` 管理。
- 改配置字段或移动资源时检查现有引用。影响旧存档时，更新 `schema_version`、迁移逻辑和出错时的备份恢复。测试档使用可复现的合成数据。

## 日志与验证

- 边界拒绝使用结构化错误码，日志记录可定位的实体 ID、操作和模拟步。每步循环保持低日志量。已知受限环境或未覆盖的设备写入 PR 的验收记录。
- 优先用固定测试图和可重复步骤验证库存守恒、边界碰撞、交互中断、保存重启等本次涉及的行为。Android 触控、暂停、声音和震动单独按真机步骤记录。
