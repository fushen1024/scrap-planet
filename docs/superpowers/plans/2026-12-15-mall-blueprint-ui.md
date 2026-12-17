# 常驻商城生产图纸界面实施计划

> **For agentic workers:** Run the parent regression before implementing, and verify the exact candidate in a disposable project.

**范围**：GDD G04、G10；任务 02.2 / 03.1 / 05.4 的常驻商城入口子项。基线 `4f90944`。沿用工坊视图、交易回执与银行落盘，不变更其他商会商品、材料条、生态入口、资产、布局协议或存档逻辑。

1. 用 `tests/test_mall_blueprint_ui.gd` 真实触屏进入工坊交易。父版中间没有按钮，旧生态/商会仍在；用合成余额、真实轴承试制与独立存档触发锁定、核价、失败和购买。历史档案及 Android 不在本验收内。
2. `workshop.gd` 交易首页底部 x82、宽121 放「商城图纸 >」，两侧保持。操作与提示分行；已有材料、成品行不改。新 `mall_blueprint_panel.gd` 从 `mall_blueprint_offer` 只读展示「商城节金轴承」V1 的 2/1/1（实际投入）和 10 币。报价失效停在旧核价画面并撤下确认按钮；返回或关闭页面放弃。复用 Workshop 清旧热区，防同帧连续触控。
3. 在 `game.gd` 仅子页打开时请求报价；确认用 `mall_blueprint_buy` 提交核心原报价。沿银行事务写盘后发购买提示，跳到返回的真实 V1；失败回滚并保留新的核价入口。商城与货运同盟分别用 `source.sku` 显示来源，保留普通定向试制与后续图纸版本。
4. 复跑旧商人、材料交易、轴承图纸旅程及商城 UI 红绿，覆盖双宽图形交给独立员，记录回执/快照/主备，未接触真实档案或设备。
