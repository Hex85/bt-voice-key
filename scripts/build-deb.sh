#!/usr/bin/env bash
# 构建 bt-voice-key 的 .deb（架构无关，纯 Python）
# 用法: bash scripts/build-deb.sh [输出目录]
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OUT="${1:-$ROOT/dist}"
VER=$(tr -d ' \n' <"$ROOT/VERSION")

command -v dpkg-deb >/dev/null || { echo "需要 dpkg-deb（apt install dpkg-dev）" >&2; exit 1; }

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

APP=/usr/lib/bt-voice-key

mkdir -p "$STAGE/DEBIAN" \
         "$STAGE$APP" \
         "$STAGE/usr/bin" \
         "$STAGE/usr/lib/udev/rules.d" \
         "$STAGE/usr/lib/systemd/user" \
         "$STAGE/usr/share/doc/bt-voice-key"

# ---- 程序 ----
install -m 755 "$ROOT/bridge.py" "$STAGE$APP/bridge.py"
install -m 644 "$ROOT/README.md" "$STAGE/usr/share/doc/bt-voice-key/README.md"
[ -d "$ROOT/docs" ] && cp -r "$ROOT/docs" "$STAGE/usr/share/doc/bt-voice-key/"
[ -d "$ROOT/scripts" ] && cp -r "$ROOT/scripts" "$STAGE/usr/share/doc/bt-voice-key/"

# 命令行入口，方便调试：bt-voice-key --list / -v
cat >"$STAGE/usr/bin/bt-voice-key" <<'EOF'
#!/bin/sh
exec /usr/bin/python3 /usr/lib/bt-voice-key/bridge.py "$@"
EOF
chmod 755 "$STAGE/usr/bin/bt-voice-key"

# ---- udev 规则：包内版本固定指向本程序 ----
cat >"$STAGE/usr/lib/udev/rules.d/70-bt-voice-key.rules" <<'EOF'
# bt-voice-key: 允许当前登录会话读取遥控器设备并写入 uinput
SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="小米蓝牙语音遥控器", TAG+="uaccess"
KERNEL=="uinput", SUBSYSTEM=="misc", TAG+="uaccess"
SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="bt-voice-key*", TAG+="uaccess"
EOF

# ---- systemd 用户服务 ----
cat >"$STAGE/usr/lib/systemd/user/bt-voice-key.service" <<EOF
[Unit]
Description=bt-voice-key (BLE remote voice key -> push-to-talk)
After=graphical-session.target bluetooth.service

[Service]
Type=simple
ExecStart=/usr/bin/python3 $APP/bridge.py
Restart=always
RestartSec=3
TimeoutStopSec=5
Environment=PYTHONUNBUFFERED=1

[Install]
WantedBy=default.target
EOF

# ---- control ----
SIZE=$(du -sk "$STAGE/usr" | cut -f1)
cat >"$STAGE/DEBIAN/control" <<EOF
Package: bt-voice-key
Version: $VER
Section: utils
Priority: optional
Architecture: all
Depends: python3 (>= 3.8), python3-evdev
Maintainer: hex_85 <hex_85@users.noreply.gitee.com>
Homepage: https://gitee.com/hex_85/bt-voice-key
Installed-Size: $SIZE
Description: BLE remote voice key -> push-to-talk key bridge
 Map a Bluetooth remote's voice button (Xiaomi Mi Remote 2) to a
 push-to-talk hotkey, so voice input tools such as VoCoType-linux can
 be triggered from the remote instead of the keyboard.
 .
 The remote device is grabbed exclusively and its voice key is rewritten
 to the configured target key; all other remote keys pass through.
 Physical keyboard behavior is unaffected.
EOF

# ---- 维护脚本 ----
cat >"$STAGE/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e

if command -v udevadm >/dev/null 2>&1; then
  udevadm control --reload-rules || true
  udevadm trigger --subsystem-match=input --action=change || true
fi

# 对所有用户启用（开机自启），不启动——用户级实例需要由该用户启动
if command -v systemctl >/dev/null 2>&1; then
  systemctl --global enable bt-voice-key.service >/dev/null 2>&1 || true
fi

echo
echo "bt-voice-key 已安装。请在当前桌面会话执行（启动桥接）："
echo "  systemctl --user daemon-reload && systemctl --user enable --now bt-voice-key"
echo
echo "环境体检：  bt-voice-key --list   /   bash /usr/share/doc/bt-voice-key/scripts/check-env.sh"
exit 0
EOF
chmod 755 "$STAGE/DEBIAN/postinst"

cat >"$STAGE/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if command -v systemctl >/dev/null 2>&1; then
  systemctl --global disable bt-voice-key.service >/dev/null 2>&1 || true
fi
if command -v udevadm >/dev/null 2>&1; then
  udevadm control --reload-rules || true
fi
exit 0
EOF
chmod 755 "$STAGE/DEBIAN/postrm"

# ---- 校验和 ----
( cd "$STAGE" && find usr -type f -exec md5sum {} + | sed 's|  usr/|  usr/|' ) >"$STAGE/DEBIAN/md5sums"
chmod 644 "$STAGE/DEBIAN/md5sums"

# ---- 打包 ----
mkdir -p "$OUT"
PKG="$OUT/bt-voice-key_${VER}_all.deb"
dpkg-deb --build --root-owner-group "$STAGE" "$PKG" >/dev/null
# 校验和里只写文件名，别让下载者看到构建机器的绝对路径
( cd "$OUT" && sha256sum "bt-voice-key_${VER}_all.deb" >"bt-voice-key_${VER}_all.deb.sha256" )

echo "构建完成:"
ls -lh "$PKG" "$PKG.sha256" | sed 's/^/  /'
echo
echo "安装: sudo apt install -y $PKG"
