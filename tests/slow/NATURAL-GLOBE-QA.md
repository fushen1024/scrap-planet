# 慢验收：已验证种子从空档到 100% 并独立进程复开

这是可选项，不注册到 `tests/run_tests.py`。已有 `test_natural_planet_recap` 继续运行。测试使用 Godot 4.7.2、Python 3.11+、2048×1024 和已验证的种子 2024（默认）、4096 或 38157。不使用真人存档，不需要任何预先存在的检查点。

```text
python run_natural_globe_qa.py --plan
python run_natural_globe_qa.py --godot "<Godot 4.7.2 console>" --project "<冻结候选根目录>" --through initial
python run_natural_globe_qa.py --godot "<Godot 4.7.2 console>" --project "<冻结候选根目录>"
python run_natural_globe_qa.py --godot "<Godot 4.7.2 console>" --project "<冻结候选根目录>" --seed 38157
python run_natural_globe_qa.py --godot "<Godot 4.7.2 console>" --project "<冻结候选根目录>" --seed 4096
```

`--through initial` 只跑空档烟测并生成自己的首个阶段档，绝不计作完整通过。先在你自己独立的候选工作目录准备导入缓存，再指定该已导入目录。启动器只读取项目和执行游戏脚本，既不复制源码/本地档，也不导入项目。如果要指定日志父目录，加 `--artifact-parent <目录>`；每次都会新建唯一子目录而不会覆盖旧证据。`--timeout 420` 是单个游戏阶段的默认上限。`--overall-timeout 900` 是所有阶段共享的默认墙钟期限。任何阶段发生运行错误、超时、快照哈希不符或断言失败，后续阶段都不执行，现场保留。

每次运行会在互相隔离的用户目录和 Godot 进程中串行完成。每阶段单独设置 APPDATA、LOCALAPPDATA、USERPROFILE、HOME、XDG_* 和临时目录：

1. **initial**：隔离创建新档，实际驾驶清首区及野外件，经营支出至不足，按原价行市结算、两处勘测、母本复育、采售纤维并实买材料装浮航。第一次交接写本次运行生成的 v42 档。
2. **west**：从前一阶段实际存档重开，驾驶进入西水，拾并加工 15 件浅水货，用实料造潜航并主动下潜拾取 8 件沉件，种藻、叶、放礁鱼，首次采售真实余藻。
3. **east**：绕经线实际进入东岸、清理、回收和引种，确认东岸与西水生态达标。
4. **tour**：有限顺序驾驶所有其余中心、本地和野外拾取及回收、购买和引种，各工业点实际安装滤芯。要求 20 实际到访、原生余量零、准确恢复值 10000/10000，且首次事件恰好一条。存盘重开后回首岸，把纤维制树脂，再制造并出售成品。
5. **cold**：又一引擎进程读本次轨迹生成的通关档，检查 21 个归档区和首通记录不变，再实际生产出售一次，并要求首通事件为零。

每个阶段目录保存 `engine.log`、隔离用户目录及 `checkpoint.json`。父目录的 `manifest.json` 记录种子、尺寸、原生余量、首通步、事件次数、输入与输出 SHA256。启动器只接受本次前一步产生的检查点。过程只调用正式 Simulation 命令驱动游戏（线路规划来自真实生成地图），不写资源、坐标、到访或完成状态；不代表真人触屏操作或帧耗测试。

拆开的原始独立证据以当时 f3412b2 的运行码（与 9b25a32 同）完成：种子 2024，20 处，海陆 1375 件，其中野外 40、西水 23；首次满值步 532955，重开后交易并保持原记录。便携入口已独立全新跑通 `--through initial` 12/12、tick68650，产出的首个阶段档 SHA256 为 `9CAD2E44A59B79A02CECA6F3CC7CC9D8DDC72FC79F60B1E7B0839DB0746EFDF0`，与之前独立自然链的实际浮航接力点完全一致。随后便携本身在预先导入的 03e7607 冻结候选上，从另一个全新目录独立完整复跑：5 阶段 52/52，退出码 0；没有脚本、引擎错误或警告。

## 便携整链复验（03e7607）

- 对所有阶段单独设 300 秒上限，共享总期限 540 秒，实际本机墙钟 117.892 秒（增加 USERPROFILE 隔离前的全链跑次；此后不再重跑长程），仅用于执行记录，不是性能或真机数据。
- initial 12/12，tick68650；west 9/9，tick84553；east 4/4，tick109834；tour 23/23，tick552907；cold 4/4，tick558307。
- 真正满值 10000/10000，原生余量为零，归档 21 区、1375 件（中心 1312、野外 40、西水 23）。第 532955 步恰有一条首通事件；独立冷进程再次制造出售，首通步不变，新增首通事件 0，结余从 13 币增至 26 币。
- 本次外部证据目录名 `scrap-planet-natural-3y8a3sct`。最终档 `04-cold/checkpoint.json` SHA256 `6956184A9B46D006C088D95ABD5255FB3F96445AF34C66AF67FC8AEC61C9F81C`；总清单 `manifest.json` SHA256 `EDF7E3963FAEF851C8AED9C5544FBE862B1282B0993C8907F93E6ADA4B2F7372`。

## 另外两种子的 v3 独立整链

以下也是生成器 3、2048×1024 的真实命令链，不引用旧版 v2 的压力测试。两次均跑过 initial、west、east、tour、cold，52/52；20 个中心均为实际到访，21 条归档，1375 件原生垃圾全部回收（中心 1312、野外 40、西水 23）。各自独立冷进程复开后仍为 10000/10000，继续生产、出售，旧首通步未变且没有第二条事件。

