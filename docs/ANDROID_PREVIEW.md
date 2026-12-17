# Android 预览准备 · 阶段 M

> 本页仅记录阶段 M 的非安装数据 ZIP。当前本机独立安装包、包名和散列见[阶段 R 试玩说明](LOCAL_PREVIEW_QUICKSTART.md)；旧 ZIP 不可安装。

本阶段交付的是 Godot 游戏数据 ZIP，不是 APK。它没有可执行程序、Manifest 或 Android 应用签名。可以用 Windows Godot 4.7.2 加载，不能直接安装到手机，也不能覆盖旧版。本轮没有连接设备、访问真实存档、生成新版 APK 或进行公开发布。

## 在 Windows 验证数据包

在 PowerShell 7 中打开隔离项目根目录。如果需要重新构建，提供本机现成的 Godot 4.7.2 Windows x64 目录与 Android Build Tools 36.0.0 目录：

```powershell
pwsh -NoProfile -File .\tools\build_android_preview.ps1 -ResourceOnly -GodotDir '<Godot 4.7.2 目录>' -BuildToolsDir '<Android SDK>\build-tools\36.0.0'
```

脚本创建一个新的同级工作目录，不修改原项目的导出设置，不启动 Android 工具或读取签名密钥。通过后可检查脚本打印的数据 ZIP 路径和 SHA-256。核对时替换路径和摘要：

```powershell
python .\tests\verify_game_data.py --zip '<数据 ZIP 的完整路径>' --sha256 '<预期 SHA-256>'
```

Windows 验收通过脚本设置独立的 `APPDATA`、`LOCALAPPDATA` 和临时目录，再用 Godot `--main-pack` 加载数据 ZIP。试玩前同样应隔离存档目录，不要从已有存档环境直接启动数据包。具体证据见验收记录。

## 旧版本存档保护

旧设备安装/更新脚本入口已停止，避免误覆盖。新增 `tests/android_backup.py` 是尚未在真机验证的只读备份工具。以程序的 `--help` 为准：只在用户明确允许、旧版设备可用且身份校验成功后运行；输出限本机非同步目录中的全新 ZIP。它不会还原、清理、卸载或覆盖已有游戏，也不会修改真实游戏档。备份 ZIP 未加密，不要上传或分享。真机未授权时，只运行模拟测试。

正式安装构建仍需满足 Android SDK/导出模板与签名条件。预览包必须使用独立包名 `com.zhaoyiben.scraplanet.preview`，不得尝试覆盖原包 `com.zhaoyiben.scraplanet`。参见[真机检查单](PREVIEW_ANDROID_MANUAL.md)和[资源权属清单](ASSET_PROVENANCE.md)：设备验收和公开分发均未通过，不能以桌面结果替代。
