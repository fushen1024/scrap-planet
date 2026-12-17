# 废物星球 · 开发入口

2026-12-16 · [开发总纲](docs/DEVELOPMENT.md) · [世界设计](docs/WORLD_DESIGN.md) · [迭代与验收](docs/WORLD_ACCEPTANCE.md)。以下内容按交付时的版本留存。

---

# 废物星球 · STICK 摇杆避让

本地分支 `feat/v1-joystick-clearance`，基于 KIT `3a3f257`，Windows 运行版 `c0444c7`，存档 v41。打开工程上一级的 `Play-v41-c0444c7` 目录，双击 `Play.cmd`。在首区潜航到西南角，摇杆图案会移开，原左下角依然能盲按并拖动。实机复测时需留意手指本身是否挡住角色、持按过程中是否跳向，以及切后台后是否停步。见[前后截图与复现步骤](docs/STAGE_STICK_ACCEPTANCE.md)和[需求矩阵](docs/V1_0_REQUIREMENT_MATRIX.md)。

---

# 废物星球 · KIT 制造台套件拆解

本地分支 `feat/v1-kit-reclaim`，基于 MALL `430c126`。运行版对应 `d94019a`，存档 v41。打开上一级 `Play-v41-d94019a` 目录，双击 `Play.cmd`。新建种子 38157，制造台套件入库后打开「工坊 → 交易」，在对应品质旁点「拆解」。确认前可以比较星币售价和回收物。详见[验收记录](docs/STAGE_KIT_ACCEPTANCE.md)与[需求矩阵](docs/V1_0_REQUIREMENT_MATRIX.md)。

---

# 废物星球 · 阶段 AB 海藻余量自动出售

本地分支 `feat/kelp-surplus-trade`，基于 `5066d97`。打开上一级 `Play-AB` 下的 `Demo.cmd`，选一号档。进入「工坊 → 交易 → 生态园 → 西部水域 → 近海藻床 → 采藻机 → 自动卖」，开启并保存规则。返回游戏让时间推进。正式新局使用 `Play.cmd`。两个入口独立存档。v36 默认关闭自动出售，升级前请保留旧档。详见[试玩与验收](docs/STAGE_AB_ACCEPTANCE.md)。

---

# 废物星球 · 阶段 AA 全区集运

本地分支 `feat/regional-station-control`。打开上一级 `Play-AA` 下的 `Demo.cmd`，选一号档，再进「工坊 → 回收 → 集运站 → 全区集运」。选 02 区恢复发车。正式新局使用 `Play.cmd`。详见[试玩与验收](docs/STAGE_AA_ACCEPTANCE.md)。存档仍为 v35，旧版试玩目录独立保留。

---

# 废物星球 · 阶段 Z 清扫机就近交货

本地分支 `feat/fleet-field-delivery`。从工程上一级的 `Play-Z` 启动，详见 [试玩和验收](docs/STAGE_Z_ACCEPTANCE.md)。新版使用 v35 存档。请保留旧档，Android preview.3 仍属阶段 Y。

---

# 废物星球 · Y 本地开发交接

分支 `feat/field-station`。见 [野外集运站试玩与验收](docs/STAGE_Y_ACCEPTANCE.md)。最新本地 Android 预览为 0.8.0-preview.3（10），签名、摘要及待验条件见同一记录。下文为历史交接。

---

# 废物星球 · X 本地开发交接

当时分支 `feat/kelp-farm`。先看 [近海采藻机试玩与验收](docs/STAGE_X_ACCEPTANCE.md)。下文为历史交接。

---

# 废物星球 · W 本地开发交接

当时分支 `feat/auxiliary-links`。先读 [W 试玩与验收](docs/STAGE_W_ACCEPTANCE.md)，区分标准试玩、预置示例和原有工程。保留 V 及更早记录。

---

# 废物星球 · U / V 本地开发交接

本副本从阶段 T 及未完的 U 接续，目前在 `feat/return-report`。见 [潜航清扫、离线报告和下一步](docs/STAGE_UV_ACCEPTANCE.md) 与 [阶段台账](docs/RELEASE_TRACEABILITY.md)。本地开发与桌面试玩独立，暂缓远端同步、旧工程合并及 Android 出包。

---

# 废物星球 V0.4.5 · 建筑迁址
 
新版本在独立副本完成。工坊「回收」可迁移已有普通处理场；「自动 → 物流」可迁移选定物流仓。两者都先在地图上选址和预览费用，再确认。详见 [验收与隔离试玩方法](docs/V045_ACCEPTANCE.md)。
 
---

# 废物星球 V0.4.4 选种与连续世界

这是独立开发副本，原工程仍保留。空档可以直接用种子 2024 开局，也可以点「选种」自定义；已有存档不会因切换界面而改种。默认 20 区地图不变。
请先按 [V0.4.4 验收与隔离试玩指南](docs/V044_ACCEPTANCE.md) 使用测试数据，再决定是否迁移真实存档。本次没有发布 Android 包，也没有真机验证。

---


# 废物星球 V0.4.3 机队驻留与跨区配送试玩版交接

2026-12-13 · 当前由胡文涵独立开发。运行 Godot 4.7.2 打开 [project.godot](project.godot)，按 F5 进入游戏。美术目录可单独打开 [art_review_index.tscn](scenes/art_review/art_review_index.tscn) 后按 F6。

