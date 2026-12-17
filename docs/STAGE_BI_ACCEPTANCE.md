# BI｜07.2 离线结算失败后按来源复核提示

**只改提示，不修复备份轮换。** 在 `SaveManager.commit_continue` 已通过候选校验而写盘返回失败时，重新计算来源槽的 `_revision`。非空且与结算来源一致，保留“保存失败，原进度可重试”；若为空或不一致，改为“主档或备份未确认，请重新选档”。复核包含主备内容摘要、目录、当前与来源槽号、本进程写入序号，不把暂存或手动归档当作结算来源。它不能证明哪一份丢失，也不能识别所有外部竞写。

仍返回 `commit_failed`，沿用原错误传递和选档页。不新增写入、重试、锁、恢复来源或存档字段；不修改普通保存、失败回退、首达镜像、后台暂停的保存逻辑。成功路径无额外复核。

## Windows 4.7.2 独立复现

仅对已隔离的测试工程运行。不进默认跨平台组。用短本地路径，Win64 正式引擎复制到工程的 `dist/bi-engine/Godot.exe`，勿使用控制台转发器。先在隔离工程完成 Godot 导入，再从工程根目录用 PowerShell 运行：

```powershell
@'
from pathlib import Path
import hashlib, os, subprocess, tempfile
root = Path.cwd()
exe = root / "dist/bi-engine/Godot.exe"
assert hashlib.sha256(exe.read_bytes()).hexdigest() == "ab1824f85bfd8e0e4128182c000c4003a3e042245b2967848d089b2a04b22424"
d = Path(tempfile.mkdtemp(prefix="bi-proof-")).resolve()
env = dict(os.environ)
for k in ("USERPROFILE", "APPDATA", "LOCALAPPDATA", "HOME", "TEMP", "TMP", "TMPDIR",
          "XDG_DATA_HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME"):
    env[k] = str(d)
print(d, flush=True)
subprocess.run([str(exe), "--headless", "--disable-crash-handler", "--fixed-fps", "60",
                "--log-file", str(d / "engine.log"), "--path", str(root),
                "--script", "res://tests/probe_commit_failure_notice.gd"],
               cwd=d, env=env, check=True)
'@ | python -I -B -X utf8 -
```

期望退出码 0、24 项通过、0 项失败，日志无脚本错误或警告。若系统没有复现“主档未变、旧备份消失”的拒绝布局，探针失败，不能把它改记为本场景已验证。

## 证据

在 BE（v39）的独立副本中，未插桩，改动前 **23/24**，唯一失败为换名遭拒后仍显示可重试。改动后同一探针 **24/24**。用正式新建、替换和推进得到三份不同的记录：手动旧档 38157@13、自动备份 2024@0、主档 2024@27。只调整测试时钟，向前 3 秒。

- 热恢复：成功暂停后以同名目录阻断 TEMP 写入，主备和手动档字节不变，提示可重试。
- 选档继续：从另一个活动槽选择 1 号槽，本进程只读持有该槽主档，原换名失败。**主档与手动旧档不变，原自动备份消失**，TEMP 留在第 117 步。提示重新选档。
- 两次失败均无候选、报告或首达交付，不换代、不切槽，不动原世界。实际选档页显示对应文案，首次轻触只收起提示；解除阻断后主动重选只结算一次 90 步，原主档成为备份，同钟再开无新增。
- 相关回归另跑 15 组、621 项，未计入 24 项专项。以上只覆盖桌面测试进程和两个真实文件操作失败，不是系统强杀、断电、跨进程并发或移动设备验证。
