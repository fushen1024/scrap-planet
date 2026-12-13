"""Windows USB acceptance helper. Install or explicitly update the debug build on one USB phone."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
APK = ROOT / "build/scrap-planet-v043.apk"
PACKAGE = "com.zhaoyiben.scraplanet"
ACTIVITY = PACKAGE + "/com.godot.game.GodotAppLauncher"
OUT = ROOT / "dist/android"
SDK = Path(os.getenv("ANDROID_HOME") or Path.home() / "AppData/Local/Android/Sdk")
ADB = SDK / "platform-tools/adb.exe"
if not ADB.exists() and (ROOT / "dist/android/sdk/platform-tools/adb.exe").exists():
    ADB = ROOT / "dist/android/sdk/platform-tools/adb.exe"


def adb(*args, timeout=20):
    cmd = [str(ADB) if ADB.exists() else shutil.which("adb") or "adb", *args]
    result = subprocess.run(cmd, capture_output=True, timeout=timeout, encoding="utf-8", errors="replace")
    if result.returncode:
        raise RuntimeError(result.stderr.strip() or result.stdout.strip() or "ADB 执行失败")
    return result.stdout.strip()


def usb(*args, **kwargs):
    return adb("-d", *args, **kwargs)


def shell(*args):
    return usb("shell", *args)


def measure():
    mem = shell("dumpsys", "meminfo", PACKAGE)
    pss = re.search(r"TOTAL PSS:\s*(\d+)|^\s*TOTAL\s+(\d+)", mem, re.M)
    temp = re.search(r"temperature:\s*(-?\d+)", shell("dumpsys", "battery"))
    return {"pss_kib": int(pss[1] or pss[2]) if pss else None,
            "battery_c": int(temp[1]) / 10 if temp else None}


def matches_version(details, code):
    version = f"0.4.{code - 4}" if code >= 4 else f"0.{code}.0"
    return (re.search(rf"\bversionCode={code}\b", details) is not None
            and re.search(rf"\bversionName={re.escape(version)}(?:\s|$)", details) is not None)


def main():
    parser = argparse.ArgumentParser()
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--update", action="store_true", help="保留数据更新 V0.1、V0.2、V0.3 至 V0.4.2，须先在手机上保存并退出游戏")
    action.add_argument("--install", action="store_true", help="仅首次安装，不替换已安装的游戏")
    parser.add_argument("--seconds", type=int, default=90)
    args = parser.parse_args()
    if args.seconds < 12:
        parser.error("至少采样 12 秒")
    print("请解锁手机，允许这台电脑 USB 调试。如出现安装提示，请在手机上确认。", flush=True)
    adb("start-server")
    if usb("get-state") != "device":
        raise RuntimeError("请检查 USB 连接和调试授权。")
    def prop(name):
        return shell("getprop", name)
    if prop("ro.kernel.qemu") == "1" or "arm64-v8a" not in prop("ro.product.cpu.abilist").split(","):
        raise RuntimeError("需要 arm64-v8a 安卓真机。")
    info = {"model": prop("ro.product.model"), "android": prop("ro.build.version.release")}
    print(info, flush=True)
    installed = "package:" + PACKAGE in shell("pm", "list", "packages", "-u", PACKAGE).splitlines()
    if args.install or args.update:
        if args.update:
            details = shell("dumpsys", "package", PACKAGE)
            if not installed or not any(matches_version(details, n) for n in (1, 2, 3, 4, 5, 6)):
                raise RuntimeError("仅支持从 0.1.0、0.2.0、0.3.0、0.4.0、0.4.1 或 0.4.2 更新，未修改手机。")
            if PACKAGE in shell("ps", "-A"):
                raise RuntimeError("请从游戏主界面按系统返回键保存并退出，再执行更新。")
        elif installed:
            raise RuntimeError("已存在游戏或留存数据，未覆盖。确认是本次安装后可去掉 --install 采样。")
        info["sha256"] = hashlib.sha256(APK.read_bytes()).hexdigest()
        flags = ["-r"] if args.update else []
        result = usb("install", "--no-incremental", *flags, str(APK), timeout=150)
        if "Success" not in result:
            raise RuntimeError(result)
    elif not installed:
        raise RuntimeError("游戏未安装。首次安装请使用 --install。")
    if not matches_version(shell("dumpsys", "package", PACKAGE), 7):
        raise RuntimeError("未检测到 0.4.3，旧版请用 --update。")
    started = shell("am", "start", "-W", "-n", ACTIVITY)
    if "Status: ok" not in started or "Error:" in started:
        raise RuntimeError(started)
    info["launch"] = [s for s in started.splitlines() if s.startswith(("LaunchState:", "TotalTime:", "WaitTime:"))]
    time.sleep(2)
    pid = shell("pidof", PACKAGE).split()[0]
    if not pid.isdecimal():
        raise RuntimeError("未检测到游戏进程。")
    OUT.mkdir(parents=True, exist_ok=True)
    path = OUT / ("v043-device-" + time.strftime("%Y%m%d-%H%M%S") + ".json")
    info["start"] = measure()
    info["windows"] = []
    path.write_text(json.dumps(info, indent=2, ensure_ascii=False), encoding="utf-8")
    print(f"游戏已启动，请先选档，再连续移动、吸附、卸货。采样 {args.seconds} 秒，暂时不要退出。工坊内时间不计入帧率采样。", flush=True)
    since = int(shell("date", "+%s"))
    start = time.monotonic()
    time.sleep(args.seconds)
    if pid not in shell("pidof", PACKAGE).split():
        raise RuntimeError("游戏进程已变化，需重新采样。")
    info["end"] = measure()
    info["seconds"] = round(time.monotonic() - start, 2)
    logs = usb("logcat", "-d", "--pid=" + pid, "-v", "epoch", "-s", "godot:I")
    for line in logs.splitlines():
        if "SCRAP_PERF " in line:
            stamp, _, payload = line.partition("SCRAP_PERF ")
            if float(stamp.split()[0]) < since:
                continue
            info["windows"].append({"timestamp": stamp.split()[0], **json.loads(payload)})
    print(info["end"], "性能窗口数", len(info["windows"]), path)
    path.write_text(json.dumps(info, indent=2, ensure_ascii=False), encoding="utf-8")
    if not info["windows"]:
        raise RuntimeError("未取得性能窗口，请保持前台连续游玩至少 12 秒再测。")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, subprocess.TimeoutExpired, IndexError, ValueError) as error:
        sys.exit(str(error) or "请检查调试授权和游戏运行状态。")
