#!/usr/bin/env bash
# bt-voice-key 环境体检：告诉你为什么要跑、还差哪一步、下一条命令是什么。
# 不需要 root；只有读蓝牙守护进程路径时可能提示无权限，不影响结论。

set -uo pipefail

OK=0; WARN=0; FAIL=0
c_ok=$'\033[32m'; c_warn=$'\033[33m'; c_bad=$'\033[31m'; c_dim=$'\033[2m'; c_off=$'\033[0m'

ok()   { echo "  ${c_ok}✔${c_off} $*"; OK=$((OK+1)); }
warn() { echo "  ${c_warn}!${c_off} $*"; WARN=$((WARN+1)); }
bad()  { echo "  ${c_bad}✘${c_off} $*"; FAIL=$((FAIL+1)); }
hint() { echo "      ${c_dim}→ $*${c_off}"; }
section() { echo; echo "== $*"; }

ver_ge() { # ver_ge 1.2.3 1.1 ; 返回 0 表示 $1 >= $2
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" = "$2" ]
}

REMOTE_NAME="${BT_REMOTE_DEVICE:-小米蓝牙语音遥控器}"
NEED_BLUEZ="5.75"

section "系统"
if [ -r /etc/os-release ]; then . /etc/os-release; else PRETTY_NAME="未知"; fi
ARCH=$(uname -m)
echo "  $PRETTY_NAME  ($ARCH)"
case "$ARCH" in x86_64|aarch64) ok "架构受支持";; *) warn "未在此架构上验证过（仅 x86_64 实测）";; esac

section "Python 与依赖"
if PY=$(command -v /usr/bin/python3); then ok "系统 Python: $($PY -V 2>&1)"; else bad "没有 /usr/bin/python3"; fi
if $PY -c 'import evdev' 2>/dev/null; then
  ok "python3-evdev 已安装"
else
  bad "缺少 python3-evdev（桥接无法读设备）"
  hint "sudo apt install -y python3-evdev"
fi

section "BlueZ（蓝牙协议栈）"
BPID=$(pgrep -x bluetoothd | head -1)
if [ -z "$BPID" ]; then
  bad "bluetoothd 没有运行"
  hint "sudo systemctl enable --now bluetooth"
