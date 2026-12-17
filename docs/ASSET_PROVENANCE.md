# 10.3 素材来源、许可通知与公开发布门禁

**当前结论：只通过本地预览的源文件完整性检查。公开发布被阻止。** 这是基于仓内证据的工程检查，不是授权书；预览 APK、截图、素材包及项目源代码均不能由此推定取得公开分发许可。

## 清点结果

[逐文件清单](ASSET_PROVENANCE.csv) 以项目根目录为基准，共 687 个资源。清点的是可能随导出进入产品的源文件，不是只数画面上能看到的对象，也不是声称 APK 原样携带所有这些文件。

| 范围 | 文件 | 能确认的事实 | 还缺什么 |
| --- | ---: | --- | --- |
| `assets/**/*.png` | 668 | 666 个不同的 SHA-256。原素材说明列 665 张，另有 `assets/icons/` 下 192 / 432 / 512 三张。 | 未取得逐件或覆盖批次的作者、来源与分发凭据。 |
| `assets/audio/*.wav` | 5 | `game.gd::_build_audio` 动态加载 pickup、unload、deny、upgrade。ambient_wind 未在该列表中。 | 五份均无可核验分发凭据；未播放不等于未打包。 |
| `assets/fonts/fusion-pixel-12px-zh_hans.ttf` | 1 | 文件元数据为 Fusion Pixel 12px Prop zh-Hans；仓内 [原许可](../assets/fonts/OFL.txt) 明列 Copyright (c) 2022, TakWolf、SIL OFL 1.1，见 [产品副本](../licenses/FUSION_PIXEL_OFL.txt)。 | 原件和副本逐字节比对；不把字体许可套用于界面图片、音乐等。 |
| `assets` 内 Godot 资源与着色器 | 12 + 1 | 一并锁定资源关系和着色器文本。 | 只证明源内容未漂移，不等于对所引用素材或代码来源完成权利审查。 |

两个重复图像组均单列路径，不能按摘要合并后遗漏用途：`equipment/quality/cargo_module/epic.png` 与 `equipment/quality/precision_parts_case/epic.png`；`equipment/states/expanded_cargo_mounted_fine.png` 与 `expanded_cargo_mounted_ordinary.png`。PNG 只含 IHDR、IDAT、IEND，WAV 只含 fmt、data 块；未见可作为授权凭据的嵌入记录。[素材说明](../assets/README.md) 和美术验收文档提供用途及规格，不证明作者或许可。不能由缺少记录反推侵权，也不能反推自制、免费或开源。

## 隔离的待审原创源稿

[基础陆地废品像素源稿](art-source/common-ground-waste/README.md)及其[独立来源清单](art-source/common-ground-waste/SOURCE_PROVENANCE.csv)记录四份新写的 SVG 文本。它们位于 `docs/.gdignore` 区，不是正式玩法资源，不计入上表和正式 CSV；未转 PNG、未导入、未发布。原有四张 PNG 仍按正式 CSV 标记为 `unverified`，不能用新源稿的制作记录给旧媒体补证。若将来替换旧图，再对最终生成文件登记精确摘要、生成来源和分发证据。

## 预览与正式玩法的边界

- 主入口为 `project.godot` 指向的 `res://scenes/game/game.tscn`。静态检查范围：入口、`scenes/game`、`core`、`systems`、`data`、`ui`、`assets` 内脚本、场景、JSON、文本资源及着色器。
- 本轮未发现正式入口需要保留的 `scenes/art_review/` 脚本。该目录的演示场景、脚本、两份预览着色器及一份预览主题，另有 `scenes/asset_preview.tscn`、`scenes/collection_art_preview.tscn`，都不是当前正式入口。核对了路径、类名与资源 UID。`data/biome_habitat_rules.gd` 与 `systems/eco/meadow_habitat.gd` 仅在注释提到 `field_art_data`；旧地图 JSON 的 ART_REVIEW 文字也是说明，不是加载语句。日后添加真实依赖必须重审排除规则。
- 保留 `scenes/game/` 正式脚本，包括 habitat_visuals、water_chart、water_view、planet_recap、harvester_panel 和 refinery_panel。正式存档页使用 `assets/release/title_landscape.png`；真正的采收机和加工站在 `assets/industry/`，与演示场景可以共用图片。不得整目录排除 `assets/release/` 或根据“文件名未在脚本中出现”删除动态资源。
- `docs` 内 34 个 PNG 是设计/验收图，不计入产品源清单；测试、文档、导出缓存与预览场景不应打进正式玩法。静态依赖检查无法证明运行时拼接路径完全覆盖，也不能证明 APK 实际排除情况。另验导出包的资源映射、许可原文、入口启动、图标、文字、声音及交互。`.import` 和 `.uid` 为导入元数据，不是单独的媒体授权对象。