- 启动时从三个存档中选择。原进度在 1 号位，点空位开新局。游戏中点小地图 → 存档，可切档或从「…」管理进度。更换版本前保留旧档副本。
- 20 区原有 1,312 件陆地废品，首区新增 23 件水域专属废品。默认逐区解锁，左下拖动、靠近吸附，回处理场卸货。点右上小地图进入区域与反馈设置。清扫机出厂时点地面放置，取消不扣料。
- 测试在根目录执行 `python tests/run_tests.py --godot <Godot控制台程序路径>`。测试目录与玩家存档隔离，未知存档版本不能被自动覆盖。
- 点击左上货舱查看实物，处理场卸货后等待出料，点工坊收取。金属 2、塑料 1 可制造精密轴承。出售成品后靠近处理场改装。
- 工坊点「自动」，新存上次手动制造的配比，选择图纸版本开工。机队可指定范围和升级，物流仓需要建仓后再接线。取消预览不收费。已接线且有货的普通场可在离区后继续加工和供应共享库存。
- 在「工坊 → 回收 → 水域装备」制作浮航，首区基地向西入河，岔口向北至镜湖。制作潜水模块后向西航行至海床，返回西岸水域站分批卸料。水域专属件只能交给首区水域站。
- 工坊 → 自动 → 机队，按左右键选清扫机，点「驻留本区」。在别处游玩时它仍可在原区收集、交料。回到驻留区点「改为随行」可再带走。退出游戏后不计离线收益。
- 工坊 → 自动 → 物流，建仓并接通普通处理场。点「基地调度」选择已到访的其他区域，点「发往」。改线和停运保留在途货物。货到先入目标处理场，出料需领取或接线。
- 机队默认先远后近，最后可收回基地附近的陆地废品。出料满时在工坊领取或接通物流。手动划区仍限制范围，首区水域专属件需自行打捞。
- 已解锁的相邻区域可沿陆地绕行。空仓点小地图可快移，载普通废品点目标区可导航，再点取消。按金色圆点行驶，浅水可绕行或安装浮航模块后通过。邻区容量不足时先在本区卸货。
- Android 调试包为 `build/scrap-planet-v043.apk`。从本机 0.1.0 至 0.4.2 升级用 `python -X utf8 tests/android_device.py --update`，先保存并退出。详见[本版验收](docs/V043_ACCEPTANCE.md)、[水域复测](docs/V04_ACCEPTANCE.md)、[进度](docs/PROGRESS.md)和[路线图](docs/ROADMAP.md)。

## 以下为原始交付记录

下文保留交付者当时的路径、关卡数量与测试结果，均为历史信息。当前运行、存档与验收以本页上方链接为准。

> 项目在 `<USER_HOME>\Desktop\scrap-planet`，工具链在 `E:\Tools`。

## 一、怎么跑

```
# 直接玩
E:\Tools\Godot\Godot_v4.7.2-stable_win64.exe --path . res://scenes/game/game.tscn

# 打 APK
E:\Tools\Godot\Godot_v4.7.2-stable_win64_console.exe --headless --path . `
  --export-debug "Android" "build/scrap-planet.apk"

# 测试
Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://tests/test_core.gd
Godot_v4.7.2-stable_win64_console.exe --headless --path . --script res://tests/test_scene.gd
Godot_v4.7.2-stable_win64_console.exe --path . res://scenes/game/game.tscn -- --autotest
```

**当前状态：核心 66 项 + 场景 9 项全部通过，APK 31.4 MB 可导出。**

## 二、已实现

| 模块 | 内容 |
|---|---|
| `core/` | WorldState / Simulation / ConfigLoader，五个入口、命令、事件、错误码 |
| `systems/world/` | 64×64 地图、碰撞、垃圾空间索引 |
| `systems/eco/` | 污染场：清理改变地表，恢复度按初始脏污计算 |
| `systems/progress/` | 存档：临时文件 + 备份 + 版本校验 |
| `scenes/game/` | 世界视图（地形/垃圾/设备/增益/地标装饰）、HUD、摇杆 |
| 玩法 | 吸附、容量、卸载换材料、造清扫机、自动作业、增益减益、三块地推进 |

## 三、数据规模

- 垃圾 **12 种**（容量 1~3，产出金属/塑料/有机）
- 三块地：36 / 52 / 68 件，货舱 12 / 12 / 14
- 每块地 70 个场景装饰 + 3~4 个地标
- 增益减益 5 种（加速/磁铁/收益/迟滞/堵塞）

## 四、素材使用

668 张 PNG 中已引用 **87 张（13%）**：props 20、ground 13、waste 12、ui 8、robot 8、
landmarks 6、automation 5、wildlife 4、materials 4、flora 3、modules 2、industry 1、effects 1。

未用：`equipment`（制造系统）、`trade`（贸易）、`coral`/`deep_sea`（水域地形）、`release`（商店）。

## 五、修过的关键 bug

1. **吸附范围实际是 4~8 格方块**：空间索引只按格子返回候选，缺圆形距离过滤
2. **清扫机扫完近处就停**：搜索半径写死 16 格
3. **清扫机抢玩家脚边垃圾**：加规则，离基地 9 格内一律不碰
4. **存档恢复后恢复度恒为 0**：只存了当前污染，没存基线
5. **设备卡死**：`must_return` 用 `cargo_used + 1` 判断，遇到大件永远装不下又不回场

## 六、下一轮优先级

1. **手感**：垃圾被"拉"过来而不是瞬间消失，配粒子与上扬音效
2. **清扫机手动放置**：现在固定在闸口生成，用户希望玩家自己放
3. **关卡设计文档**：老师重点 1，尚无一页
4. **埋点方案**：老师重点 2，完全空白
