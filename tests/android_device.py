"""Retired v0.4.3 device workflow. This file must never start a process."""
import argparse


NOTICE = ("本版已停用旧包安装、覆盖升级及真机启动采样。独立预览 APK 不能升级旧包。"
          "请参阅 docs/ANDROID_PREVIEW.md；旧包只读备份见 tests/android_backup.py --help。")


def main():
    parser = argparse.ArgumentParser(description=NOTICE, allow_abbrev=False)
    parser.add_argument("--install", action="store_true", help="已停用")
    parser.add_argument("--update", action="store_true", help="已停用")
    parser.add_argument("--seconds", help="已停用")
    parser.parse_args()
    parser.error(NOTICE)


if __name__ == "__main__":
    main()
