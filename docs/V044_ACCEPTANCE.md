# 废物星球 V0.4.4 · 选种与连续世界

2026-12-13 · Windows 独立开发副本 · Godot 4.7.2 · 桌面已验收，Android 未验收

## 试玩

- 在空存档位点卡片正文，直接用默认种子 2024 开局；点右侧「选种」，自选 0–2147483647 或随机生成。已有存档的「继续」与「恢复」使用原世界种子。无效输入及取消不写档。
- 自选世界保留原有区域结构和解锁规则。清完首区并过闸后，可沿接壤陆地驶向邻区，不用走新增人工通道。原有 2024 地图不变。
- 新写入存档为 v11。旧 v3–v10 仍按原地图读取。不建议直接用旧版读取新版写过的存档；试新版前建议使用隔离数据或保留旧档副本。

**用隔离数据试玩**：在 PowerShell 中执行下列命令。环境变量仅对这个 PowerShell 窗口及其子进程生效。

```powershell
$project = (Get-Location).Path
$godot = Join-Path $env:TEMP 'waste_planet_godot_472_8c14/Godot_v4.7.2-stable_win64.exe'
$profile = Join-Path $project 'dist\v044-playtest-user'
New-Item -ItemType Directory -Path $profile -Force | Out-Null
$env:APPDATA = $env:LOCALAPPDATA = $profile
& $godot --path $project
```

## 验收记录

| 检查 | 结果 |
| --- | --- |
| Windows 干净集成全量 | 30/30 组通过；25 组共 1,052 项，另有 5 组完成标记。进程退出码 0。 |
| 新功能覆盖 | 6 组新增 104 项。主场景从触摸选种、手动清区、沿自然边界跨区，到重开并带货返回；原默认存档字节不变。 |
| 世界/旧档 | 默认 20 区地图指纹不变。三个自选种子的 180 个边界方向通过验证。兼容 v3–v10、阻止未知版本覆盖。 |
| 分块/画面 | 每视图最多 24 个 8×8 缓存块。七个地形画面对照哈希一致。选种界面实看 960×576、1272×576 两种桌面尺寸。 |
| Android | 没有打包或安装 APK，未验证触控、帧时间或发热。 |

全量输出：`dist/qa-v044/integration-1.log`；逐组原始日志与退出码：`dist/tests/run-oanrmpgn/`。仅专用 `intentional_error.log` 含用于验证测试器的故意报错。界面截图：`dist/seed-ui-*.png`。

本轮没有修改原 `E:\gpt_project\game`，没有操作真实存档或推送 GitHub。自由建造留待下一轮。
