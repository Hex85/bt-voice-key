#!/usr/bin/env bash
# bt-remote-ptt 卸载脚本
set -euo pipefail

RULE=/etc/udev/rules.d/70-bt-remote-ptt.rules
UNIT="$HOME/.config/systemd/user/bt-remote-ptt.service"

echo "==> 停止并禁用服务"
systemctl --user disable --now bt-remote-ptt.service 2>/dev/null || true
rm -f "$UNIT"
systemctl --user daemon-reload

echo "==> 删除 udev 规则（需要 sudo 密码）"
if [ -f "$RULE" ]; then
  sudo rm -f "$RULE"
  sudo udevadm control --reload-rules
  sudo udevadm trigger --subsystem-match=input --action=change
fi

echo "已卸载。程序文件仍在 $(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)，需要的话自行删除。"