## 交付的许可原文

- [Godot Engine](../licenses/GODOT_ENGINE.txt)：直接保存本机 Godot `4.7.2-stable (official)`、构建 `ed1daf0bf001b61586d9930840f2f1394092c079` 的 `Engine.get_license_text()`，未改动版权及条款。
- [Godot 组件及许可目录](../licenses/GODOT_THIRD_PARTY.txt)：同一引擎 `Engine.get_copyright_info()` 的 102 个组件、106 段文件/归属/许可记录，附 `Engine.get_license_info()` 全部 19 份许可文本。汇集引擎完整目录不是断言所有组件都编入 Android 目标，也不覆盖项目后加的插件或第三方资源。引擎、模板或插件变动后重新核验。
- [Fusion Pixel OFL](../licenses/FUSION_PIXEL_OFL.txt) 直接复制仓内 `assets/fonts/OFL.txt`。预览导出须同时保留 `licenses/*.txt` 和原文件；APK 内分别位于 `assets/licenses/` 与 `assets/assets/fonts/OFL.txt`。验包时按解压后的完整字节比较，不以名单或截图代替。发布前另确认终端用户实际可以阅读相应版权与许可。

## 可复核流程

从项目根运行下列命令，Python 仅使用标准库。校验器不联网、不写文件、不签名。

```text
python -B tests/verify_asset_provenance.py
python -B tests/verify_asset_provenance.py --publish
```

- 默认返回 0 仅表示源清单、通知与可识别的预览依赖核对通过。资源增删、字节改变、清单漂移、许可缺失或新增预览依赖返回 1。CSV 的 `normalized_bytes` 与 `sha256` 对媒体按原字节计算；文本资源、清单和通知仅把 CRLF 归一为 LF，以适应跨系统签出。OFL 两份另按工作树实际字节比较。
- `--publish` 当前应返回 **2**，因为 668 张图和 5 段声音仍缺公开分发依据。不能把这项预期拒绝改作“可以发布”。此版本没有跳过权属审查的开关。
- 需要重新比对引擎时，在独立空白 Godot 项目使用对应二进制，运行下面的临时 SceneTree 脚本，将其输出的 JSON 交给 `python -B tests/verify_asset_provenance.py --engine-json 路径`。脚本只生成引擎公开的许可快照，勿将本机目录、签名配置或玩家数据放入项目。

```gdscript
extends SceneTree

func _init() -> void:
    var info := {"version": Engine.get_version_info(), "engine": Engine.get_license_text(),
        "components": Engine.get_copyright_info(), "licenses": Engine.get_license_info()}
    var output := FileAccess.open("res://engine.json", FileAccess.WRITE)
    output.store_string(JSON.stringify(info, "", true, true))
    output.close()
    quit()
```

## 解除阻断所需证据

对每条 `unverified` 路径补交来源、权利人、原始作品或生成凭据、许可文本/订单与适用范围、署名要求和修改记录。批次证明必须能关联到全部对应路径及摘要。无法补证的资源需替换或从产品与宣传中移除并检查引用。对 `source_only` 资源、最终导出模板与新增依赖另行复核。完成实际审查后再一起更新证据清单、固定摘要、发布判定和验收测试；不能仅把 CSV 中的状态改成“已授权”。
