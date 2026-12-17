# 废物星球 V0.4.5 · 建筑迁址

2026-12-14 · Windows 独立开发副本 · Godot 4.7.2 · 桌面验证，未做 Android 真机验收

## 试玩
- 普通处理场：工坊 → 回收 → 处理场迁址。地图上选择元件占地能放下的可达陆地；预览新位置和全部改线，确认才移动和付币。迁移的是本区原有的一座普通处理场，不是建第二座。旧输入、在制、出料及设备载货保留。
- 物流仓：工坊 → 自动 → 物流 → 选中仓 → 迁移此仓。未接线空仓免费；已接线空仓按新路线长度付费，旧线不退款。在出料或库存堵塞时先收取出料、腾库存，并等在途包到货。取消不收费。
- 跨区车仍按区域送货，处理场和物流仓搬家不重派这辆车。保存到 v12，可读取 v3–11。不要用旧构建覆盖新版写过的原档；建议先用隔离数据试玩。

在新开的 PowerShell 中启动隔离试玩（环境变量只影响这个窗口和它启动的程序）：

```powershell
$project = (Get-Location).Path
$godot = Join-Path $env:TEMP 'waste_planet_godot_472_8c14/Godot_v4.7.2-stable_win64.exe'
$profile = Join-Path $project 'dist\v045-playtest-user'
New-Item -ItemType Directory -Path $profile -Force | Out-Null
$env:APPDATA = $env:LOCALAPPDATA = $profile
& $godot --path $project
```

## 验收
- Godot 4.7.2 冻结后全量回归 36/36 组。31 组共 1,227 项标记为通过，另外 5 组使用完成标记；新增 6 组 175 项。
- 自选种子新档不注资、正常操控：付费接线和迁仓，旧址拒卸、新址交料，清区、跨区、重开及带货回访；验证默认档未被写入。
- 处理中、堵塞及在途分开验证；仓或场迁址不会丢货、重复配送或重复扣币。v12 单档、跨档、远区和前代格式用合成数据测试。
- 三个桌面窗口尺寸均通过图形测试（960×576、1024×576〔实际画面 1023×576〕、1272×576），已实看标准与长屏桌面截图，修复迁址时背景标签遮挡和确认按钮未显示前的双指误触。Android 触控、帧率、APK 均未验。
- 总日志 `dist/qa-v045/full-fzjl5k5d/headless.log`；逐组与退出码 `dist/tests/run-b9m2n11h/`；桌面画面 `dist/qa-v045/desktop-c1vc9bfh/`。
 
原 `E:\gpt_project\game` 和 V0.4.4 交付目录未改，没有操作真实存档或推送。
