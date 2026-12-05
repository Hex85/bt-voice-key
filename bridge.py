#!/usr/bin/env python3
"""bt-remote-ptt — 把 BLE 遥控器的语音键变成「按住说话」键。

在小米蓝牙语音遥控器（小米遥控器 2）上验证：语音键上报 KEY_F5，
本程序独占该设备并把语音键改写成 KEY_F9（常见输入法的按住说话键），
其余按键原样转发到一个虚拟键盘，所以遥控器的方向/OK/返回/Home 照常可用，
物理键盘也完全不受影响。

用法:
    sudo apt install -y python3-evdev
    ./bridge.py --list                  # 看看系统认到了哪些输入设备
    ./bridge.py                         # 用默认配置（小米遥控器 + F5 -> F9）
    ./bridge.py --dst-key KEY_PAUSE     # 换成别的目标键

许可: MIT
"""

import argparse
import logging
import os
import select
import signal
import sys
import time

import evdev
from evdev import UInput, ecodes

LOG = logging.getLogger("bt-remote-ptt")

DEFAULT_DEVICE = "小米蓝牙语音遥控器"
DEFAULT_SRC_KEY = "KEY_F5"     # 小米遥控器 2 的语音键
DEFAULT_DST_KEY = "KEY_F9"     # 大多数中文输入法的「按住说话」键

ENV_DEVICE = "BT_REMOTE_DEVICE"
ENV_SRC_KEY = "BT_REMOTE_SRC_KEY"
ENV_DST_KEY = "BT_REMOTE_DST_KEY"

VIRTUAL_NAME = "bt-remote-ptt virtual keyboard"
RESCAN_INTERVAL = 2.0
KEY_REPEAT = 2                 # EV_KEY value: 0=up 1=down 2=autorepeat


def key_name(code):
    """键码转名字；未收录的码返回 codeNN，避免 KeyError 打挂服务。"""
    if 0 <= code < len(ecodes.KEY) and ecodes.KEY[code]:
        return ecodes.KEY[code]
    return f"code{code}"


def key_code(name):
    """把 KEY_F5 这样的名字转成内核键码。"""
    try:
        return ecodes.ecodes[name]
    except KeyError:
        raise SystemExit(f"未知键名: {name}（用 --list-keys 看不到，请查 linux/input-event-codes.h）")


def list_devices():
    """列出所有输入设备，标记哪些带按键能力。"""
    for path in sorted(evdev.list_devices()):
        try:
            dev = evdev.InputDevice(path)
        except OSError as exc:
            print(f"{path}  无法打开: {exc}")
            continue
        caps = dev.capabilities()
        has_keys = ecodes.EV_KEY in caps
        nkeys = len(caps.get(ecodes.EV_KEY, []))
        flag = f"{nkeys} keys" if has_keys else "no keys"
        print(f"{path}  {dev.name}  [{flag}]")
        dev.close()


def find_device(name):
    """按名字查找设备；event 编号每次重连都会变，所以不能写死。"""
    for path in sorted(evdev.list_devices()):
        try:
            dev = evdev.InputDevice(path)
        except OSError:
            continue
        if dev.name == name and ecodes.EV_KEY in dev.capabilities():
            return dev
        dev.close()
    return None


class Bridge:
    def __init__(self, device_name, src_code, dst_code):
        self.device_name = device_name
        self.src_code = src_code
        self.dst_code = dst_code
        self.running = True
        signal.signal(signal.SIGINT, self._stop)
        signal.signal(signal.SIGTERM, self._stop)

    def _stop(self, *_):
        LOG.info("收到退出信号")
        self.running = False

    def _wait_device(self):
        announced = False
        while self.running:
            dev = find_device(self.device_name)
            if dev is not None:
                return dev
            if not announced:
                LOG.info("等待设备「%s」出现（蓝牙连接后会自动继续）", self.device_name)
                announced = True
            time.sleep(RESCAN_INTERVAL)
        return None

    def _make_virtual_keyboard(self, dev):
        keys = list(dev.capabilities().get(ecodes.EV_KEY, []))
        if self.dst_code not in keys:
            keys.append(self.dst_code)
        return UInput({ecodes.EV_KEY: keys}, name=VIRTUAL_NAME, bustype=ecodes.BUS_USB)

    def run(self):
        while self.running:
            dev = self._wait_device()
            if dev is None:
                break

            LOG.info("找到设备 %s (%s)", dev.path, dev.name)
            ui = None
            try:
                ui = self._make_virtual_keyboard(dev)
                dev.grab()
                LOG.info("已独占设备，开始转发 %s -> %s",
                         key_name(self.src_code), key_name(self.dst_code))
                self._forward(dev, ui)
            except OSError as exc:
                LOG.warning("设备断开或出错: %s", exc)
            finally:
                for closer, what in ((dev.ungrab, "ungrab"), (ui and ui.close, "uinput"),
                                     (dev.close, "device")):
                    if closer is None:
                        continue
                    try:
                        closer()
                    except OSError:
                        pass
            if self.running:
                LOG.info("2 秒后重新寻找设备")
                time.sleep(RESCAN_INTERVAL)

    def _forward(self, dev, ui):
        # 用带超时的 select 轮询，保证收到 SIGTERM 时能及时退出
        # （dev.read_loop() 是阻塞读，systemd 只能等 TimeoutStopSec 才杀进程）
        while self.running:
            ready, _, _ = select.select([dev.fd], [], [], 0.5)
            if not ready:
                continue
            for ev in dev.read():
                if ev.type == ecodes.EV_KEY:
                    if ev.code == self.src_code:
                        # 丢弃自动重复：按住说话类应用会把每个 REPEAT 当成新的按下，
                        # 导致松手后仍有一次录音在跑。
                        if ev.value == KEY_REPEAT:
                            continue
                        ui.write(ecodes.EV_KEY, self.dst_code, ev.value)
                        LOG.debug("%s -> %s (%d)", key_name(self.src_code),
                                  key_name(self.dst_code), ev.value)
                    else:
                        ui.write(ecodes.EV_KEY, ev.code, ev.value)
                        LOG.debug("透传 %s (%d)", key_name(ev.code), ev.value)
                elif ev.type == ecodes.EV_SYN:
                    ui.write(ecodes.EV_SYN, ev.code, ev.value)


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="把 BLE 遥控器的语音键改写成「按住说话」键")
    parser.add_argument("--device-name", default=os.environ.get(ENV_DEVICE, DEFAULT_DEVICE),
                        help=f"遥控器在系统里的名字（默认: {DEFAULT_DEVICE}，环境变量 {ENV_DEVICE}）")
    parser.add_argument("--src-key", default=os.environ.get(ENV_SRC_KEY, DEFAULT_SRC_KEY),
                        help=f"遥控器语音键的键名（默认: {DEFAULT_SRC_KEY}，环境变量 {ENV_SRC_KEY}）")
    parser.add_argument("--dst-key", default=os.environ.get(ENV_DST_KEY, DEFAULT_DST_KEY),
                        help=f"要注入的键名（默认: {DEFAULT_DST_KEY}，环境变量 {ENV_DST_KEY}）")
    parser.add_argument("--list", action="store_true", help="列出所有输入设备后退出")
    parser.add_argument("-v", "--verbose", action="store_true", help="打印每个按键事件")
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
        datefmt="%H:%M:%S",
        stream=sys.stderr,
    )

    if args.list:
        list_devices()
        return 0

    bridge = Bridge(args.device_name, key_code(args.src_key), key_code(args.dst_key))
    bridge.run()
    return 0


if __name__ == "__main__":
    sys.exit(main())
