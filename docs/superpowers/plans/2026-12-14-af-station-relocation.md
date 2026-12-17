# 阶段 AF · 空集运站迁址（03.3 / 04.3）

起点 AB 9fe1834。沿用 [迁址原则](../specs/2026-12-14-v045-construction.md) 和 [集运契约](../../INTERFACES.md)。只移动当前区既有空站，不迁普通场，不跨区搬运，不收第二次建站费。保留站号、建成步和启停状态。按新站口到当前普通场的陆路全长重购专线，旧线不退。新址和站口不可与旧址、建筑或受保护位置重叠。

1. 在 tests/test_field_station_relocation.gd 和对应 _ui 测试先证明旧工程不支持迁移。仅用隔离用户目录、模拟触控和测试槽。
2. core/field_station.gd：复用 field_station_quote 与 field_station，新增 action=move；提交前按真实站内货、在途包（含待卸）、站位、会话、区域、启停与最新地块重算确认，余额不足或票据失效无副作用。清除本区 @field 路径，保留机舱、其他任务和原始设施身份。沿用站点子版本 1。
3. scenes/game/field_station_panel.gd、game.gd：空站显示迁址，地图显示新路线、费用和旧线不退，确认经原保存事务，取消不扣费。复测原拆站与暂停入口。
4. 验证旧站读入、异区送达与离线对照，实测两个桌面宽度与保存失败回滚。验收说明写入 docs/STAGE_AF_ACCEPTANCE.md；汇总清单和 Git 提交由主代理在集成时统一处理。
