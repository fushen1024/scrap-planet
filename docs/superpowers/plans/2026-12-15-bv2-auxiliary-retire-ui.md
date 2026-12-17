# BV2 辅助台拆除界面实施计划

> **For agentic workers:** Use test-driven development and separate integration review before the stage commit.

**目标**：只在当前区已经建成的辅助台页呈现「拆台」，独立于线路页「拆线」。确认「拆除本区辅助台？」并明确「不返套件，不退币料」。依据 BV1 会话权限、G07 / 03.3 的本地建筑管理。基线 `64e10aa`，Godot 4.7.2，存档 v40 不变。

**契约**：本区 `auxiliary.retire_quote` 为核心签名的完整单，`retire_reason` 给出禁用原因。提交原单 `{type:"auxiliary",payload:quote}`，不自行构造或修改退款字段。路由 `remove` 仍只表示拆线。现有 `_bank_transaction()` 先快照、提交、写盘，失败恢复；只有通过写盘后的 `auxiliary_retired` 才显示成功。无需靠近台口，旧远区只读界面、已连线行为、工业负荷和布局不扩。

1. 添加 `tests/test_auxiliary_retirement_ui.gd` 和 Godot UID，沿现有隔离测试场在 38157 真实选档入口、本地建台协议和真实触点验证合成夹具。先在父版确认新增入口不可触发，其他已知控件与按钮不会踩踏。测试不接触普通档。
2. `auxiliary_panel.gd` 只在已安装手动页提供第四键，保留旧交/领与物流热区并适配 312×184 内容框。`retire_review` 与线路 `pending/removing` 分开，内容画面仅提供核对、取消、确认；正常 Workshop 外部导航会清除报价。已有 `Workshop.tap()` 在调用前清除旧按钮，禁止同帧确认。刷新发现当前房间/报价变化时立即取消旧确认并清热区。
3. `game.gd` 只接入既有银行落盘，明确报错「保存失败，未拆除」，使用既有恢复函数与成功后的回执。复用现有关闭、暂停、选档逻辑，不接位置模式。失败后回空台手动页，展示重新取出的有效报价。
4. 双宽无头验证实际热区坐标与同帧双指，核对取消、关面板、旧单失效、连线提示、真实暂存失败、有效新签名重试、主备和重启均不返币料/套件。复跑辅助台、物流、移动及旧 UI 验收，不修改它们。由集成人更新总测试清单、核验 Pixel 和提交。
