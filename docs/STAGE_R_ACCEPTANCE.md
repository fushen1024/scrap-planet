# 阶段 R 验收：独立本地 Android 预览 APK

运行源码使用 [阶段 Q](STAGE_Q_ACCEPTANCE.md) 的已验收提交 `fbd8796`，一共 1,521 项输入。构建仅在同一台 Windows 的新隔离目录运行；本阶段新增构建和验包工具，不改变游戏运行代码、原工程、旧 Android 应用或玩家档案。

## 玩家可用文件

以[本机试玩说明](LOCAL_PREVIEW_QUICKSTART.md)的路径和校验办法为准，文件名 `scrap-planet-0.8.0-preview.2.apk`，30,783,870 字节。

- APK SHA-256：`1893bb28cbeeb1f45c9a80b7d3df5f242601fb81e13172e2447a1561ad0ff355`
- 公证书 SHA-256：`a829e2495103685a8a98364b86bd8377e6b691df6d1f19ce73a87a715e5cb533`
- 冻结源清单 SHA-256：`7d0c283a01b28e5345bff7b60bcf079a80089c7841e7c6de75c37f7859455d2a`
- 构建输入清单 SHA-256：`a312458d60c7790f190b517a4a92b0d746e096ac25ef34f3f89b1d96d7ff9178`，和源清单只差隔离预设。
- 构建与签后清单 `RELEASE.sha256` 的文件摘要：`93609d2e4857121bf010dbafcff2bd12080c0fc8044207de3bb9e339e336d573`

包名 `com.zhaoyiben.scraplanet.preview`，0.8.0-preview.2（9），ARM64，最低 Android API 24，目标 API 36；唯一应用权限为振动。采用 Godot 4.7.2 原生 release 模板，禁应用调试与备份导出，16 KiB 对齐，v2/v3 单证书签名。签名是本机预览专用，不是公开发布证书。旧版 `com.zhaoyiben.scraplanet` 的包名与签名均不同，不会作为该包的升级。一次性调试草稿不能升级到本件，不要用草稿，不要卸载、清除或覆盖任何旧数据。

## 实测

Windows Godot 4.7.2 回归 149/149 套；144 套共 4,880 条精确断言，另 5 个基准和标记检查。Q 运行脚本、154 个旧 GDScript 验收脚本和运行输入原样。另有 Python 92/92、PowerShell 守卫 41/41（工具摘要校验为模拟，工程清单是真实）、Godot 合成备份 19/19 等旁证。冻结目录 `dist/qa-stage-r/qa-v6aqhval`，`transaction.json` SHA-256 `00795a7b4fb5bf38c1ee1eb14b45895ff2b0a05b4d8a6cffa5a363473ee3c38e`。

- 独立静态验证 1,652 个 APK 成员，包含完整 1,536 项游戏资源索引（72 项运行脚本、674 项媒体导入、4 份许可通知）。模板仅允许已核对的导出差异；无玩家档案、测试文件或签名秘密。签名只改变容器签名区，签前、对齐后、签后的解压数据逐项一致。
- 对这同一个 APK 的资源在隔离目录临时投影为 Windows Godot 数据包，无窗口和两种桌面宽度都真加载入口，Q 的后台回档 17/17 与 L 的旧版精炼运输 13/13 分别复跑。Q 的 t29049 实测结果与原验收存档逐字相同，L 的在途树脂在应到第 15 步只入账一次。这不是 APK 在 Android 上启动或运行。
- APK 工具剩一条 Godot 模板原有的辅助主题图标表项告警。实际 Manifest 使用普通启动图标，普通资源存在；系统动态主题图标仍未在真机验证。没有为消掉告警篡改模板或放宽验包。

## 不属于本次交付

没有连接或安装手机、运行 ADB、读真档、推送远端或公开分发。[真机检查单](PREVIEW_ANDROID_MANUAL.md)和[素材发布门槛](ANDROID_PREVIEW_ASSET_GATE.md)仍开放：需要获准的独立真机，以及 668 张 PNG、5 段 WAV 的可核验分发来源。签名和本机预览不授予公开分发权。
