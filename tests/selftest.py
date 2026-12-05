#!/usr/bin/python3
"""无硬件自测：造一个假的遥控器设备，验证 bridge.py 的改写与透传逻辑。

用法:
    /usr/bin/python3 tests/selftest.py

依赖: python3-evdev，用户对 /dev/uinput 有写权限（安装脚本的 udev 规则已处理）。

不需要真正的遥控器，也不会触发语音输入（目标键用 KEY_PAUSE）。
"""

import os
import subprocess
import sys
import time

import evdev
from evdev import UInput, ecodes

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FAKE_NAME = "bt-remote-ptt selftest source"
SRC, DST, OTHER = ecodes.KEY_F5, ecodes.KEY_PAUSE, ecodes.KEY_ENTER


def main():
    # 1. 造一个同名可被查找的假设备
    src = UInput({ecodes.EV_KEY: [SRC, DST, OTHER]}, name=FAKE_NAME, bustype=ecodes.BUS_USB)
    time.sleep(0.5)

    # 2. 启动桥接，观察它的日志
    proc = subprocess.Popen(
        [sys.executable, os.path.join(ROOT, "bridge.py"),
         "--device-name", FAKE_NAME,
         "--src-key", "KEY_F5", "--dst-key", "KEY_PAUSE", "-v"],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)

    try:
        time.sleep(1.5)
        # 3. 语音键按下 -> 松开（中间夹一个自动重复，应被丢弃）
        for code, value in ((SRC, 1), (SRC, 2), (SRC, 0), (OTHER, 1), (OTHER, 0)):
            src.write(ecodes.EV_KEY, code, value)
            src.syn()
            time.sleep(0.15)
        time.sleep(0.8)
    finally:
        proc.terminate()
        try:
            out = proc.communicate(timeout=5)[0]
        except subprocess.TimeoutExpired:
            proc.kill()
            out = proc.communicate()[0]
        src.close()

    print("--- bridge.py 输出 ---")
    print(out.strip())

    checks = {
        "已独占设备": "已独占设备" in out,
        "F5 按下改写成 PAUSE": "KEY_F5 -> KEY_PAUSE (1)" in out,
        "F5 松开改写成 PAUSE": "KEY_F5 -> KEY_PAUSE (0)" in out,
        "自动重复被丢弃": "KEY_F5 -> KEY_PAUSE (2)" not in out,
        "回车透传": "透传 KEY_ENTER (1)" in out,
    }
    print("--- 断言 ---")
    for name, ok in checks.items():
        print(f"{'PASS' if ok else 'FAIL'}  {name}")
    return 0 if all(checks.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
