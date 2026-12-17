# R · Android 本机预览素材验收

**适用范围：本机独立预览，不得据此公开分发。** 这是对实际 APK 的只读核对。预览包签名可以验证构建身份和完整性，不会授予图片、声音、字体或代码的分发权。也不表示安装、真机运行、存档迁移或商店审核已经通过。

## 本次验收记录

- 文件：`scrap-planet-0.8.0-preview.2.apk`，30,783,870 字节。
- APK SHA-256：`1893bb28cbeeb1f45c9a80b7d3df5f242601fb81e13172e2447a1561ad0ff355`。本项检查要求命令中的摘要同时匹配 R 的固定构建记录和读入的实际字节。
- 只读验收通过：1,652 个归档条目，包括 114 个 Android 模板文件、1,536 个 Godot 稀疏索引所指资源、索引本身和启动参数各一份。674 个媒体导入与下列 4 份通知均已在本次预览包内核实。没有额外文档、测试夹具、编辑器缓存、存档或签名秘密文件条目。
- 12 项内存单测通过；同一 APK 配错误摘要被拒绝。源完整性复验通过，公开分发仍按预期拒绝。本记录不包含设备测试。

## 三项判定相互独立

| 检查 | 通过条件 | 不能推出的结论 |
| --- | --- | --- |
| 预览包技术身份 | [验包器](../tests/verify_apk.py) 的 `--profile R` 核对构建记录的 APK 与签名证书双摘要、独立包名、非调试配置等。 | 不代表能覆盖旧包，也不是素材授权。 |
| 素材及通知随包交付 | [本项检查](../tests/test_local_preview_assets.py) 对同一份 APK 检查源清单、导入关系、导出文件、通知原文及非项目文件。 | 不代替签名验证，也不证明每张图都有游戏内入口。 |
| 公开分发 | [原素材门禁](ASSET_PROVENANCE.md) 仍然阻断，`--publish` 返回 **2**。 | 不能把“正确地拒绝发布”记成“准许发布”。 |

项目有 **687** 个清单项。**668 张 PNG（666 个不同摘要）和 5 段 WAV** 未取得可追溯的分发证据，共 **673** 项。即使音频当前未播放、两处图像相同，也按路径逐项计入。另有一份字体附 OFL 通知，12 份 Godot 资源和 1 份着色器只做源完整性记录。P、Q 没有新增媒体或补齐上述授权。

## 复核步骤

在隔离发布副本根目录执行。摘要应来自独立保留的构建记录，不能把待验包临时算出的摘要当作可信输入。

```powershell
python -B -X utf8 tests/verify_asset_provenance.py
python -B -X utf8 tests/test_local_preview_assets.py
python -B -X utf8 tests/test_local_preview_assets.py --apk '<本机预览 APK 路径>' --sha256 '<构建记录中的 SHA-256>'
python -B -X utf8 tests/verify_asset_provenance.py --publish
```

- 第一项返回 0 仅证明本地清单、通知与可识别的运行依赖一致。
- 第二项用内存 ZIP 运行 12 项单测。读取仓内真实配置、媒体映射和通知，以占位二进制模拟导出文件，并仅在单测内替换壳及基线优化文件的指纹。它不需要真实 APK，不读取设备、用户存档或签名材料，不产生临时输出。不能把单测通过当作成品验收。
- 第三项只读入明确指定的 APK，不解压到磁盘、不运行应用、不调用 SDK 或联网。成功时输出 `LOCAL ASSET CHECK PASS: 674 media; 4 notices`、四个包内文件的原始 SHA-256 和 `PUBLICATION BLOCKED: 673`。失败不得放宽范围或跳过，先核对构建、模板和来源。
- 第四项当前必须返回 2；若返回 1，说明连本机源完整性检查也未通过。没有发布开关或可绕过的授权豁免。

## 检查边界

1. 按 [源清单](ASSET_PROVENANCE.csv) 逐一核对导出输入。674 份媒体分别对应 674 个 `.import` 和不同的导入目标，包含 668 个纹理、5 个声音、1 个字体。核对路径、映射与格式头，不把转换后的内容当作原 PNG、WAV 或 TTF 逐字节比较。
2. 复用 R 的 Godot 资源校验，包括入口、72 个脚本、7 个配置、14 个转换后的场景或资源、启动参数和稀疏索引。拒绝额外的演示场景、测试夹具、文档、编辑器缓存、存档、签名私钥文件及未引用的导入物。运行必需的 `.godot/uid_cache.bin`、全局类表、导入资源和已转换资源不属于可删缓存。许可校验覆盖四份包内原文，见下表。
3. 壳基线取本机 Godot 4.7.2 官方导出模板的 `templates/android_release.apk`，SHA-256 为 `6d1bb2cfa126a1b1c87e064a35b3cbd181bef0ec784dec1efd1d64dffa8be6cb`。该包保留 arm64-v8a，未导出模板中的 `res/mipmap-anydpi-v26/themed_icon.xml`。项目文件和 Android 签名另验。非项目路径按排序后逐行 LF 连接的 SHA-256 核对；除本次构建重写的 `AndroidManifest.xml`、`resources.arsc` 和 19 处图标/启动 WebP 外，93 个固定成员再按逐行 `SHA-256  路径` 核对。`assets/dexopt/baseline.prof` 和 `assets/dexopt/baseline.profm` 两份 Android 基线优化文件属于模板，须与模板原件同时匹配，不计入游戏稀疏索引。模板自带 Kotlin `DebugProbesKt.bin`，不能凭其文件名判断 APK 是否可调试。
4. 这一检查能发现不在限定目录清单中的夹带文件和受检查的字节漂移。不能声称检查了所有二进制内部的隐藏内容，也不能替代源码审查、依赖审查和安装后的可读性检查。

### 原文与摘要

以下为本次工作树原始字节的 SHA-256。APK 内应和相应源文件逐字节相同，不能仅比对文件名。OFL 原件和副本都保留，本次为 CRLF；[源清单校验器](../tests/verify_asset_provenance.py) 的文本固定摘要按 LF 归一，不能与这里的原始字节混用。

| APK 路径 | SHA-256 |
| --- | --- |
| `assets/licenses/GODOT_ENGINE.txt` | `b0435e3b3e4e55238f05f4b306f30524a1b2e20147810d436eaa554fa6855c80` |
| `assets/licenses/GODOT_THIRD_PARTY.txt` | `38c62367cc3c28ba89e6ee02cc383c85c577d096c3ef5cb827fd39f52215311f` |
| `assets/licenses/FUSION_PIXEL_OFL.txt` | `9291281eaa1275afe06285d010362c175efcf8766a37c9bac274a770550fe4fc` |
| `assets/assets/fonts/OFL.txt` | `9291281eaa1275afe06285d010362c175efcf8766a37c9bac274a770550fe4fc` |

## 解除公开分发阻断之前

为缺证媒体补齐作者、原始来源或生成记录、适用许可及取得凭证、修改与署名要求，并把证据对应到每个路径和摘要。无法核实的内容需要替换或从产品与宣传中移除，再复验完整引用。另核实代码、模板、插件及依赖的实际授权，并确认终端用户可读到所需版权通知。素材来源变化后应重新审查并更新清单、判定和反例测试；不能只改 CSV 的状态或删除拒绝条件。