| 种子 | 冻结候选 | 首次准确 100% 步 | 冷进程最后步 | 保留的原始证据目录名 |
| --- | --- | ---: | ---: | --- |
| 38157 | 88dfb1a | 534915 | 559903 | `scrap-planet-natural-04dxfkpr` |
| 4096 | 33863d5 | 537998 | 562951 | `scrap-planet-natural-7yn88are` |

- 38157：`04-cold/checkpoint.json` SHA256 `b317c1b8d650a2c0731b5add5144ff8afc241538e377845a1aea9293a0dbab54`；`manifest.json` SHA256 `f0779d515c989dfd7d147db90ddd80a19cba8a9a5b50b7da75a31a49043b1d24`。
- 4096：`04-cold/checkpoint.json` SHA256 `e43cd95f0dd99925a802c63f0ae7aa61d76d30f449ff6f7a74136c350b79ccd9`；`manifest.json` SHA256 `f121b63658e6d7ad87102af7f29e307e8cd8ec6e1e03da3ce6ead4c04db270da`。

改为命令行选种后，三个种子分别从空档重新烟测并保持各自原始 `00-initial/checkpoint.json` 的 SHA256：2024 为 `9cad2e44a59b79a02ceca6f3cc7cc9d8ddc72fc79f60b1e7b0839db0746efdf0`，38157 为 `c917549bec76c556920a8a8e50a00f1c890956c90c7ceeb4caea3dff35a3dc76`，4096 为 `3c43f6754b372be454a388b3c038a209498cf06b0759af81c5f134fc074d8a50`。这三次入口烟测不算新的整链验收。

## W15 补测：从自然开局接力，在东西接缝两侧经营

本项是独立可选验收，不加入 `tests/run_tests.py`，不使用额外正式槽。使用 **38157、生成器 3、2048×1024**，先在独立导入的 QA 候选运行上面的 `--seed 38157 --through initial`，记录新建的临时产物目录。只允许复制该目录的 `00-initial/checkpoint.json`；它是沙盒从空档实玩生成的阶段档，**不是玩家存档**。若产物 SHA 与下面不符，停止并核对候选，不能更换期望值或使用玩家文件绕过。

Windows PowerShell 7，在仓库根目录运行。把三个路径换成实际的导入候选、Godot 4.7.2 控制台、自然烟测的临时输出目录；将 `$mode` 改为 `'--verify-input'` 可只校验读档，不建造、不写档。

```powershell
$project = (Resolve-Path -LiteralPath '<独立已导入 QA 候选>').Path
$engine = (Resolve-Path -LiteralPath '<Godot 4.7.2 控制台 exe>').Path
$source = Join-Path '<自然 38157 烟测打印的临时目录>' '00-initial/checkpoint.json'
$script = (Resolve-Path -LiteralPath './tests/slow/w15_natural_build.gd').Path
$mode = '--build'
$expected = 'c917549bec76c556920a8a8e50a00f1c890956c90c7ceeb4caea3dff35a3dc76'
if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ine $expected) {
    throw '只接受已验证的自然 38157 首段临时产物'
}
$qa = Join-Path ([IO.Path]::GetTempPath()) ('scrap-planet-w15-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path (Join-Path $qa 'profile') -ErrorAction Stop
Copy-Item -LiteralPath $source -Destination (Join-Path $qa 'verified-initial.json') -ErrorAction Stop
$psi = [Diagnostics.ProcessStartInfo]::new($engine)
$psi.WorkingDirectory = $qa
$psi.UseShellExecute = $false
$psi.CreateNoWindow = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
foreach ($a in @('--headless','--disable-crash-handler','--path',$project,'--script',$script,'--',$mode)) {
    $psi.ArgumentList.Add($a)
}
foreach ($key in @('APPDATA','LOCALAPPDATA','USERPROFILE','HOME','XDG_DATA_HOME','XDG_CONFIG_HOME','XDG_CACHE_HOME','TEMP','TMP','TMPDIR')) {
    $private = Join-Path $qa "profile/$key"
    $null = New-Item -ItemType Directory -Path $private -ErrorAction Stop
    $psi.Environment[$key] = $private
}
$psi.Environment['W15_QA_ROOT'] = $qa
$p = [Diagnostics.Process]::Start($psi)
$out = $p.StandardOutput.ReadToEndAsync()
$err = $p.StandardError.ReadToEndAsync()
$timeout = -not $p.WaitForExit(55000)
if ($timeout) { $p.Kill($true); $p.WaitForExit() }
Set-Content -LiteralPath (Join-Path $qa 'engine.log') -Value $out.GetAwaiter().GetResult()
Set-Content -LiteralPath (Join-Path $qa 'stderr.log') -Value $err.GetAwaiter().GetResult()
if ($timeout -or $p.ExitCode -ne 0 -or $err.Result) { throw "验收失败；保留日志：$qa" }
Get-Content -LiteralPath (Join-Path $qa 'engine.log')
Write-Output "W15 QA 日志和测试档：$qa"
```

完整运行预期 `W15 TOTAL 20 passed; 0 failed`。只用续接后实赚的钱和真实买入的原料，两侧分别合法迁普通处理场、按报价建集运站、造机并驻留。记录实际穿越两向经线、东边机器采集/交货和回西后同槽续开，核对两边设备与站点记录唯一。该脚本不验证清扫机自主越经线，不替代付费仓线路的直达、绕障、交货和离线验收，也不代表流式加载、手机触控或性能。