else
  BEXE=$(tr '\0' '\n' < "/proc/$BPID/cmdline" 2>/dev/null | head -1)
  [ -z "$BEXE" ] && BEXE="/proc/$BPID/exe"
  BVER=$("$BEXE" --version 2>/dev/null | awk '{print $NF}')
  if [ -z "$BVER" ]; then
    warn "读不到 bluetoothd 版本（权限或路径问题），进程路径: $BEXE"
  elif ver_ge "$BVER" "$NEED_BLUEZ"; then
    ok "BlueZ $BVER（≥ $NEED_BLUEZ，可解析该类遥控器）"
    case "$BEXE" in
      /usr/local/*) echo "      ${c_dim}使用自编译版本，发行版包未改动${c_off}";;
    esac
  else
    bad "BlueZ $BVER < $NEED_BLUEZ —— 遥控器不会出现在 /sys/class/input，本程序无从下手"
    hint "见 docs/setup-from-scratch.md 第 2 步（编译新版到 /usr/local，可回退）"
  fi
fi

section "蓝牙适配器与遥控器配对"
if ! command -v bluetoothctl >/dev/null; then
  bad "没有 bluetoothctl"
else
  if bluetoothctl show 2>/dev/null | grep -q 'Powered: yes'; then ok "适配器已上电"; else
    bad "适配器未上电"; hint "sudo systemctl restart bluetooth；或 rfkill unblock bluetooth"
  fi
  MAC=$(bluetoothctl devices 2>/dev/null | awk -v n="$REMOTE_NAME" 'index($0, n) {print $2; exit}')
  if [ -z "$MAC" ]; then
    warn "没找到名为「$REMOTE_NAME」的已配对设备"
    hint "先在系统蓝牙设置里配对遥控器（需同时长按 Home + 返回 进入配对模式）"
  else
    ok "已配对: $MAC"
    INFO=$(bluetoothctl info "$MAC" 2>/dev/null)
    if echo "$INFO" | grep -q 'Connected: yes'; then ok "当前已连接"; else
      warn "当前未连接（遥控器休眠时正常）"
      hint "按一下遥控器任意键唤醒，或在桌面蓝牙面板点连接"
    fi
  fi
fi

section "系统是否把遥控器识别成输入设备（关键判据）"
DEVPATH=""
for d in /sys/class/input/input*; do
  [ -r "$d/name" ] || continue
  if [ "$(cat "$d/name" 2>/dev/null)" = "$REMOTE_NAME" ]; then DEVPATH=$d; break; fi
done
if [ -z "$DEVPATH" ]; then
  bad "系统里没有「$REMOTE_NAME」这个输入设备"
  hint "BlueZ 版本够但设备仍不出现 → 删除配对后重新配对（见 docs/troubleshooting.md 第一节）"
else
  EVENT=$(ls "$DEVPATH" | grep -m1 '^event')
  ok "已识别: $DEVPATH ($EVENT)"
  if [ -r "/dev/input/$EVENT" ]; then
    ok "当前用户可读 /dev/input/$EVENT"
  else
    bad "当前用户读不了 /dev/input/$EVENT（udev 规则未生效）"
    hint "sudo udevadm control --reload-rules && sudo udevadm trigger --subsystem-match=input --action=change"
  fi
fi

section "uinput 与 udev 规则"
if [ -w /dev/uinput ]; then ok "/dev/uinput 可写"; else
  bad "/dev/uinput 不可写（无法注入按键）"
  hint "安装本项目（deb 包或 ./install.sh）会写 udev 规则；之后重新插拔/重连设备"
fi
RULE_FOUND=""
for r in /etc/udev/rules.d/70-bt-voice-key.rules /usr/lib/udev/rules.d/70-bt-voice-key.rules; do
  [ -f "$r" ] && RULE_FOUND=$r
done
if [ -n "$RULE_FOUND" ]; then ok "udev 规则已安装（$RULE_FOUND）"; else
  warn "没有 70-bt-voice-key.rules（/etc/udev/rules.d 与 /usr/lib/udev/rules.d 都没有）"
  hint "安装 deb 包，或从仓库执行 ./install.sh"
fi

section "语音输入工具（本程序不提供识别）"
VOCOTYPE=""
command -v vocotype-settings >/dev/null && VOCOTYPE=yes
if [ -n "$VOCOTYPE" ]; then
  ok "VoCoType 已安装（$(dpkg -s vocotype-linux-fcitx5 2>/dev/null | awk '/^Version/{print $2}') ）"
  if [ -n "$PY" ] && [ -x /usr/libexec/vocotype-model-manager ]; then
    MISSING=$(/usr/libexec/vocotype-model-manager --check 2>/dev/null | $PY -c 'import sys,json;print(json.load(sys.stdin).get("missing","?"))' 2>/dev/null)
    if [ "$MISSING" = "0" ]; then ok "ASR/标点模型齐全"; else
      bad "还缺 $MISSING 个模型文件"
      hint "sudo /usr/libexec/vocotype-model-manager --download --all（走 modelscope，约 1.4 GB）"
    fi
  fi
  CONF="$HOME/.config/fcitx5/conf/vocotype.conf"
  if [ -f "$CONF" ]; then
    PTT=$(awk -F= '/^PTTKey=/{print $2}' "$CONF")
    ok "VoCoType 按住说话键: ${PTT:-未设置}"
    [ "${PTT:-}" = "F9" ] || hint "本程序默认注入 KEY_F9；若这里不是 F9，请用 --dst-key 对齐"
  fi
else
  bad "没有装 VoCoType（或同类语音输入工具）—— 只装本项目不会有任何文字"
  hint "见 docs/setup-from-scratch.md 第 3 步"
fi

section "输入法框架"
for v in GTK_IM_MODULE QT_IM_MODULE; do
  val=$(printenv "$v" 2>/dev/null || true)
  [ -n "$val" ] && echo "  $v=$val"
done
if pgrep -x fcitx5 >/dev/null; then
  ok "fcitx5 正在运行"
  if pgrep -x fcitx5 >/dev/null && ! grep -qs vocotype /proc/$(pgrep -x fcitx5)/maps; then
    warn "fcitx5 未加载 VoCoType 模块"
    hint "在桌面会话的终端里执行 fcitx5 -r -d（别在 SSH/自动化里跑，否则会看不到候选词）"
  fi
else
  warn "fcitx5 没有运行（VoCoType 的 fcitx5 版需要它）"
fi

section "本项目（桥接服务）"
if systemctl --user is-active --quiet bt-voice-key 2>/dev/null; then
  ok "bt-voice-key.service 正在运行"
  if grep -qs 'bt-voice-key virtual keyboard' /sys/class/input/*/name 2>/dev/null; then
    ok "虚拟键盘已创建"
  else
    warn "虚拟键盘未创建（服务刚启动可能还在重试）"
  fi
else
  warn "bt-voice-key.service 未运行"
  hint "systemctl --user enable --now bt-voice-key（deb 装完必须跑一次；没装则先装 deb 或 ./install.sh）"
fi

section "结论"
echo "  通过 $OK 项，警告 $WARN 项，失败 $FAIL 项"
if [ "$FAIL" -eq 0 ]; then
  echo "  ${c_ok}链路完整${c_off}：按住遥控器语音键说话、松开应能上屏。"
  exit 0
else
  echo "  ${c_bad}还没到位${c_off}：按上面 ✘ 的提示逐条处理，再跑一次本脚本。"
  exit 1
fi
