#!/usr/bin/env bash
# bt-remote-ptt 安装脚本：udev 规则 + systemd 用户服务
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DEVICE_NAME="${BT_REMOTE_DEVICE:-小米蓝牙语音遥控器}"
SRC_KEY="${BT_REMOTE_SRC_KEY:-KEY_F5}"
DST_KEY="${BT_REMOTE_DST_KEY:-KEY_F9}"

RULE=/etc/udev/rules.d/70-bt-remote-ptt.rules
UNIT="$HOME/.config/systemd/user/bt-remote-ptt.service"

echo "==> 检查依赖"
if ! /usr/bin/python3 -c 'import evdev' 2>/dev/null; then
  echo "缺少 python3-evdev，请先执行：sudo apt install -y python3-evdev" >&2
  exit 1
fi
command -v systemctl >/dev/null || { echo "没有 systemd，无法安装服务" >&2; exit 1; }

echo "==> 写入 udev 规则"
if [ "${SKIP_UDEV:-0}" = "1" ]; then
  echo "  SKIP_UDEV=1，跳过。请手动执行："
  echo "  sudo cp udev/70-bt-remote-ptt.rules $RULE && sudo udevadm control --reload-rules && sudo udevadm trigger --subsystem-match=input --action=change"
elif [ -f "$RULE" ]; then
  echo "  已存在 $RULE，跳过"
else
  sudo install -m 644 "$ROOT/udev/70-bt-remote-ptt.rules" "$RULE"
  sudo udevadm control --reload-rules
  sudo udevadm trigger --subsystem-match=input --action=change
fi

echo "==> 写入 systemd 用户服务"
mkdir -p "$(dirname "$UNIT")"
cat > "$UNIT" <<EOF
[Unit]
Description=bt-remote-ptt (BLE remote voice key -> push-to-talk)
After=graphical-session.target bluetooth.service

[Service]
Type=simple
ExecStart=/usr/bin/python3 $ROOT/bridge.py
Restart=always
RestartSec=3
TimeoutStopSec=5
Environment=PYTHONUNBUFFERED=1
Environment="BT_REMOTE_DEVICE=$DEVICE_NAME"
Environment="BT_REMOTE_SRC_KEY=$SRC_KEY"
Environment="BT_REMOTE_DST_KEY=$DST_KEY"

[Install]
WantedBy=default.target
EOF

systemctl --user daemon-reload
systemctl --user enable --now bt-remote-ptt.service
sleep 2

echo
systemctl --user --no-pager status bt-remote-ptt.service | head -12 || true
echo
echo "安装完成。查看日志：journalctl --user -u bt-remote-ptt -f"
echo "设备名：$DEVICE_NAME   $SRC_KEY -> $DST_KEY"
